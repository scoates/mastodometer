import Foundation

/// The subset of Mastodon's Account entity this app reads.
/// https://docs.joinmastodon.org/entities/Account/
public struct Account: Codable, Sendable, Equatable {
    public struct Field: Codable, Sendable, Equatable {
        public let name: String
        public let value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public let id: String
    public let acct: String
    public let url: String?
    public let note: String
    public let fields: [Field]
    public let followersCount: Int
    public let bot: Bool?
    /// Added in Mastodon 4.0; absent or null on older and many remote servers.
    public let noindex: Bool?
    /// Added in Mastodon 4.3. Opt-in, so false is the default for most accounts.
    public let indexable: Bool?
    public let discoverable: Bool?

    public init(
        id: String,
        acct: String,
        url: String? = nil,
        note: String = "",
        fields: [Field] = [],
        followersCount: Int,
        bot: Bool? = nil,
        noindex: Bool? = nil,
        indexable: Bool? = nil,
        discoverable: Bool? = nil
    ) {
        self.id = id
        self.acct = acct
        self.url = url
        self.note = note
        self.fields = fields
        self.followersCount = followersCount
        self.bot = bot
        self.noindex = noindex
        self.indexable = indexable
        self.discoverable = discoverable
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        acct = try container.decode(String.self, forKey: .acct)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        fields = try container.decodeIfPresent([Field].self, forKey: .fields) ?? []
        followersCount = try container.decodeIfPresent(Int.self, forKey: .followersCount) ?? 0
        bot = try container.decodeIfPresent(Bool.self, forKey: .bot)
        noindex = try container.decodeIfPresent(Bool.self, forKey: .noindex)
        indexable = try container.decodeIfPresent(Bool.self, forKey: .indexable)
        discoverable = try container.decodeIfPresent(Bool.self, forKey: .discoverable)
    }
}

/// The subset of Mastodon's Status entity this app reads.
/// https://docs.joinmastodon.org/entities/Status/
public struct Status: Codable, Sendable, Equatable {
    public let id: String
    public let url: String?
    public let createdAt: String
    public let content: String
    public let reblogsCount: Int
    /// Added in Mastodon 4.5; nil means the instance doesn't report quotes.
    public let quotesCount: Int?
    public let account: Account

    public init(
        id: String,
        url: String?,
        createdAt: String,
        content: String,
        reblogsCount: Int = 0,
        quotesCount: Int? = nil,
        account: Account
    ) {
        self.id = id
        self.url = url
        self.createdAt = createdAt
        self.content = content
        self.reblogsCount = reblogsCount
        self.quotesCount = quotesCount
        self.account = account
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        reblogsCount = try container.decodeIfPresent(Int.self, forKey: .reblogsCount) ?? 0
        quotesCount = try container.decodeIfPresent(Int.self, forKey: .quotesCount)
        account = try container.decode(Account.self, forKey: .account)
    }
}

public enum MastodonJSON {
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}
