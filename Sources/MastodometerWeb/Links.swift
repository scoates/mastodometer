import Foundation
import MastodometerCore

/// Builds result-page URLs. A post or profile URL goes in the path without its
/// `https://` when every character can appear in a path as-is; otherwise it goes
/// in `?url=`. Parameters equal to their defaults are left out.
enum Links {
    static let scheme = "https://"

    /// Characters a URL path can hold without escaping (RFC 3986 `pchar` and `/`),
    /// minus `%`, so a path never needs decoding to recover the URL.
    private static let pathCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/")

    /// The input trimmed, with `https://` added when it has no scheme.
    static func normalized(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("://") else {
            return trimmed
        }
        return scheme + trimmed
    }

    /// The URL without `https://`, or nil when it can't be a path as-is.
    static func pathForm(_ url: String) -> String? {
        guard url.hasPrefix(scheme) else {
            return nil
        }
        let rest = url.dropFirst(scheme.count)
        guard
            !rest.isEmpty,
            !rest.hasPrefix("/"),
            !rest.contains("//"),
            rest.allSatisfy(pathCharacters.contains)
        else {
            return nil
        }
        return String(rest)
    }

    /// The URL a path-form request names: `https://` plus the path after `base/`.
    static func url(fromPath path: String, base: String) -> String? {
        let prefix = base + "/"
        guard path.hasPrefix(prefix) else {
            return nil
        }
        let rest = path.dropFirst(prefix.count)
        return rest.isEmpty ? nil : scheme + rest
    }

    static func reach(_ base: String, url: String, parameters: ReachParameters = .default) -> String {
        var query: [(String, String)] = []
        if parameters.overlap != ReachParameters.default.overlap {
            query.append(("overlap", String(parameters.overlap)))
        }
        if parameters.decayRate != ReachParameters.default.decayRate {
            query.append(("decay", String(parameters.decayRate)))
        }
        return href(base, url: url, query: query)
    }

    /// `serverFetch` adds `fetch=server`, which keeps visitors without
    /// JavaScript on the page the server fetches.
    static func popular(_ base: String, url: String, options: PopularOptions, defaultLimit: Int, serverFetch: Bool = false) -> String {
        var query: [(String, String)] = []
        if serverFetch {
            query.append(("fetch", "server"))
        }
        if options.sort != .boosts {
            query.append(("sort", options.sort.rawValue))
        }
        if options.limit != defaultLimit {
            query.append(("limit", String(options.limit)))
        }
        if options.showAll {
            query.append(("all", "1"))
        }
        return href(base, url: url, query: query)
    }

    static func href(_ base: String, url: String, query: [(String, String)]) -> String {
        guard let path = pathForm(url) else {
            return base + "?" + Query.encode([("url", url)] + query)
        }
        return base + "/" + path + (query.isEmpty ? "" : "?" + Query.encode(query))
    }
}
