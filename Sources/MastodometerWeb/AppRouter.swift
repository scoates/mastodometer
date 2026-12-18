import Crypto
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdMacroRouting

extension HTTPField.Name {
    // A constant, valid field name.
    static var referrerPolicy: Self { .init("Referrer-Policy")! }
}

/// Nothing loads from off-site except images, which attachment previews load
/// from each server's media host. The only script allowed is the layout's,
/// by its hash.
enum ContentSecurityPolicy {
    static let header: String = {
        let hash = Data(SHA256.hash(data: Data(Script.js.utf8))).base64EncodedString()
        return "default-src 'none'; script-src 'sha256-\(hash)'; style-src 'unsafe-inline'; img-src https:; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
    }()
}

/// Adds the content security policy and other headers that limit what pages can do.
struct SecurityHeadersMiddleware<Context: RequestContext>: RouterMiddleware {
    func handle(_ request: Request, context: Context, next: (Request, Context) async throws -> Response) async throws -> Response {
        var response = try await next(request, context)
        response.headers[.contentSecurityPolicy] = ContentSecurityPolicy.header
        response.headers[.xContentTypeOptions] = "nosniff"
        response.headers[.referrerPolicy] = "no-referrer"
        return response
    }
}

public enum AppRouter {
    public static func build(app: Mastodometer) -> Router<AppRequestContext> {
        let router = Router(context: AppRequestContext.self)
        router.add(middleware: SecurityHeadersMiddleware())
        let controller = PageController(app: app)
        router.addRoutes(controller.$routes)
        router.get("\(PageController.paths.reach)/**", use: controller.reachFromPath)
        router.get("\(PageController.paths.popular)/**", use: controller.popularFromPath)
        return router
    }

    /// The app's responder for a runtime whose context is `Outer`.
    public static func responder<Outer: RequestContext>(
        app: Mastodometer,
        clientAddress: @escaping @Sendable (Outer) -> String?
    ) -> ContextAdapter<Outer> {
        ContextAdapter(inner: build(app: app).buildResponder(), clientAddress: clientAddress)
    }
}
