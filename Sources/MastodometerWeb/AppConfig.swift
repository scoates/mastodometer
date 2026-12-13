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
    /// Seconds a quotes lookup stays cached.
    public var quotesCacheTTL: Int
    /// Seconds of upstream work allowed per request.
    public var deadlineSeconds: Int
    /// Seconds allowed for each upstream HTTP request.
    public var upstreamTimeoutSeconds: Int
    /// Pages of 80 boosters to read from `reblogged_by`.
    public var boosterPages: Int
    /// Most recent posts examined by the quotes lookup.
    public var quotesMax: Int
    /// Lookups that miss the cache, per client per window.
    public var freshPerWindow: Int
    /// All lookups, cached or not, per client per window.
    public var totalPerWindow: Int
    /// Rate-limit window in seconds.
    public var rateWindowSeconds: Int
    /// HMAC key for hashing client addresses in rate-limit keys. Empty means a
    /// random key per process.
    public var rateSalt: String

    public init(
        tableName: String? = nil,
        awsRegion: String = "ca-central-1",
        reachCacheTTL: Int = 600,
        quotesCacheTTL: Int = 900,
        deadlineSeconds: Int = 10,
        upstreamTimeoutSeconds: Int = 4,
        boosterPages: Int = 4,
        quotesMax: Int = 200,
        freshPerWindow: Int = 10,
        totalPerWindow: Int = 60,
        rateWindowSeconds: Int = 600,
        rateSalt: String = ""
    ) {
        self.tableName = tableName
        self.awsRegion = awsRegion
        self.reachCacheTTL = reachCacheTTL
        self.quotesCacheTTL = quotesCacheTTL
        self.deadlineSeconds = deadlineSeconds
        self.upstreamTimeoutSeconds = upstreamTimeoutSeconds
        self.boosterPages = boosterPages
        self.quotesMax = quotesMax
        self.freshPerWindow = freshPerWindow
        self.totalPerWindow = totalPerWindow
        self.rateWindowSeconds = rateWindowSeconds
        self.rateSalt = rateSalt
    }

    public init(reader: ConfigReader) {
        let defaults = AppConfig()
        let table = reader.string(forKey: "table.name")
        self.init(
            tableName: (table?.isEmpty ?? true) ? nil : table,
            awsRegion: reader.string(forKey: "aws.region", default: defaults.awsRegion),
            reachCacheTTL: reader.int(forKey: "cache.ttl.reach", default: defaults.reachCacheTTL),
            quotesCacheTTL: reader.int(forKey: "cache.ttl.quotes", default: defaults.quotesCacheTTL),
            deadlineSeconds: reader.int(forKey: "limits.deadline", default: defaults.deadlineSeconds),
            upstreamTimeoutSeconds: reader.int(forKey: "limits.upstream.timeout", default: defaults.upstreamTimeoutSeconds),
            boosterPages: reader.int(forKey: "limits.boosters.pages", default: defaults.boosterPages),
            quotesMax: min(max(reader.int(forKey: "limits.quotes.max", default: defaults.quotesMax), 1), 1000),
            freshPerWindow: reader.int(forKey: "rate.fresh.perWindow", default: defaults.freshPerWindow),
            totalPerWindow: reader.int(forKey: "rate.total.perWindow", default: defaults.totalPerWindow),
            rateWindowSeconds: max(reader.int(forKey: "rate.window", default: defaults.rateWindowSeconds), 1),
            rateSalt: reader.string(forKey: "rate.salt", isSecret: true, default: defaults.rateSalt)
        )
    }

    public static func fromEnvironment() -> AppConfig {
        AppConfig(reader: ConfigReader(provider: EnvironmentVariablesProvider()))
    }
}
