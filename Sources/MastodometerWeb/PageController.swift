import Elementary
import Foundation
import Hummingbird
import HummingbirdElementary
import HummingbirdMacroRouting
import MastodometerCore

@MacroRouting
public struct PageController: Sendable {
    public typealias Context = AppRequestContext

    let app: Mastodometer

    public init(app: Mastodometer) {
        self.app = app
    }

    static var paths: Paths {
        Paths(home: $Routing.index.path, reach: $Routing.reach.path, popular: $Routing.popular.path)
    }

    @GET("/")
    @Sendable func index(request: Request, context: Context) async throws -> Response {
        HTMLResponse { IndexPage(paths: Self.paths, maxPopular: app.config.popularMax) }
            .response(from: request, context: context)
    }

    @GET("/reach")
    @Sendable func reach(request: Request, context: Context) async throws -> Response {
        let query = request.uri.queryParameters
        let url = query.get("url") ?? ""
        let parameters = ReachParameters(
            overlap: query.get("overlap", as: Double.self) ?? ReachParameters.default.overlap,
            decayRate: query.get("decay", as: Double.self) ?? ReachParameters.default.decayRate
        )
        context.logger.debug("reach request", metadata: ["url": "\(url)"])
        do {
            let reference: StatusReference
            do {
                reference = try StatusReference(url: url)
            } catch {
                throw AppError.badInput(Self.describe(error, expecting: "a post URL like https://mastodon.social/@Gargron/110000000000000000"))
            }
            let served = try await app.reach(reference, client: Self.client(context))
            return HTMLResponse(additionalHeaders: Self.resultHeaders) {
                ReachPage(paths: Self.paths, url: url, snapshot: served.snapshot, parameters: parameters, cached: served.cached)
            }
            .response(from: request, context: context)
        } catch let error as AppError {
            return errorResponse(error, url: url, request: request, context: context)
        }
    }

    @GET("/popular")
    @Sendable func popular(request: Request, context: Context) async throws -> Response {
        let query = request.uri.queryParameters
        let url = query.get("url") ?? ""
        let maxLimit = app.config.popularMax
        let limit = min(max(query.get("limit", as: Int.self) ?? min(100, maxLimit), 1), maxLimit)
        let sort = query.get("sort").flatMap(PopularSort.init(rawValue:)) ?? .boosts
        let showAll = ["1", "on", "true"].contains(query.get("all") ?? "")
        context.logger.debug("popular request", metadata: ["url": "\(url)", "limit": "\(limit)", "sort": "\(sort)"])
        do {
            let reference: AccountReference
            do {
                reference = try AccountReference(url: url)
            } catch {
                throw AppError.badInput(Self.describe(error, expecting: "a profile URL like https://scoat.es/@sean"))
            }
            let served = try await app.popular(reference, client: Self.client(context))
            return HTMLResponse(additionalHeaders: Self.resultHeaders) {
                PopularPage(
                    paths: Self.paths,
                    url: url,
                    snapshot: served.snapshot,
                    options: PopularOptions(sort: sort, limit: limit, showAll: showAll),
                    maxLimit: maxLimit,
                    cached: served.cached
                )
            }
            .response(from: request, context: context)
        } catch let error as AppError {
            return errorResponse(error, request: request, context: context)
        }
    }

    @GET("/robots.txt")
    @Sendable func robots(request: Request, context: Context) async throws -> Response {
        let body = "User-agent: *\nDisallow: \(Self.$Routing.reach.path)\nDisallow: \(Self.$Routing.popular.path)\n"
        return Response(
            status: .ok,
            headers: [.contentType: "text/plain; charset=utf-8"],
            body: .init(byteBuffer: ByteBuffer(string: body))
        )
    }

    func errorResponse(_ error: AppError, url: String? = nil, request: Request, context: Context) -> Response {
        context.logger.debug("error page", metadata: ["error": "\(error)"])
        var headers: HTTPFields = [.cacheControl: "no-store"]
        if error == .rateLimited {
            headers[.retryAfter] = String(app.config.rateWindowSeconds)
        }
        return HTMLResponse(status: .init(code: error.status), additionalHeaders: headers) {
            ErrorPage(paths: Self.paths, error: error, url: url)
        }
        .response(from: request, context: context)
    }

    static var resultHeaders: HTTPFields { [.cacheControl: "private, max-age=300"] }

    static func client(_ context: Context) -> String {
        context.clientAddress ?? "unknown"
    }

    static func describe(_ error: any Error, expecting: String) -> String {
        switch error as? MastodonURLError {
            case .disallowedHost(let host):
                "\(host) isn't a public instance address."
            default:
                "Enter \(expecting)."
        }
    }
}
