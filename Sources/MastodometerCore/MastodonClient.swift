import AsyncHTTPClient
import Foundation
import Logging
import NIOCore
import NIOHTTP1

public enum MastodonError: Error, Equatable, Sendable {
    case notFound
    case httpStatus(Int)
    case timedOut
    case unreachable(String)
    case invalidResponse(String)
    /// A redirect or link led to a host that isn't a public DNS name.
    case disallowedHost(String)
}

/// Why a paged fetch stopped.
public enum Completeness: String, Codable, Sendable {
    /// Every page was read.
    case complete
    /// Stopped at the page limit with more pages available.
    case capped
    /// Stopped because the deadline passed or a later page failed.
    case partial
}

public struct Paged<Item: Sendable>: Sendable {
    public let items: [Item]
    public let completeness: Completeness

    public init(items: [Item], completeness: Completeness) {
        self.items = items
        self.completeness = completeness
    }
}

/// The public, unauthenticated Mastodon API calls this app makes.
public protocol MastodonAPI: Sendable {
    func status(host: String, id: String, deadline: Deadline) async throws(MastodonError) -> Status
    func rebloggedBy(host: String, statusID: String, maxPages: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Account>
    func lookupAccount(host: String, acct: String, deadline: Deadline) async throws(MastodonError) -> Account
    /// The account's most recent posts, newest first, without boosts.
    func accountStatuses(host: String, accountID: String, limit: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Status>
}

/// `MastodonAPI` over AsyncHTTPClient. Redirects are not followed, so a request
/// can only reach the host that passed `MastodonHost.validated`.
public struct MastodonHTTPClient: MastodonAPI {
    public static let userAgent = "mastodometer/2.0"
    static let maxBodyBytes = 4 * 1024 * 1024
    static let reblogPageSize = 80
    static let statusPageSize = 40

    let httpClient: HTTPClient
    let requestTimeout: Duration
    let logger: Logger

    public init(httpClient: HTTPClient, requestTimeout: Duration, logger: Logger) {
        self.httpClient = httpClient
        self.requestTimeout = requestTimeout
        self.logger = logger
    }

    /// An HTTPClient configured for talking to arbitrary Mastodon instances.
    public static func makeHTTPClient() -> HTTPClient {
        HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: .init(redirectConfiguration: .disallow, decompression: .enabled(limit: .ratio(20)))
        )
    }

    public func status(host: String, id: String, deadline: Deadline) async throws(MastodonError) -> Status {
        let url = "https://\(host)/api/v1/statuses/\(Self.pathComponent(id))"
        return try await fetch(url, as: Status.self, deadline: deadline).value
    }

    public func rebloggedBy(host: String, statusID: String, maxPages: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Account> {
        let url = "https://\(host)/api/v1/statuses/\(Self.pathComponent(statusID))/reblogged_by?limit=\(Self.reblogPageSize)"
        return try await fetchPages(from: url, host: host, as: Account.self, maxPages: maxPages, maxItems: nil, deadline: deadline)
    }

    public func lookupAccount(host: String, acct: String, deadline: Deadline) async throws(MastodonError) -> Account {
        let url = "https://\(host)/api/v1/accounts/lookup?acct=\(Self.queryValue(acct))"
        return try await fetch(url, as: Account.self, deadline: deadline).value
    }

    public func accountStatuses(host: String, accountID: String, limit: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Status> {
        let url = "https://\(host)/api/v1/accounts/\(Self.pathComponent(accountID))/statuses?limit=\(Self.statusPageSize)&exclude_reblogs=true"
        let maxPages = (limit + Self.statusPageSize - 1) / Self.statusPageSize
        return try await fetchPages(from: url, host: host, as: Status.self, maxPages: maxPages, maxItems: limit, deadline: deadline)
    }

    /// Follows `Link: rel="next"` until the page or item limit, the deadline, or the
    /// last page. A failure on the first page throws; on a later page it returns
    /// what was collected as `.partial`.
    func fetchPages<Item: Decodable & Sendable>(
        from firstURL: String,
        host: String,
        as type: Item.Type,
        maxPages: Int,
        maxItems: Int?,
        deadline: Deadline
    ) async throws(MastodonError) -> Paged<Item> {
        var items: [Item] = []
        var nextURL: String? = firstURL
        var pages = 0
        while let url = nextURL {
            if let maxItems, items.count >= maxItems {
                return Paged(items: Array(items.prefix(maxItems)), completeness: .capped)
            }
            if pages >= maxPages {
                logger.debug("page limit reached", metadata: ["url": "\(url)", "pages": "\(pages)"])
                return Paged(items: items, completeness: .capped)
            }
            if pages > 0 && deadline.hasPassed {
                logger.debug("deadline passed while paging", metadata: ["items": "\(items.count)"])
                return Paged(items: items, completeness: .partial)
            }
            do {
                let page = try await fetch(url, as: [Item].self, deadline: deadline)
                pages += 1
                if page.value.isEmpty {
                    break
                }
                items.append(contentsOf: page.value)
                nextURL = page.next.flatMap { Self.sameHostNextURL($0, host: host) }
            } catch {
                if pages == 0 {
                    throw error
                }
                logger.debug("later page failed", metadata: ["error": "\(error)", "items": "\(items.count)"])
                return Paged(items: items, completeness: .partial)
            }
        }
        if let maxItems, items.count > maxItems {
            return Paged(items: Array(items.prefix(maxItems)), completeness: .capped)
        }
        return Paged(items: items, completeness: .complete)
    }

    struct Fetched<Value> {
        let value: Value
        let next: String?
    }

    func fetch<Value: Decodable>(_ url: String, as type: Value.Type, deadline: Deadline) async throws(MastodonError) -> Fetched<Value> {
        let timeout = min(requestTimeout, deadline.remaining)
        guard timeout > .zero else {
            throw .timedOut
        }
        var request = HTTPClientRequest(url: url)
        request.headers.add(name: "User-Agent", value: Self.userAgent)
        request.headers.add(name: "Accept", value: "application/json")
        logger.debug("GET", metadata: ["url": "\(url)", "timeout": "\(timeout)"])

        let body: ByteBuffer
        let linkHeader: String?
        do {
            let response = try await httpClient.execute(request, timeout: .nanoseconds(Self.nanoseconds(timeout)), logger: logger)
            logger.debug("response", metadata: ["url": "\(url)", "status": "\(response.status.code)"])
            switch response.status.code {
                case 200:
                    break
                case 404, 410:
                    throw MastodonError.notFound
                default:
                    throw MastodonError.httpStatus(Int(response.status.code))
            }
            linkHeader = response.headers.first(name: "Link")
            body = try await response.body.collect(upTo: Self.maxBodyBytes)
        } catch let error as MastodonError {
            throw error
        } catch let error as HTTPClientError where Self.isTimeout(error) {
            logger.debug("timed out", metadata: ["url": "\(url)"])
            throw .timedOut
        } catch {
            logger.debug("request failed", metadata: ["url": "\(url)", "error": "\(error)"])
            throw .unreachable(String(describing: error))
        }

        do {
            let value = try MastodonJSON.decoder().decode(Value.self, from: Data(body.readableBytesView))
            return Fetched(value: value, next: linkHeader.flatMap(Self.nextLink))
        } catch {
            logger.debug("decode failed", metadata: ["url": "\(url)", "error": "\(error)"])
            throw .invalidResponse(String(describing: error))
        }
    }

    static func isTimeout(_ error: HTTPClientError) -> Bool {
        error == .deadlineExceeded || error == .readTimeout || error == .connectTimeout
    }

    static func nanoseconds(_ duration: Duration) -> Int64 {
        let (seconds, attoseconds) = duration.components
        return seconds * 1_000_000_000 + attoseconds / 1_000_000_000
    }

    /// The `rel="next"` target of a `Link` header (port of `fetch_json_paged`).
    static func nextLink(_ header: String) -> String? {
        guard let match = header.firstMatch(of: /<([^>]+)>;\s*rel="next"/) else {
            return nil
        }
        return String(match.1)
    }

    /// Returns `url` only if it is https on `host`, so pagination can't be used to
    /// make the app request another server.
    static func sameHostNextURL(_ url: String, host: String) -> String? {
        guard
            let components = URLComponents(string: url),
            components.scheme == "https",
            components.host?.lowercased() == host,
            components.port == nil
        else {
            return nil
        }
        return url
    }

    static func pathComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    static func queryValue(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
