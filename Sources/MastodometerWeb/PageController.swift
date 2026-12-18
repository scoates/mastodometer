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

    /// `/reach?url=…`, from the form. Redirects to the path form when the URL
    /// allows it.
    @GET("/reach")
    @Sendable func reach(request: Request, context: Context) async throws -> Response {
        let query = request.uri.queryParameters
        let url = Links.normalized(query.get("url") ?? "")
        let parameters = Self.reachParameters(request)
        if Links.pathForm(url) != nil, (try? PostURL(url: url)) != nil {
            return Self.redirect(Links.reach(Self.paths.reach, url: url, parameters: parameters), context: context)
        }
        return await renderReach(url: url, parameters: parameters, request: request, context: context)
    }

    /// `/reach/<post URL without https://>`. Registered in `AppRouter`, since
    /// the macro router has no catch-all routes.
    @Sendable func reachFromPath(request: Request, context: Context) async throws -> Response {
        let url = Links.url(fromPath: request.uri.path, base: Self.paths.reach) ?? ""
        return await renderReach(url: url, parameters: Self.reachParameters(request), request: request, context: context)
    }

    func renderReach(url: String, parameters: ReachParameters, request: Request, context: Context) async -> Response {
        context.logger.debug("reach request", metadata: ["url": "\(url)"])
        do {
            let post: PostURL
            do {
                post = try PostURL(url: url)
            } catch {
                throw AppError.badInput(Self.describe(error, expecting: "a post URL like https://scoat.es/@sean/117560590615911138"))
            }
            let served = try await app.reach(post, client: Self.client(context))
            return HTMLResponse(additionalHeaders: Self.resultHeaders) {
                ReachPage(paths: Self.paths, url: url, snapshot: served.snapshot, parameters: parameters, cached: served.cached)
            }
            .response(from: request, context: context)
        } catch let error as AppError {
            return errorResponse(error, url: url, request: request, context: context)
        } catch {
            return errorResponse(.upstream(String(describing: error)), url: url, request: request, context: context)
        }
    }

    /// `/popular?url=…`, from the form. Redirects to the path form when the URL
    /// allows it.
    @GET("/popular")
    @Sendable func popular(request: Request, context: Context) async throws -> Response {
        let query = request.uri.queryParameters
        let url = Links.normalized(query.get("url") ?? "")
        let options = popularOptions(request)
        if Links.pathForm(url) != nil, (try? AccountReference(url: url)) != nil {
            let target = Links.popular(Self.paths.popular, url: url, options: options, defaultLimit: defaultPopularLimit)
            return Self.redirect(target, context: context)
        }
        return await renderPopular(url: url, options: options, request: request, context: context)
    }

    /// `/popular/<profile URL without https://>`. Registered in `AppRouter`.
    @Sendable func popularFromPath(request: Request, context: Context) async throws -> Response {
        let url = Links.url(fromPath: request.uri.path, base: Self.paths.popular) ?? ""
        return await renderPopular(url: url, options: popularOptions(request), request: request, context: context)
    }

    func renderPopular(url: String, options: PopularOptions, request: Request, context: Context) async -> Response {
        context.logger.debug("popular request", metadata: ["url": "\(url)", "limit": "\(options.limit)", "sort": "\(options.sort)"])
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
                    options: options,
                    maxLimit: app.config.popularMax,
                    cached: served.cached
                )
            }
            .response(from: request, context: context)
        } catch let error as AppError {
            return errorResponse(error, request: request, context: context)
        } catch {
            return errorResponse(.upstream(String(describing: error)), request: request, context: context)
        }
    }

    var defaultPopularLimit: Int {
        PopularOptions.defaultLimit(max: app.config.popularMax)
    }

    func popularOptions(_ request: Request) -> PopularOptions {
        let query = request.uri.queryParameters
        let maxLimit = app.config.popularMax
        return PopularOptions(
            sort: query.get("sort").flatMap(PopularSort.init(rawValue:)) ?? .boosts,
            limit: min(max(query.get("limit", as: Int.self) ?? defaultPopularLimit, 1), maxLimit),
            showAll: ["1", "on", "true"].contains(query.get("all") ?? "")
        )
    }

    static func reachParameters(_ request: Request) -> ReachParameters {
        let query = request.uri.queryParameters
        return ReachParameters(
            overlap: query.get("overlap", as: Double.self) ?? ReachParameters.default.overlap,
            decayRate: query.get("decay", as: Double.self) ?? ReachParameters.default.decayRate
        )
    }

    static func redirect(_ location: String, context: Context) -> Response {
        context.logger.debug("redirect", metadata: ["location": "\(location)"])
        return Response(status: .seeOther, headers: [.location: location])
    }

    /// The app's ActivityPub actor, which signed fetches name as their key's owner.
    @GET("/actor")
    @Sendable func actor(request: Request, context: Context) async throws -> Response {
        guard let actor = app.actor else {
            return Response(status: .notFound)
        }
        return Self.json(actor.document, contentType: "application/activity+json")
    }

    @GET("/actor/outbox")
    @Sendable func outbox(request: Request, context: Context) async throws -> Response {
        guard let actor = app.actor else {
            return Response(status: .notFound)
        }
        return Self.json(actor.outbox, contentType: "application/activity+json")
    }

    /// Accepts deliveries and discards them; the actor follows no one, so
    /// nothing sent here needs handling.
    @POST("/actor/inbox")
    @Sendable func inbox(request: Request, context: Context) async throws -> Response {
        context.logger.debug("inbox delivery discarded")
        return Response(status: .accepted)
    }

    @GET("/.well-known/webfinger")
    @Sendable func webFinger(request: Request, context: Context) async throws -> Response {
        let resource = request.uri.queryParameters.get("resource") ?? ""
        guard let answer = app.actor?.webFinger(resource: resource) else {
            return Response(status: .notFound)
        }
        return Self.json(answer, contentType: "application/jrd+json")
    }

    static func json(_ value: JSONValue, contentType: String) -> Response {
        Response(
            status: .ok,
            headers: [.contentType: contentType],
            body: .init(byteBuffer: ByteBuffer(string: AppActor.encode(value)))
        )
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
                "\(host) isn't a public server address."
            default:
                "Enter \(expecting)."
        }
    }
}
