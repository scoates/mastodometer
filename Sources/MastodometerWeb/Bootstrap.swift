import AsyncHTTPClient
import Configuration
import Foundation
import Logging
import MastodometerCore
import SotoDynamoDB
import SotoSSM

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
    /// one otherwise, and ActivityPub requests signed when an actor key is
    /// configured. The AWS client lives for the whole process.
    public static func makeApp(config: AppConfig, httpClient: HTTPClient, logger: Logger) async -> Mastodometer {
        let api = MastodonHTTPClient(
            httpClient: httpClient,
            requestTimeout: .seconds(config.upstreamTimeoutSeconds),
            logger: logger
        )
        let needsAWS = config.tableName != nil || (config.actorKeyParameter != nil && config.actorKeyFile == nil)
        let awsClient = needsAWS ? AWSClient(logger: logger) : nil

        let signer = await loadSigner(config: config, awsClient: awsClient, logger: logger)
        let activityPub = ActivityPubHTTPClient(
            httpClient: httpClient,
            requestTimeout: .seconds(config.upstreamTimeoutSeconds),
            signer: signer,
            logger: logger
        )
        let actor = signer.map { AppActor(base: config.publicURL, publicKeyPEM: $0.publicKeyPEM) }

        let store: any Store
        if let tableName = config.tableName, let awsClient {
            logger.info("using DynamoDB", metadata: ["table": "\(tableName)", "region": "\(config.awsRegion)"])
            let dynamo = DynamoDB(client: awsClient, region: Region(rawValue: config.awsRegion))
            store = DynamoStore(dynamo: dynamo, tableName: tableName, logger: logger)
        } else {
            logger.info("TABLE_NAME unset; using an in-memory store")
            store = MemoryStore()
        }
        return Mastodometer(api: api, activityPub: activityPub, actor: actor, store: store, config: config, logger: logger)
    }

    /// The actor's signer, from `ACTOR_KEY_FILE` or the SSM parameter named by
    /// `ACTOR_KEY_PARAMETER`. Nil, with requests going unsigned, when neither
    /// is set or the key can't be read.
    static func loadSigner(config: AppConfig, awsClient: AWSClient?, logger: Logger) async -> HTTPSigner? {
        let keyID = AppActor.keyID(base: config.publicURL)
        let pem: String
        do {
            if let file = config.actorKeyFile {
                pem = try String(contentsOfFile: file, encoding: .utf8)
                logger.info("actor key read from file", metadata: ["keyID": "\(keyID)"])
            } else if let name = config.actorKeyParameter, let awsClient {
                let ssm = SSM(client: awsClient, region: Region(rawValue: config.awsRegion))
                let output = try await ssm.getParameter(.init(name: name, withDecryption: true))
                guard let value = output.parameter?.value else {
                    logger.error("actor key parameter has no value; requests will be unsigned", metadata: ["parameter": "\(name)"])
                    return nil
                }
                pem = value
                logger.info("actor key read from SSM", metadata: ["parameter": "\(name)", "keyID": "\(keyID)"])
            } else {
                logger.info("no actor key configured; ActivityPub requests will be unsigned")
                return nil
            }
            return try HTTPSigner(keyID: keyID, pem: pem)
        } catch {
            logger.error("actor key unusable; requests will be unsigned", metadata: ["error": "\(error)"])
            return nil
        }
    }
}
