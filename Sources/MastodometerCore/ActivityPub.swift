import Foundation

public enum ActivityPub {
    /// The media type requested from servers.
    public static let accept = #"application/activity+json, application/ld+json; profile="https://www.w3.org/ns/activitystreams""#

    static let actorTypes: Set = ["Person", "Service", "Application", "Group", "Organization"]

    /// Whether a response's content type is an ActivityStreams document.
    static func isActivityStreams(contentType: String) -> Bool {
        let type = contentType.lowercased()
        return type.contains("application/activity+json") || type.contains("application/ld+json")
    }

    /// The `href` of the first `<link rel="alternate" type="application/activity+json">`
    /// in an HTML page, with entities decoded. Attribute order and quoting vary.
    static func alternateLink(inHTML html: String) -> String? {
        for match in html.matches(of: /<link\b[^>]*>/.ignoresCase()) {
            let tag = String(match.output)
            guard
                attribute("rel", in: tag)?.lowercased().split(separator: " ").contains("alternate") == true,
                let type = attribute("type", in: tag),
                isActivityStreams(contentType: type),
                let href = attribute("href", in: tag)
            else {
                continue
            }
            return HTMLText.decodeEntities(href)
        }
        return nil
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = /\s([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/
        for match in tag.matches(of: pattern) where match.1.lowercased() == name {
            return String(match.2 ?? match.3 ?? match.4 ?? "")
        }
        return nil
    }

    /// The lowercased host of an https URL, or nil.
    public static func host(of url: String) -> String? {
        guard
            let components = URLComponents(string: url),
            components.scheme?.lowercased() == "https",
            let host = components.host, !host.isEmpty
        else {
            return nil
        }
        return host.lowercased()
    }
}

/// A collection's size: embedded as `totalItems`, or a link to the collection,
/// which has to be fetched to read it.
public enum CollectionCount: Sendable, Equatable {
    case known(Int)
    case link(String)

    init?(_ value: JSONValue?) {
        guard let value else {
            return nil
        }
        if let total = value["totalItems"]?.count {
            self = .known(total)
        } else if let link = value.link {
            self = .link(link)
        } else {
            return nil
        }
    }
}

/// A post read from an ActivityStreams object: a Note, Article, Page,
/// Question or anything else with an author.
public struct APPost: Sendable, Equatable {
    public let id: String
    /// The post's web page, https only.
    public let url: String?
    public let published: String
    public let content: String
    /// The content warning; empty when there is none.
    public let summary: String
    public let sensitive: Bool
    public let media: [MediaAttachment]
    public let attributedTo: String
    public let likes: CollectionCount?
    public let shares: CollectionCount?

    /// Reads a post, unwrapping a `Create` activity. Throws `.profile` for an
    /// actor and `.notAPost` for anything else without an author.
    public init(_ json: JSONValue) throws(ResolveError) {
        var object = json
        if object["type"]?.string == "Create", let inner = object["object"], inner["type"] != nil {
            object = inner
        }
        let type = object["type"]?.list.first?.string ?? ""
        if ActivityPub.actorTypes.contains(type) {
            throw .profile
        }
        guard
            let id = object["id"]?.string,
            ActivityPub.host(of: id) != nil,
            let author = Self.author(object["attributedTo"])
        else {
            throw .notAPost(type)
        }
        self.id = id
        self.url = Self.webURL(object["url"])
        self.published = object["published"]?.string ?? ""
        self.content = object["content"]?.string ?? Self.firstValue(object["contentMap"]) ?? ""
        self.summary = object["summary"]?.string ?? ""
        self.sensitive = object["sensitive"]?.bool ?? false
        self.media = Array((object["attachment"]?.list ?? []).compactMap(Self.attachment).prefix(Status.maxAttachments))
        self.attributedTo = author
        self.likes = CollectionCount(object["likes"])
        self.shares = CollectionCount(object["shares"])
    }

    /// The first actor among `attributedTo`'s values. Some servers list a
    /// Person and a Group; the Person comes first or is the only actor typed.
    static func author(_ value: JSONValue?) -> String? {
        let values = value?.list ?? []
        let typed = values.first { item in
            item["type"]?.string.map { $0 == "Person" } ?? false
        }
        return (typed ?? values.first)?.link
    }

    /// The first https web address in `url`, which may be a string, a Link,
    /// or a list of either.
    static func webURL(_ value: JSONValue?) -> String? {
        for item in value?.list ?? [] {
            if let mediaType = item["mediaType"]?.string, !mediaType.hasPrefix("text/html") {
                continue
            }
            if let url = httpsURL(item.link) {
                return url
            }
        }
        return nil
    }

    static func firstValue(_ map: JSONValue?) -> String? {
        guard case .object(let values) = map else {
            return nil
        }
        return values.keys.sorted().lazy.compactMap { values[$0]?.string }.first
    }

    static func attachment(_ value: JSONValue) -> MediaAttachment? {
        let type = value["type"]?.string ?? ""
        guard ["Document", "Image", "Video", "Audio"].contains(type) else {
            return nil
        }
        let mediaType = value["mediaType"]?.string ?? ""
        let url = value["url"]?.list.lazy.compactMap { httpsURL($0.link) }.first
        let kind: MediaAttachment.Kind =
            switch true {
                case mediaType.hasPrefix("image/") || type == "Image":
                    .image
                case mediaType.hasPrefix("video/") || type == "Video":
                    .video
                case mediaType.hasPrefix("audio/") || type == "Audio":
                    .audio
                default:
                    .unknown
            }
        return MediaAttachment(
            kind: kind,
            url: url,
            previewURL: kind == .image ? url : nil,
            description: Lookups.truncated(value["name"]?.string ?? "", to: MediaAttachment.descriptionLimit)
        )
    }
}

/// An account read from an ActivityStreams actor.
public struct APActor: Sendable, Equatable {
    public let id: String
    public let preferredUsername: String
    public let name: String
    public let summary: String
    /// Profile fields (`PropertyValue` attachments).
    public let fields: [Account.Field]
    public let discoverable: Bool?
    public let indexable: Bool?
    public let followers: CollectionCount?

    public init(_ json: JSONValue) throws(ResolveError) {
        let type = json["type"]?.list.first?.string ?? ""
        guard
            ActivityPub.actorTypes.contains(type),
            let id = json["id"]?.string,
            ActivityPub.host(of: id) != nil,
            let username = json["preferredUsername"]?.string,
            !username.isEmpty
        else {
            throw .notAPost(type)
        }
        self.id = id
        self.preferredUsername = username
        self.name = json["name"]?.string ?? ""
        self.summary = json["summary"]?.string ?? ""
        self.fields = (json["attachment"]?.list ?? []).compactMap { item in
            guard
                item["type"]?.string == "PropertyValue",
                let name = item["name"]?.string,
                let value = item["value"]?.string
            else {
                return nil
            }
            return Account.Field(name: name, value: value)
        }
        self.discoverable = json["discoverable"]?.bool
        self.indexable = json["indexable"]?.bool
        self.followers = CollectionCount(json["followers"])
    }

    /// `preferredUsername@host`, with the host the actor is served from.
    public var handle: String {
        "\(preferredUsername)@\(ActivityPub.host(of: id) ?? "")"
    }
}
