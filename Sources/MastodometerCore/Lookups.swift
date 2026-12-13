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
    public let quotesCount: Int?
    public let authorHandle: String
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

public struct QuotedStatus: Codable, Sendable, Equatable {
    public let id: String
    public let url: String?
    public let createdAt: String
    public let text: String
    public let reblogsCount: Int
    public let quotesCount: Int?
}

/// What the quotes page needs. This is the value that gets cached.
public struct QuotesSnapshot: Codable, Sendable, Equatable {
    public let host: String
    public let handle: String
    public let followersCount: Int
    public let allowsStorage: Bool
    /// The account's own recent posts, newest first, without boosts.
    public let statuses: [QuotedStatus]
    /// False when no status carried `quotes_count` (instance older than Mastodon 4.5).
    public let reportsQuotes: Bool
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
            statusURL: status.url,
            statusCreatedAt: status.createdAt,
            quotesCount: status.quotesCount,
            authorHandle: authorHandle,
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

    /// Fetches an account's recent posts (port of quotefinder.py's lookup and
    /// `fetch_statuses`). Throws `OptedOutError` if the account has a hard opt-out.
    public static func quotes(
        _ reference: AccountReference,
        api: some MastodonAPI,
        maxStatuses: Int,
        deadline: Deadline,
        logger: Logger
    ) async throws -> LookupResult<QuotesSnapshot> {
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
        let statuses = page.items.map { status in
            QuotedStatus(
                id: status.id,
                url: status.url,
                createdAt: status.createdAt,
                text: HTMLText.strip(status.content),
                reblogsCount: status.reblogsCount,
                quotesCount: status.quotesCount
            )
        }
        logger.debug("statuses", metadata: ["count": "\(statuses.count)", "completeness": "\(page.completeness)"])

        let snapshot = QuotesSnapshot(
            host: reference.host,
            handle: handle,
            followersCount: account.followersCount,
            allowsStorage: optOut.allowsStorage,
            statuses: statuses,
            reportsQuotes: page.items.contains { $0.quotesCount != nil },
            completeness: page.completeness,
            fetchedAt: Date()
        )
        return LookupResult(snapshot: snapshot, optedOutHandles: optOut == .none ? [] : [handle])
    }
}
