import Foundation

/// A post on a Mastodon instance, parsed from its public URL.
public struct StatusReference: Sendable, Hashable {
    public let host: String
    public let statusID: String

    public init(host: String, statusID: String) {
        self.host = host
        self.statusID = statusID
    }

    /// Parses `https://<host>/@<user>/<id>` or `https://<host>/users/<user>/statuses/<id>`.
    public init(url: String) throws(MastodonURLError) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = /^https:\/\/([^\/]+)\/(?:@[^\/]+|users\/[^\/]+)\/(?:statuses\/)?(\d+)\/?$/
        guard let match = trimmed.wholeMatch(of: pattern) else {
            throw .unparseable(trimmed)
        }
        self.host = try MastodonHost.validated(String(match.1))
        self.statusID = String(match.2)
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
