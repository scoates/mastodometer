import Hummingbird
import Logging

/// The source an `AppRequestContext` is built from: the outer runtime's logger
/// and the client's IP address.
public struct AppContextSource: RequestContextSource {
    public let logger: Logger
    public let clientAddress: String?

    public init(logger: Logger, clientAddress: String?) {
        self.logger = logger
        self.clientAddress = clientAddress
    }
}

/// The context the app's routes run with, whether behind Lambda or the local
/// server. `ContextAdapter` builds it from either runtime's own context.
public struct AppRequestContext: RequestContext {
    public typealias Source = AppContextSource

    public var coreContext: CoreRequestContextStorage
    /// Rate-limit identity.
    public let clientAddress: String?

    public init(source: AppContextSource) {
        self.coreContext = .init(source: source)
        self.clientAddress = source.clientAddress
    }
}

/// Runs the app's router under another runtime's context type.
public struct ContextAdapter<Outer: RequestContext>: HTTPResponder {
    public typealias Context = Outer

    let inner: any HTTPResponder<AppRequestContext>
    let clientAddress: @Sendable (Outer) -> String?

    public init(inner: any HTTPResponder<AppRequestContext>, clientAddress: @escaping @Sendable (Outer) -> String?) {
        self.inner = inner
        self.clientAddress = clientAddress
    }

    public func respond(to request: Request, context: Outer) async throws -> Response {
        let source = AppContextSource(logger: context.logger, clientAddress: clientAddress(context))
        guard request.method == .head else {
            return try await inner.respond(to: request, context: AppRequestContext(source: source))
        }
        // HEAD runs as GET with the body dropped, so every GET route answers it.
        var head = request.head
        head.method = .get
        var response = try await inner.respond(to: Request(head: head, body: request.body), context: AppRequestContext(source: source))
        response.body = ResponseBody()
        return response
    }
}

/// Context for the local Hummingbird server: the address of the connecting socket.
public struct LocalRequestContext: RequestContext {
    public var coreContext: CoreRequestContextStorage
    public let clientAddress: String?

    public init(source: ApplicationRequestContextSource) {
        self.coreContext = .init(source: source)
        self.clientAddress = source.channel.remoteAddress?.ipAddress
    }
}
