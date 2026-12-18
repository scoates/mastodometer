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
    public let displayName: String
    public let url: String?
    public let note: String
    public let fields: [Field]
    public let followersCount: Int
    /// Posts, boosts and replies; nil when the server leaves it out.
    public let statusesCount: Int?
    public let bot: Bool?
    /// Added in Mastodon 4.0; absent or null on older and many remote servers.
    public let noindex: Bool?
    /// Added in Mastodon 4.3. Opt-in, so false is the default for most accounts.
    public let indexable: Bool?
    public let discoverable: Bool?

    public init(
        id: String,
        acct: String,
        displayName: String = "",
        url: String? = nil,
        note: String = "",
        fields: [Field] = [],
        followersCount: Int,
        statusesCount: Int? = nil,
        bot: Bool? = nil,
        noindex: Bool? = nil,
        indexable: Bool? = nil,
        discoverable: Bool? = nil
    ) {
        self.id = id
        self.acct = acct
        self.displayName = displayName
        self.url = url
        self.note = note
        self.fields = fields
        self.followersCount = followersCount
        self.statusesCount = statusesCount
        self.bot = bot
        self.noindex = noindex
        self.indexable = indexable
        self.discoverable = discoverable
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        acct = try container.decode(String.self, forKey: .acct)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        url = try container.decodeIfPresent(String.self, forKey: .url)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        fields = try container.decodeIfPresent([Field].self, forKey: .fields) ?? []
        followersCount = try container.decodeIfPresent(Int.self, forKey: .followersCount) ?? 0
        statusesCount = try container.decodeIfPresent(Int.self, forKey: .statusesCount)
        bot = try container.decodeIfPresent(Bool.self, forKey: .bot)
        noindex = try container.decodeIfPresent(Bool.self, forKey: .noindex)
        indexable = try container.decodeIfPresent(Bool.self, forKey: .indexable)
        discoverable = try container.decodeIfPresent(Bool.self, forKey: .discoverable)
    }
}

/// A post's attachment, reduced to what the pages show. Cached with snapshots.
public struct MediaAttachment: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case image
        case gifv
        case video
        case audio
        case unknown
    }

    static let descriptionLimit = 500

    public let kind: Kind
    /// The full file, https only.
    public let url: String?
    /// A still image, https only. Video and audio have one too, when the instance made one.
    public let previewURL: String?
    /// The alt text, cut to `descriptionLimit` characters; empty when there is none.
    public let description: String

    public init(kind: Kind, url: String?, previewURL: String?, description: String) {
        self.kind = kind
        self.url = url
        self.previewURL = previewURL
        self.description = description
    }
}

/// Returns `url` if it is an absolute https URL with a host, so links and image
/// sources taken from an instance's API can't use another scheme.
public func httpsURL(_ url: String?) -> String? {
    guard
        let url,
        let components = URLComponents(string: url),
        components.scheme?.lowercased() == "https",
        components.host?.isEmpty == false
    else {
        return nil
    }
    return url
}

/// The subset of Mastodon's Status entity this app reads.
/// https://docs.joinmastodon.org/entities/Status/
public struct Status: Decodable, Sendable, Equatable {
    public let id: String
    public let url: String?
    public let createdAt: String
    public let content: String
    /// The content warning; empty when there is none.
    public let spoilerText: String
    /// True when the author marked the media sensitive.
    public let sensitive: Bool
    /// At most `maxAttachments`.
    public let mediaAttachments: [MediaAttachment]
    public let reblogsCount: Int
    public let favouritesCount: Int
    /// Added in Mastodon 4.5; nil means the instance doesn't report quotes.
    public let quotesCount: Int?
    public let account: Account

    static let maxAttachments = 4

    /// Mastodon's MediaAttachment entity, as the API sends it.
    struct APIAttachment: Decodable, Sendable {
        let type: String?
        let url: String?
        let previewUrl: String?
        let remoteUrl: String?
        let description: String?

        var attachment: MediaAttachment {
            MediaAttachment(
                kind: type.flatMap(MediaAttachment.Kind.init(rawValue:)) ?? .unknown,
                url: httpsURL(url) ?? httpsURL(remoteUrl),
                previewURL: httpsURL(previewUrl),
                description: Lookups.truncated(description ?? "", to: MediaAttachment.descriptionLimit)
            )
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, url, createdAt, content, spoilerText, sensitive, mediaAttachments, reblogsCount, favouritesCount, quotesCount, account
    }

    public init(
        id: String,
        url: String?,
        createdAt: String,
        content: String,
        spoilerText: String = "",
        sensitive: Bool = false,
        mediaAttachments: [MediaAttachment] = [],
        reblogsCount: Int = 0,
        favouritesCount: Int = 0,
        quotesCount: Int? = nil,
        account: Account
    ) {
        self.id = id
        self.url = url
        self.createdAt = createdAt
        self.content = content
        self.spoilerText = spoilerText
        self.sensitive = sensitive
        self.mediaAttachments = mediaAttachments
        self.reblogsCount = reblogsCount
        self.favouritesCount = favouritesCount
        self.quotesCount = quotesCount
        self.account = account
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        spoilerText = try container.decodeIfPresent(String.self, forKey: .spoilerText) ?? ""
        sensitive = try container.decodeIfPresent(Bool.self, forKey: .sensitive) ?? false
        let attachments = try container.decodeIfPresent([APIAttachment].self, forKey: .mediaAttachments) ?? []
        mediaAttachments = attachments.prefix(Self.maxAttachments).map(\.attachment)
        reblogsCount = try container.decodeIfPresent(Int.self, forKey: .reblogsCount) ?? 0
        favouritesCount = try container.decodeIfPresent(Int.self, forKey: .favouritesCount) ?? 0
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
