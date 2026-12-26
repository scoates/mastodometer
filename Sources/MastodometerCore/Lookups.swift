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
    public let reason: OptOut.Reason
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
    /// Nil when the author's server hides it.
    public let authorFollowers: Int?
    public let authorAllowsStorage: Bool
    /// Nil when the server doesn't report boosts.
    public let reblogsCount: Int?
    /// In the order the API returned them.
    public let boosters: [Booster]
    /// Boosters left out because of a hard opt-out.
    public let excludedBoosters: Int
    public let completeness: Completeness
    public let fetchedAt: Date
    /// False when the server doesn't say who boosted. Nil in snapshots cached
    /// before this was added, which all came from the Mastodon API.
    public var boostersListed: Bool? = nil
    /// Why the author isn't stored; empty when they are. Nil in snapshots
    /// cached before this was added.
    public var authorStorageReasons: [OptOut.StorageReason]? = nil

    public var listsBoosters: Bool {
        boostersListed ?? true
    }

    public func estimate(_ parameters: ReachParameters) -> ReachEstimate {
        ReachEstimate(authorFollowers: authorFollowers ?? 0, boosters: boosters, parameters: parameters)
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
    /// Why the account isn't stored; empty when it is. Nil in snapshots
    /// cached before this was added.
    public var storageReasons: [OptOut.StorageReason]? = nil
}

/// An account, for the popular-posts page whose posts the visitor's browser
/// fetches. This is the value that gets cached.
public struct AccountSnapshot: Codable, Sendable, Equatable {
    public let host: String
    /// The account's ID in the server's Mastodon API.
    public let accountID: String
    public let handle: String
    public let displayName: String
    public let followersCount: Int
    /// Nil when the server leaves it out.
    public let statusesCount: Int?
    public let allowsStorage: Bool
    public let storageReasons: [OptOut.StorageReason]
    public let fetchedAt: Date

    /// A single request, so never partial.
    public var completeness: Completeness { .complete }
}

/// A post as the visitor's browser sends it back to be rendered: the
/// Mastodon API's status, without its account. Never stored; checked and
/// cleaned the same way as a post fetched here.
public struct BrowserPost: Decodable, Sendable {
    let id: String
    let url: String?
    let createdAt: String
    let content: String?
    let spoilerText: String?
    let sensitive: Bool?
    let mediaAttachments: [Status.APIAttachment]?
    let reblogsCount: Int?
    let favouritesCount: Int?

    public var popularPost: PopularPost {
        PopularPost(
            id: id,
            url: httpsURL(url),
            createdAt: createdAt,
            body: PostBody.parse(content ?? "").truncated(to: Lookups.popularTextLimit),
            spoilerText: Lookups.truncated(spoilerText ?? "", to: Lookups.popularTextLimit),
            sensitive: sensitive ?? false,
            media: (mediaAttachments ?? []).prefix(Status.maxAttachments).map(\.attachment),
            reblogsCount: max(reblogsCount ?? 0, 0),
            favouritesCount: max(favouritesCount ?? 0, 0)
        )
    }
}

/// A fresh lookup's result plus the handles seen with any opt-out, whose
/// previously stored data should be removed. The handles are not cached.
public struct LookupResult<Snapshot: Sendable>: Sendable {
    public let snapshot: Snapshot
    public let optedOutHandles: [String]
}

public enum Lookups {
    public static let popularTextLimit = 1000

    /// Fetches a post and its boosters. The post is read over ActivityPub,
    /// from the server it was posted on. Boosters come from that server's
    /// Mastodon API when it has one; otherwise only the author's followers and
    /// the boost count are known. When the post can't be read over ActivityPub,
    /// a Mastodon-style URL is looked up through the API of the server it names.
    ///
    /// Throws `OptedOutError` if the author has a hard opt-out; boosters with
    /// one are counted in `excludedBoosters` and dropped.
    public static func reach(
        _ post: PostURL,
        activityPub: some ActivityPubAPI,
        api: some MastodonAPI,
        maxBoosterPages: Int,
        deadline: Deadline,
        logger: Logger
    ) async throws -> LookupResult<ReachSnapshot> {
        let apPost: APPost?
        let apFailure: any Error
        do {
            apPost = try await Resolver.post(post.url, api: activityPub, deadline: deadline, logger: logger)
            apFailure = ResolveError.noActivityPub(host: post.host)
            logger.debug("ActivityPub post", metadata: ["id": "\(apPost?.id ?? "")"])
        } catch let error as ResolveError {
            guard case .noActivityPub = error else {
                throw error
            }
            logger.debug("no ActivityPub post", metadata: ["url": "\(post.url)", "error": "\(error)"])
            apPost = nil
            apFailure = error
        } catch {
            // Servers that require signed fetches refuse unsigned ones, but
            // their Mastodon API may still answer.
            logger.debug("no ActivityPub post", metadata: ["url": "\(post.url)", "error": "\(error)"])
            apPost = nil
            apFailure = error
        }

        let reference: StatusReference?
        if let apPost {
            reference = [apPost.id, apPost.url ?? ""].lazy.compactMap { try? StatusReference(url: $0) }.first
        } else {
            reference = try? StatusReference(url: post.url)
        }
        logger.debug("Mastodon API reference", metadata: ["host": "\(reference?.host ?? "none")", "id": "\(reference?.statusID ?? "none")"])

        guard let apPost else {
            guard let reference else {
                throw apFailure
            }
            return try await reachFromAPI(reference, api: api, maxBoosterPages: maxBoosterPages, deadline: deadline, logger: logger)
        }
        if let reference {
            do {
                return try await reachFromAPI(reference, api: api, maxBoosterPages: maxBoosterPages, deadline: deadline, logger: logger)
            } catch let error as MastodonError where error != .timedOut {
                logger.debug("Mastodon API unavailable; using ActivityPub only", metadata: ["error": "\(error)"])
            }
        }
        return try await reachFromActivityPub(apPost, activityPub: activityPub, deadline: deadline, logger: logger)
    }

    /// A post whose server doesn't list boosters: the author comes from their
    /// actor document and the boost count from the post's `shares`.
    static func reachFromActivityPub(
        _ post: APPost,
        activityPub: some ActivityPubAPI,
        deadline: Deadline,
        logger: Logger
    ) async throws -> LookupResult<ReachSnapshot> {
        let author = try await Resolver.actor(post.attributedTo, api: activityPub, deadline: deadline)
        let authorOptOut = OptOut.classify(author)
        logger.debug("author", metadata: ["handle": "\(author.handle)", "optOut": "\(authorOptOut)"])
        if let reason = authorOptOut.reason {
            throw OptedOutError(handle: author.handle, reason: reason)
        }
        let followers = await Resolver.count(author.followers, owner: author.id, api: activityPub, deadline: deadline, logger: logger)
        let shares = await Resolver.count(post.shares, owner: post.id, api: activityPub, deadline: deadline, logger: logger)
        logger.debug("counts", metadata: ["followers": "\(followers.map(String.init) ?? "hidden")", "shares": "\(shares.map(String.init) ?? "none")"])

        let snapshot = ReachSnapshot(
            host: ActivityPub.host(of: post.id) ?? "",
            statusID: post.id,
            statusURL: post.url ?? post.id,
            statusCreatedAt: post.published,
            body: PostBody.parse(post.content),
            spoilerText: post.summary,
            sensitive: post.sensitive,
            media: post.media,
            quotesCount: nil,
            authorHandle: author.handle,
            authorDisplayName: author.name,
            authorFollowers: followers,
            authorAllowsStorage: authorOptOut.allowsStorage,
            reblogsCount: shares,
            boosters: [],
            excludedBoosters: 0,
            completeness: .complete,
            fetchedAt: Date(),
            boostersListed: false,
            authorStorageReasons: authorOptOut.storageReasons
        )
        return LookupResult(snapshot: snapshot, optedOutHandles: authorOptOut == .none ? [] : [author.handle])
    }

    /// A post read through the Mastodon API, with its boosters.
    static func reachFromAPI(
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
        if let reason = authorOptOut.reason {
            throw OptedOutError(handle: authorHandle, reason: reason)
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
            fetchedAt: Date(),
            boostersListed: true,
            authorStorageReasons: authorOptOut.storageReasons
        )
        return LookupResult(snapshot: snapshot, optedOutHandles: optedOut)
    }

    /// Looks up an account for a page whose posts the visitor's browser
    /// fetches. Throws `OptedOutError` if the account has a hard opt-out.
    public static func account(
        _ reference: AccountReference,
        api: some MastodonAPI,
        deadline: Deadline,
        logger: Logger
    ) async throws -> LookupResult<AccountSnapshot> {
        let account = try await api.lookupAccount(host: reference.host, acct: reference.acct, deadline: deadline)
        let handle = account.handle(on: reference.host)
        let optOut = OptOut.classify(account)
        logger.debug("account", metadata: ["handle": "\(handle)", "optOut": "\(optOut)", "statuses": "\(account.statusesCount.map(String.init) ?? "unknown")"])
        if let reason = optOut.reason {
            throw OptedOutError(handle: handle, reason: reason)
        }
        let snapshot = AccountSnapshot(
            host: reference.host,
            accountID: account.id,
            handle: handle,
            displayName: account.displayName,
            followersCount: account.followersCount,
            statusesCount: account.statusesCount,
            allowsStorage: optOut.allowsStorage,
            storageReasons: optOut.storageReasons,
            fetchedAt: Date()
        )
        return LookupResult(snapshot: snapshot, optedOutHandles: optOut == .none ? [] : [handle])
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
        if let reason = optOut.reason {
            throw OptedOutError(handle: handle, reason: reason)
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
            fetchedAt: Date(),
            storageReasons: optOut.storageReasons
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
