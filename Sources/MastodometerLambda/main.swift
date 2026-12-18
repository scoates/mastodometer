import AWSLambdaEvents
import HummingbirdLambda
import MastodometerCore
import MastodometerWeb

// Lambda entry point, invoked through an API Gateway HTTP API (payload format 2.0).
let logger = Bootstrap.logger(label: "mastodometer")
let httpClient = MastodonHTTPClient.makeHTTPClient()
let app = await Bootstrap.makeApp(config: AppConfig.fromEnvironment(), httpClient: httpClient, logger: logger)
let responder: ContextAdapter<BasicLambdaRequestContext<APIGatewayV2Request>> = AppRouter.responder(app: app) {
    $0.event.context.http.sourceIp
}
let lambda = APIGatewayV2LambdaFunction(responder: responder, logger: logger)
try await lambda.runService()
