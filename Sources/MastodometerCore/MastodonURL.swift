import Foundation

/// A post URL on any server: https, on a public host. What it points at is
/// only known once it's fetched.
public struct PostURL: Sendable, Hashable {
    /// Longer URLs are refused; the URL is part of the cache key.
    static let maxLength = 1024

    public let url: String
    public let host: String

    public init(url: String) throws(MastodonURLError) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            trimmed.utf8.count <= Self.maxLength,
            let components = URLComponents(string: trimmed),
            components.scheme == "https",
            components.port == nil,
            components.user == nil,
            components.fragment == nil,
            let host = components.host,
            !host.isEmpty
        else {
            throw .unparseable(trimmed)
        }
        self.host = try MastodonHost.validated(host)
        self.url = trimmed
    }
}

/// A post as the Mastodon client API names it: a host and the post's API ID.
/// Mastodon, Akkoma and Pleroma serve that API.
public struct StatusReference: Sendable, Hashable {
    public let host: String
    public let statusID: String
    /// The username in the URL: `user`, or `user@domain` for a post the instance
    /// only knows remotely. Instances look posts up by ID alone, so this is the
    /// only way to notice a truncated or mistyped ID that names someone else's post.
    public let user: String?

    public init(host: String, statusID: String, user: String? = nil) {
        self.host = host
        self.statusID = statusID
        self.user = user
    }

    /// Parses `https://<host>/@<user>/<id>` or `https://<host>/users/<user>/statuses/<id>`
    /// (Mastodon, numeric IDs) and `https://<host>/notice/<id>` (Akkoma and Pleroma).
    public init(url: String) throws(MastodonURLError) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = /^https:\/\/([^\/]+)\/(?:(?:@([^\/]+)|users\/([^\/]+)\/statuses)\/(\d+)|notice\/([A-Za-z0-9]+))\/?$/
        guard let match = trimmed.wholeMatch(of: pattern), let id = match.4 ?? match.5 else {
            throw .unparseable(trimmed)
        }
        self.host = try MastodonHost.validated(String(match.1))
        self.statusID = String(id)
        self.user = (match.2 ?? match.3).map(String.init)
    }

    /// The `user@domain` handle the URL names, or nil if it names none.
    public var expectedHandle: String? {
        guard let user else {
            return nil
        }
        return (user.contains("@") ? user : "\(user)@\(host)").lowercased()
    }
}

/// A Mastodon account, parsed from its profile URL.
public struct AccountReference: Sendable, Hashable {
    public let host: String
    /// `user`, or `user@domain` for an account the instance only knows remotely,
    /// which is the form `/api/v1/accounts/lookup` expects.
    public let acct: String

    public init(host: String, acct: String) {
        self.host = host
        self.acct = acct
    }

    /// Parses `https://<host>/@<user>` or `https://<host>/users/<user>`.
    public init(url: String) throws(MastodonURLError) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = /^https:\/\/([^\/]+)\/(?:@|users\/)([^\/@]+(?:@[^\/]+)?)\/?$/
        guard let match = trimmed.wholeMatch(of: pattern) else {
            throw .unparseable(trimmed)
        }
        self.host = try MastodonHost.validated(String(match.1))
        self.acct = String(match.2)
    }
}

public enum MastodonURLError: Error, Equatable, Sendable {
    case unparseable(String)
    case disallowedHost(String)
}

/// Host checks applied before the app makes any request to a user-supplied instance.
enum MastodonHost {
    private static let blockedSuffixes = [".localhost", ".local", ".internal", ".lan", ".home.arpa"]

    /// Returns the lowercased host, or throws if it is not a plain public DNS name:
    /// no port, no IP literal, at least one dot, and no local-only suffix.
    static func validated(_ raw: String) throws(MastodonURLError) -> String {
        let host = raw.lowercased()
        let labelPattern = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard
            host.count <= 253,
            labels.count >= 2,
            labels.allSatisfy({ $0.wholeMatch(of: labelPattern) != nil }),
            let last = labels.last,
            last.contains(where: \.isLetter),
            host != "localhost",
            !blockedSuffixes.contains(where: { host.hasSuffix($0) })
        else {
            throw .disallowedHost(raw)
        }
        return host
    }
}
