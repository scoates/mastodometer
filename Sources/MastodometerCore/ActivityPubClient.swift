import AsyncHTTPClient
import Foundation
import Logging
import NIOCore

/// What a URL returned when asked for ActivityStreams.
public enum APDocument: Sendable, Equatable {
    case object(JSONValue)
    /// An HTML page, with its `rel="alternate"` ActivityStreams link resolved
    /// to an absolute URL, if it has one.
    case page(alternate: String?)
}

public struct APFetched: Sendable, Equatable {
    /// The URL the document came from, after redirects.
    public let url: String
    public let document: APDocument

    public init(url: String, document: APDocument) {
        self.url = url
        self.document = document
    }
}

/// ActivityPub GETs, signed as the app's actor when it has a key.
public protocol ActivityPubAPI: Sendable {
    func fetch(_ url: String, deadline: Deadline) async throws(MastodonError) -> APFetched
}

/// Why a URL couldn't be read as a post or an actor.
public enum ResolveError: Error, Equatable, Sendable {
    /// The URL is a profile.
    case profile
    /// The object has no author; the associated value is its type.
    case notAPost(String)
    /// The URL served neither ActivityStreams nor a page linking to it.
    case noActivityPub(host: String)
}

/// `ActivityPubAPI` over AsyncHTTPClient. Redirects are followed here, up to
/// `maxRedirects`, and every hop's host has to pass `MastodonHost.validated`.
public struct ActivityPubHTTPClient: ActivityPubAPI {
    static let maxRedirects = 3

    let httpClient: HTTPClient
    let requestTimeout: Duration
    let signer: HTTPSigner?
    let logger: Logger

    public init(httpClient: HTTPClient, requestTimeout: Duration, signer: HTTPSigner?, logger: Logger) {
        self.httpClient = httpClient
        self.requestTimeout = requestTimeout
        self.signer = signer
        self.logger = logger
    }

    public func fetch(_ url: String, deadline: Deadline) async throws(MastodonError) -> APFetched {
        var current = url
        for _ in 0...Self.maxRedirects {
            let target = try Self.target(current)
            let response = try await get(current, target: target, deadline: deadline)
            switch response {
                case .redirect(let location):
                    guard let next = URL(string: location, relativeTo: URL(string: current))?.absoluteString else {
                        throw .invalidResponse("unusable redirect to \(location)")
                    }
                    logger.debug("redirect", metadata: ["from": "\(current)", "to": "\(next)"])
                    current = next
                case .document(let document):
                    return APFetched(url: current, document: document)
            }
        }
        throw .invalidResponse("more than \(Self.maxRedirects) redirects")
    }

    /// Where a request goes: the validated host and the path plus query to sign.
    struct Target {
        let host: String
        let requestTarget: String
    }

    static func target(_ url: String) throws(MastodonError) -> Target {
        guard
            let components = URLComponents(string: url),
            components.scheme?.lowercased() == "https",
            components.port == nil,
            components.user == nil,
            let rawHost = components.host
        else {
            throw .invalidResponse("not a plain https URL: \(url)")
        }
        let host: String
        do {
            host = try MastodonHost.validated(rawHost)
        } catch {
            throw .disallowedHost(rawHost)
        }
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        let query = components.percentEncodedQuery.map { "?\($0)" } ?? ""
        return Target(host: host, requestTarget: path + query)
    }

    enum Response {
        case redirect(String)
        case document(APDocument)
    }

    func get(_ url: String, target: Target, deadline: Deadline) async throws(MastodonError) -> Response {
        let timeout = min(requestTimeout, deadline.remaining)
        guard timeout > .zero else {
            throw .timedOut
        }
        var request = HTTPClientRequest(url: url)
        request.headers.add(name: "User-Agent", value: MastodonHTTPClient.userAgent)
        request.headers.add(name: "Accept", value: ActivityPub.accept)
        if let signer {
            do {
                let signed = try signer.sign(method: "GET", target: target.requestTarget, host: target.host, date: Date())
                request.headers.add(name: "Date", value: signed.date)
                request.headers.add(name: "Signature", value: signed.signature)
            } catch {
                logger.error("signing failed", metadata: ["error": "\(error)"])
            }
        }
        logger.debug("AP GET", metadata: ["url": "\(url)", "signed": "\(signer != nil)", "timeout": "\(timeout)"])

        do {
            let response = try await httpClient.execute(
                request,
                timeout: .nanoseconds(MastodonHTTPClient.nanoseconds(timeout)),
                logger: logger
            )
            let contentType = response.headers.first(name: "Content-Type") ?? ""
            logger.debug("AP response", metadata: ["url": "\(url)", "status": "\(response.status.code)", "type": "\(contentType)"])
            switch response.status.code {
                case 200:
                    break
                case 301, 302, 303, 307, 308:
                    guard let location = response.headers.first(name: "Location") else {
                        throw MastodonError.invalidResponse("redirect without a Location")
                    }
                    return .redirect(location)
                case 404, 410:
                    throw MastodonError.notFound
                default:
                    throw MastodonError.httpStatus(Int(response.status.code))
            }
            let body = try await response.body.collect(upTo: MastodonHTTPClient.maxBodyBytes)
            let data = Data(body.readableBytesView)
            if ActivityPub.isActivityStreams(contentType: contentType) || contentType.lowercased().contains("application/json") {
                do {
                    return .document(.object(try JSONValue.decode(data)))
                } catch {
                    logger.debug("AP decode failed", metadata: ["url": "\(url)", "error": "\(error)"])
                    throw MastodonError.invalidResponse("unreadable JSON")
                }
            }
            if contentType.lowercased().contains("text/html") {
                let link = ActivityPub.alternateLink(inHTML: String(decoding: data, as: UTF8.self))
                let absolute = link.flatMap { URL(string: $0, relativeTo: URL(string: url))?.absoluteString }
                logger.debug("HTML page", metadata: ["url": "\(url)", "alternate": "\(absolute ?? "none")"])
                return .document(.page(alternate: absolute))
            }
            throw MastodonError.invalidResponse("unexpected content type \(contentType)")
        } catch let error as MastodonError {
            throw error
        } catch let error as HTTPClientError where MastodonHTTPClient.isTimeout(error) {
            logger.debug("timed out", metadata: ["url": "\(url)"])
            throw .timedOut
        } catch {
            logger.debug("request failed", metadata: ["url": "\(url)", "error": "\(error)"])
            throw .unreachable(String(describing: error))
        }
    }
}

/// Reads posts, actors and collection sizes through an `ActivityPubAPI`.
/// An object is only trusted from the host in its `id`; one served from
/// anywhere else is fetched again from its `id`.
public enum Resolver {
    struct Object {
        let url: String
        let json: JSONValue
    }

    /// The ActivityStreams object at `url`, following an HTML page's alternate link.
    static func object(_ url: String, api: some ActivityPubAPI, deadline: Deadline) async throws -> Object {
        let fetched = try await api.fetch(url, deadline: deadline)
        switch fetched.document {
            case .object(let json):
                return Object(url: fetched.url, json: json)
            case .page(let alternate):
                guard let alternate else {
                    throw ResolveError.noActivityPub(host: ActivityPub.host(of: fetched.url) ?? fetched.url)
                }
                let linked = try await api.fetch(alternate, deadline: deadline)
                guard case .object(let json) = linked.document else {
                    throw ResolveError.noActivityPub(host: ActivityPub.host(of: linked.url) ?? linked.url)
                }
                return Object(url: linked.url, json: json)
        }
    }

    public static func post(_ url: String, api: some ActivityPubAPI, deadline: Deadline, logger: Logger) async throws -> APPost {
        let object = try await object(url, api: api, deadline: deadline)
        let post = try APPost(object.json)
        if ActivityPub.host(of: post.id) == ActivityPub.host(of: object.url) {
            return post
        }
        logger.debug("post served from another host; fetching its id", metadata: ["from": "\(object.url)", "id": "\(post.id)"])
        let origin = try await self.object(post.id, api: api, deadline: deadline)
        let originPost = try APPost(origin.json)
        guard originPost.id == post.id, ActivityPub.host(of: originPost.id) == ActivityPub.host(of: origin.url) else {
            throw MastodonError.invalidResponse("the post's origin didn't confirm its id")
        }
        return originPost
    }

    public static func actor(_ url: String, api: some ActivityPubAPI, deadline: Deadline) async throws -> APActor {
        let object = try await object(url, api: api, deadline: deadline)
        let actor = try APActor(object.json)
        guard ActivityPub.host(of: actor.id) == ActivityPub.host(of: object.url) else {
            throw MastodonError.invalidResponse("actor \(actor.id) was served from \(object.url)")
        }
        return actor
    }

    /// A collection's size: known, or read from the collection on the same
    /// host as `owner`. Nil when it can't be read; servers may hide it.
    public static func count(
        _ count: CollectionCount?,
        owner: String,
        api: some ActivityPubAPI,
        deadline: Deadline,
        logger: Logger
    ) async -> Int? {
        switch count {
            case .known(let total):
                return total
            case .link(let url):
                guard ActivityPub.host(of: url) == ActivityPub.host(of: owner) else {
                    logger.debug("collection on another host; not fetched", metadata: ["url": "\(url)", "owner": "\(owner)"])
                    return nil
                }
                do {
                    let fetched = try await api.fetch(url, deadline: deadline)
                    guard case .object(let json) = fetched.document else {
                        return nil
                    }
                    return json["totalItems"]?.count
                } catch {
                    logger.debug("collection unreadable", metadata: ["url": "\(url)", "error": "\(error)"])
                    return nil
                }
            case nil:
                return nil
        }
    }
}
