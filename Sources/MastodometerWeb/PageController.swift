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
        HTMLResponse { IndexPage(paths: Self.paths, maxPopular: app.config.popularBrowserMax) }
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
        let serverFetch = Self.isServerFetch(request)
        let options = popularOptions(request, serverFetch: serverFetch)
        if Links.pathForm(url) != nil, (try? AccountReference(url: url)) != nil {
            let target = Links.popular(
                Self.paths.popular,
                url: url,
                options: options,
                defaultLimit: popularDefaultLimit(serverFetch: serverFetch),
                serverFetch: serverFetch
            )
            return Self.redirect(target, context: context)
        }
        return await renderPopular(url: url, options: options, serverFetch: serverFetch, request: request, context: context)
    }

    /// `/popular/<profile URL without https://>`. Registered in `AppRouter`.
    @Sendable func popularFromPath(request: Request, context: Context) async throws -> Response {
        let url = Links.url(fromPath: request.uri.path, base: Self.paths.popular) ?? ""
        let serverFetch = Self.isServerFetch(request)
        return await renderPopular(
            url: url,
            options: popularOptions(request, serverFetch: serverFetch),
            serverFetch: serverFetch,
            request: request,
            context: context
        )
    }

    /// The page whose posts the visitor's browser fetches, or with
    /// `serverFetch` (visitors without JavaScript) the page this site fetches.
    func renderPopular(url: String, options: PopularOptions, serverFetch: Bool, request: Request, context: Context) async -> Response {
        context.logger.debug("popular request", metadata: ["url": "\(url)", "limit": "\(options.limit)", "sort": "\(options.sort)"])
        do {
            let reference: AccountReference
            do {
                reference = try AccountReference(url: url)
            } catch {
                throw AppError.badInput(Self.describe(error, expecting: "a profile URL like https://scoat.es/@sean"))
            }
            guard serverFetch else {
                let served = try await app.account(reference, client: Self.client(context))
                // The browser's default limit means "as many as allowed", which
                // for the server-fetched page is its own default.
                var serverOptions = options
                serverOptions.limit =
                    options.limit == popularDefaultLimit(serverFetch: false)
                    ? popularDefaultLimit(serverFetch: true)
                    : min(options.limit, app.config.popularMax)
                let serverFetchURL = Links.popular(
                    Self.paths.popular,
                    url: url,
                    options: serverOptions,
                    defaultLimit: popularDefaultLimit(serverFetch: true),
                    serverFetch: true
                )
                return HTMLResponse(additionalHeaders: Self.resultHeaders) {
                    PopularShell(
                        paths: Self.paths,
                        url: url,
                        account: served.snapshot,
                        options: options,
                        maxLimit: app.config.popularBrowserMax,
                        renderPath: Self.$Routing.popularRender.path,
                        serverFetchURL: serverFetchURL
                    )
                }
                .response(from: request, context: context)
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

    /// Browser-fetched pages read every post up to the cap unless asked for
    /// fewer; server-fetched pages default to `PopularOptions.defaultLimit`.
    func popularDefaultLimit(serverFetch: Bool) -> Int {
        serverFetch ? PopularOptions.defaultLimit(max: app.config.popularMax) : app.config.popularBrowserMax
    }

    func popularOptions(_ request: Request, serverFetch: Bool) -> PopularOptions {
        let query = request.uri.queryParameters
        let maxLimit = serverFetch ? app.config.popularMax : app.config.popularBrowserMax
        return PopularOptions(
            sort: query.get("sort").flatMap(PopularSort.init(rawValue:)) ?? .boosts,
            limit: min(max(query.get("limit", as: Int.self) ?? popularDefaultLimit(serverFetch: serverFetch), 1), maxLimit),
            showAll: ["1", "on", "true"].contains(query.get("all") ?? "")
        )
    }

    static func isServerFetch(_ request: Request) -> Bool {
        request.uri.queryParameters.get("fetch") == "server"
    }

    /// Lays out posts the visitor's browser fetched. The posts are checked and
    /// cleaned as if fetched here, rendered, and discarded. Only JSON is
    /// accepted, which an HTML form on another site can't send.
    @POST("/popular/render")
    @Sendable func popularRender(request: Request, context: Context) async throws -> Response {
        guard request.headers[.contentType]?.lowercased().hasPrefix("application/json") == true else {
            return Self.plainText("Send the posts as JSON.", status: .unsupportedMediaType)
        }
        guard await app.allowRender(client: Self.client(context)) else {
            return Self.plainText("Too many requests from your address. Wait a few minutes and try again.", status: .tooManyRequests)
        }
        let body: PopularRenderRequest
        do {
            let buffer = try await request.body.collect(upTo: PopularRenderRequest.maxBytes)
            body = try MastodonJSON.decoder().decode(PopularRenderRequest.self, from: Data(buffer.readableBytesView))
        } catch {
            context.logger.debug("render request unreadable", metadata: ["error": "\(error)"])
            return Self.plainText("The posts couldn't be read.", status: .badRequest)
        }
        guard body.posts.count <= PopularRenderRequest.maxPosts, let reference = try? AccountReference(url: body.url) else {
            return Self.plainText("The posts couldn't be read.", status: .badRequest)
        }
        let maxLimit = app.config.popularBrowserMax
        let options = PopularOptions(
            sort: PopularSort(rawValue: body.sort) ?? .boosts,
            limit: min(max(body.limit, 1), maxLimit),
            showAll: body.all
        )
        let posts = options.sort.sorted(body.posts.map(\.popularPost))
        context.logger.debug("render", metadata: ["posts": "\(posts.count)", "examined": "\(body.examined)", "stopped": "\(body.stopped)"])
        let fragment = PopularFragment(
            host: reference.host,
            stopped: body.stopped,
            results: PopularResults(
                handle: body.handle,
                listed: posts,
                examinedCount: max(body.examined, posts.count),
                options: options,
                links: PopularLinks(base: Self.paths.popular, url: body.url, defaultLimit: maxLimit, serverFetch: false),
                reachPath: Self.paths.reach
            )
        )
        return Response(
            status: .ok,
            headers: [.contentType: "text/html; charset=utf-8", .cacheControl: "no-store"],
            body: .init(byteBuffer: ByteBuffer(string: fragment.render()))
        )
    }

    /// The site's script. Its URL carries the script's hash, so it can be
    /// cached for a day.
    @GET("/app.js")
    @Sendable func script(request: Request, context: Context) async throws -> Response {
        Response(
            status: .ok,
            headers: [.contentType: "text/javascript; charset=utf-8", .cacheControl: "public, max-age=86400"],
            body: .init(byteBuffer: ByteBuffer(string: AppScript.js))
        )
    }

    static func plainText(_ text: String, status: HTTPResponse.Status) -> Response {
        Response(
            status: status,
            headers: [.contentType: "text/plain; charset=utf-8", .cacheControl: "no-store"],
            body: .init(byteBuffer: ByteBuffer(string: text))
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
