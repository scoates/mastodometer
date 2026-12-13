import AsyncHTTPClient
import Configuration
import Logging
import MastodometerCore
import SotoDynamoDB

/// Builds the app the same way for the Lambda and the local server.
public enum Bootstrap {
    /// A logger at the level named by `LOG_LEVEL` (default `info`).
    public static func logger(label: String) -> Logger {
        let reader = ConfigReader(provider: EnvironmentVariablesProvider())
        var logger = Logger(label: label)
        let level = reader.string(forKey: "log.level", default: "info")
        logger.logLevel = Logger.Level(rawValue: level.lowercased()) ?? .info
        return logger
    }

    /// The app, with a DynamoDB store when `TABLE_NAME` is set and an in-memory
    /// one otherwise. The AWS client lives for the whole process.
    public static func makeApp(config: AppConfig, httpClient: HTTPClient, logger: Logger) -> Mastodometer {
        let api = MastodonHTTPClient(
            httpClient: httpClient,
            requestTimeout: .seconds(config.upstreamTimeoutSeconds),
            logger: logger
        )
        let store: any Store
        if let tableName = config.tableName {
            logger.info("using DynamoDB", metadata: ["table": "\(tableName)", "region": "\(config.awsRegion)"])
            let awsClient = AWSClient(logger: logger)
            let dynamo = DynamoDB(client: awsClient, region: Region(rawValue: config.awsRegion))
            store = DynamoStore(dynamo: dynamo, tableName: tableName, logger: logger)
        } else {
            logger.info("TABLE_NAME unset; using an in-memory store")
            store = MemoryStore()
        }
        return Mastodometer(api: api, store: store, config: config, logger: logger)
    }
}
