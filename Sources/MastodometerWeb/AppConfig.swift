import Configuration
import Foundation

/// Runtime settings. Each key maps to an environment variable by uppercasing and
/// replacing dots and camel-case boundaries with underscores, so `cache.ttl.reach`
/// is `CACHE_TTL_REACH` and `rate.fresh.perWindow` is `RATE_FRESH_PER_WINDOW`.
public struct AppConfig: Sendable {
    /// DynamoDB table name. When unset, an in-memory store is used.
    public var tableName: String?
    public var awsRegion: String
    /// Seconds a reach lookup stays cached.
    public var reachCacheTTL: Int
    /// Seconds a popular-posts lookup stays cached.
    public var popularCacheTTL: Int
    /// Seconds of upstream work allowed per request.
    public var deadlineSeconds: Int
    /// Seconds allowed for each upstream HTTP request.
    public var upstreamTimeoutSeconds: Int
    /// Pages of 80 boosters to read from `reblogged_by`.
    public var boosterPages: Int
    /// Most recent posts read for the popular-posts page when the server
    /// fetches them (visitors without JavaScript).
    public var popularMax: Int
    /// Most recent posts the visitor's browser fetches for the popular-posts page.
    public var popularBrowserMax: Int
    /// Lookups that miss the cache, per client per window.
    public var freshPerWindow: Int
    /// All lookups, cached or not, per client per window.
    public var totalPerWindow: Int
    /// Rate-limit window in seconds.
    public var rateWindowSeconds: Int
    /// HMAC key for hashing client addresses in rate-limit keys. Empty means a
    /// random key per process.
    public var rateSalt: String
    /// The app's public base URL, without a trailing slash. The ActivityPub
    /// actor's ID and key ID are under it.
    public var publicURL: String
    /// SSM SecureString parameter holding the actor's PEM private key.
    public var actorKeyParameter: String?
    /// A file holding the actor's PEM private key, for local runs. Used
    /// instead of `actorKeyParameter` when both are set.
    public var actorKeyFile: String?

    public init(
        tableName: String? = nil,
        awsRegion: String = "ca-central-1",
        reachCacheTTL: Int = 600,
        popularCacheTTL: Int = 900,
        deadlineSeconds: Int = 10,
        upstreamTimeoutSeconds: Int = 4,
        boosterPages: Int = 4,
        popularMax: Int = 200,
        popularBrowserMax: Int = 10_000,
        freshPerWindow: Int = 10,
        totalPerWindow: Int = 60,
        rateWindowSeconds: Int = 600,
        rateSalt: String = "",
        publicURL: String = "http://127.0.0.1:8080",
        actorKeyParameter: String? = nil,
        actorKeyFile: String? = nil
    ) {
        self.tableName = tableName
        self.awsRegion = awsRegion
        self.reachCacheTTL = reachCacheTTL
        self.popularCacheTTL = popularCacheTTL
        self.deadlineSeconds = deadlineSeconds
        self.upstreamTimeoutSeconds = upstreamTimeoutSeconds
        self.boosterPages = boosterPages
        self.popularMax = popularMax
        self.popularBrowserMax = popularBrowserMax
        self.freshPerWindow = freshPerWindow
        self.totalPerWindow = totalPerWindow
        self.rateWindowSeconds = rateWindowSeconds
        self.rateSalt = rateSalt
        self.publicURL = publicURL.hasSuffix("/") ? String(publicURL.dropLast()) : publicURL
        self.actorKeyParameter = actorKeyParameter
        self.actorKeyFile = actorKeyFile
    }

    public init(reader: ConfigReader) {
        let defaults = AppConfig()
        let table = reader.string(forKey: "table.name")
        let keyParameter = reader.string(forKey: "actor.key.parameter")
        let keyFile = reader.string(forKey: "actor.key.file")
        self.init(
            tableName: (table?.isEmpty ?? true) ? nil : table,
            awsRegion: reader.string(forKey: "aws.region", default: defaults.awsRegion),
            reachCacheTTL: reader.int(forKey: "cache.ttl.reach", default: defaults.reachCacheTTL),
            popularCacheTTL: reader.int(forKey: "cache.ttl.popular", default: defaults.popularCacheTTL),
            deadlineSeconds: reader.int(forKey: "limits.deadline", default: defaults.deadlineSeconds),
            upstreamTimeoutSeconds: reader.int(forKey: "limits.upstream.timeout", default: defaults.upstreamTimeoutSeconds),
            boosterPages: reader.int(forKey: "limits.boosters.pages", default: defaults.boosterPages),
            popularMax: min(max(reader.int(forKey: "limits.popular.max", default: defaults.popularMax), 1), 400),
            popularBrowserMax: min(max(reader.int(forKey: "limits.popular.browserMax", default: defaults.popularBrowserMax), 1), 10_000),
            freshPerWindow: reader.int(forKey: "rate.fresh.perWindow", default: defaults.freshPerWindow),
            totalPerWindow: reader.int(forKey: "rate.total.perWindow", default: defaults.totalPerWindow),
            rateWindowSeconds: max(reader.int(forKey: "rate.window", default: defaults.rateWindowSeconds), 1),
            rateSalt: reader.string(forKey: "rate.salt", isSecret: true, default: defaults.rateSalt),
            publicURL: reader.string(forKey: "public.url", default: defaults.publicURL),
            actorKeyParameter: (keyParameter?.isEmpty ?? true) ? nil : keyParameter,
            actorKeyFile: (keyFile?.isEmpty ?? true) ? nil : keyFile
        )
    }

    public static func fromEnvironment() -> AppConfig {
        AppConfig(reader: ConfigReader(provider: EnvironmentVariablesProvider()))
    }
}
