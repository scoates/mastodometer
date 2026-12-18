import Foundation
import Logging

extension Account {
    /// `user@domain`. Local accounts' `acct` has no domain, so `host` is appended.
    public func handle(on host: String) -> String {
        acct.contains("@") ? acct : "\(acct)@\(host)"
    }
}

/// Raised when the account being looked up has a hard opt-out.
public struct OptedOutError: Error, Equatable, Sendable {
    public let handle: String
}

/// What the reach page needs, with hard-opted-out boosters already removed.
/// This is the value that gets cached.
public struct ReachSnapshot: Codable, Sendable, Equatable {
    public let host: String
    public let statusID: String
    public let statusURL: String?
    public let statusCreatedAt: String
    /// Post text and links. Cached with the snapshot, never archived.
    public let body: PostBody
    /// The content warning; empty when there is none.
    public let spoilerText: String
    public let sensitive: Bool
    public let media: [MediaAttachment]
    /// Nil when the instance doesn't report quotes (older than Mastodon 4.5).
    public let quotesCount: Int?
    public let authorHandle: String
    public let authorDisplayName: String
    public let authorFollowers: Int
    public let authorAllowsStorage: Bool
    public let reblogsCount: Int
    /// In the order the API returned them.
    public let boosters: [Booster]
    /// Boosters left out because of a hard opt-out.
    public let excludedBoosters: Int
    public let completeness: Completeness
    public let fetchedAt: Date

    public func estimate(_ parameters: ReachParameters) -> ReachEstimate {
        ReachEstimate(authorFollowers: authorFollowers, boosters: boosters, parameters: parameters)
    }
}

/// One of an account's posts, as listed on the popular-posts page.
public struct PopularPost: Codable, Sendable, Equatable {
    public let id: String
    public let url: String?
    public let createdAt: String
    /// Post text and links, cut to `Lookups.popularTextLimit` characters to keep
    /// the cached snapshot small.
    public let body: PostBody
    public let spoilerText: String
    public let sensitive: Bool
    public let media: [MediaAttachment]
    public let reblogsCount: Int
    public let favouritesCount: Int
}

/// What the popular-posts page needs. This is the value that gets cached.
public struct PopularSnapshot: Codable, Sendable, Equatable {
    public let host: String
    public let handle: String
    public let displayName: String
    public let followersCount: Int
    public let allowsStorage: Bool
    /// The account's own recent posts, newest first, without boosts.
    public let posts: [PopularPost]
    public let completeness: Completeness
    public let fetchedAt: Date
}

/// A fresh lookup's result plus the handles seen with any opt-out, whose
/// previously stored data should be removed. The handles are not cached.
public struct LookupResult<Snapshot: Sendable>: Sendable {
    public let snapshot: Snapshot
    public let optedOutHandles: [String]
}

public enum Lookups {
    public static let popularTextLimit = 280

    /// Fetches a post and its boosters. Throws `OptedOutError` if the author has a
    /// hard opt-out; boosters with one are counted in `excludedBoosters` and dropped.
    public static func reach(
        _ reference: StatusReference,
        api: some MastodonAPI,
        maxBoosterPages: Int,
        deadline: Deadline,
        logger: Logger
    ) async throws -> LookupResult<ReachSnapshot> {
        let status = try await api.status(host: reference.host, id: reference.statusID, deadline: deadline)
        let author = status.account
        let authorHandle = author.handle(on: reference.host)
        let authorOptOut = OptOut.classify(author)
        logger.debug("author", metadata: ["handle": "\(authorHandle)", "optOut": "\(authorOptOut)"])
        guard authorOptOut.allowsProcessing else {
            throw OptedOutError(handle: authorHandle)
        }
        var optedOut = authorOptOut == .none ? [] : [authorHandle]

        var boosterAccounts: [Account] = []
        var completeness = Completeness.complete
        if status.reblogsCount > 0 {
            let page = try await api.rebloggedBy(
                host: reference.host,
                statusID: reference.statusID,
                maxPages: maxBoosterPages,
                deadline: deadline
            )
            boosterAccounts = page.items
            completeness = page.completeness
        }

        var boosters: [Booster] = []
        var excluded = 0
        for account in boosterAccounts {
            let handle = account.handle(on: reference.host)
            let optOut = OptOut.classify(account)
            if optOut != .none {
                optedOut.append(handle)
            }
            guard optOut.allowsProcessing else {
                excluded += 1
                continue
            }
            boosters.append(
                Booster(handle: handle, followersCount: account.followersCount, allowsStorage: optOut.allowsStorage)
            )
        }
        logger.debug(
            "boosters",
            metadata: [
                "fetched": "\(boosterAccounts.count)",
                "excluded": "\(excluded)",
                "completeness": "\(completeness)",
            ]
        )

        let snapshot = ReachSnapshot(
            host: reference.host,
            statusID: reference.statusID,
            statusURL: httpsURL(status.url),
            statusCreatedAt: status.createdAt,
            body: PostBody.parse(status.content),
            spoilerText: status.spoilerText,
            sensitive: status.sensitive,
            media: status.mediaAttachments,
            quotesCount: status.quotesCount,
            authorHandle: authorHandle,
            authorDisplayName: author.displayName,
            authorFollowers: author.followersCount,
            authorAllowsStorage: authorOptOut.allowsStorage,
            reblogsCount: status.reblogsCount,
            boosters: boosters,
            excludedBoosters: excluded,
            completeness: completeness,
            fetchedAt: Date()
        )
        return LookupResult(snapshot: snapshot, optedOutHandles: optedOut)
    }

    /// Fetches an account's recent posts. Throws `OptedOutError` if the account
    /// has a hard opt-out.
    public static func popular(
        _ reference: AccountReference,
        api: some MastodonAPI,
        maxStatuses: Int,
        deadline: Deadline,
        logger: Logger
    ) async throws -> LookupResult<PopularSnapshot> {
        let account = try await api.lookupAccount(host: reference.host, acct: reference.acct, deadline: deadline)
        let handle = account.handle(on: reference.host)
        let optOut = OptOut.classify(account)
        logger.debug("account", metadata: ["handle": "\(handle)", "optOut": "\(optOut)"])
        guard optOut.allowsProcessing else {
            throw OptedOutError(handle: handle)
        }

        let page = try await api.accountStatuses(
            host: reference.host,
            accountID: account.id,
            limit: maxStatuses,
            deadline: deadline
        )
        let posts = page.items.map { status in
            PopularPost(
                id: status.id,
                url: httpsURL(status.url),
                createdAt: status.createdAt,
                body: PostBody.parse(status.content).truncated(to: popularTextLimit),
                spoilerText: status.spoilerText,
                sensitive: status.sensitive,
                media: status.mediaAttachments,
                reblogsCount: status.reblogsCount,
                favouritesCount: status.favouritesCount
            )
        }
        logger.debug("statuses", metadata: ["count": "\(posts.count)", "completeness": "\(page.completeness)"])

        let snapshot = PopularSnapshot(
            host: reference.host,
            handle: handle,
            displayName: account.displayName,
            followersCount: account.followersCount,
            allowsStorage: optOut.allowsStorage,
            posts: posts,
            completeness: page.completeness,
            fetchedAt: Date()
        )
        return LookupResult(snapshot: snapshot, optedOutHandles: optOut == .none ? [] : [handle])
    }

    /// `text` cut to `limit` characters, without trailing whitespace, plus an ellipsis.
    static func truncated(_ text: String, to limit: Int) -> String {
        guard text.count > limit else {
            return text
        }
        let prefix = text.prefix(limit)
        return String(prefix.reversed().drop(while: \.isWhitespace).reversed()) + "…"
    }
}
