import Configuration
import Hummingbird
import MastodometerCore
import MastodometerWeb

// Local development server. Uses an in-memory store unless TABLE_NAME is set.
let logger = Bootstrap.logger(label: "mastodometer")
let reader = ConfigReader(provider: EnvironmentVariablesProvider())
let host = reader.string(forKey: "http.host", default: "127.0.0.1")
let port = reader.int(forKey: "http.port", default: 8080)

let httpClient = MastodonHTTPClient.makeHTTPClient()
let app = await Bootstrap.makeApp(config: AppConfig.fromEnvironment(), httpClient: httpClient, logger: logger)
let responder: ContextAdapter<LocalRequestContext> = AppRouter.responder(app: app) { $0.clientAddress }
let application = Application(
    responder: responder,
    configuration: .init(address: .hostname(host, port: port), serverName: "mastodometer"),
    logger: logger
)
do {
    try await application.runService()
} catch {
    logger.error("server stopped", metadata: ["error": "\(error)"])
}
let _: Void = try await httpClient.shutdown()
