import Foundation
import Logging
import MastodometerCore

/// A failure shown to the visitor as an error page.
public enum AppError: Error, Equatable, Sendable {
    case badInput(String)
    case optedOut(handle: String, reason: OptOut.Reason)
    case rateLimited
    case notFound
    /// The post with that ID isn't by the account named in the URL.
    case authorMismatch(user: String, host: String, statusID: String)
    case timedOut
    case upstream(String)

    var status: Int {
        switch self {
            case .badInput:
                400
            case .optedOut:
                403
            case .notFound, .authorMismatch:
                404
            case .rateLimited:
                429
            case .upstream:
                502
            case .timedOut:
                504
        }
    }
}

/// A lookup result and whether it came from the cache.
public struct Served<Snapshot: Sendable>: Sendable {
    public let snapshot: Snapshot
    public let cached: Bool
}

/// The app's services and the lookup flow: rate limit, cache, fetch with a
/// deadline, purge opted-out accounts, archive, cache.
public struct Mastodometer: Sendable {
    public let api: any MastodonAPI
    public let activityPub: any ActivityPubAPI
    /// Nil when there's no actor key; `/actor` is then a 404.
    public let actor: AppActor?
    public let config: AppConfig
    public let logger: Logger
    let cache: ResultCache
    let limiter: RateLimiter
    let archive: Archive

    public init(
        api: any MastodonAPI,
        activityPub: any ActivityPubAPI,
        actor: AppActor?,
        store: any Store,
        config: AppConfig,
        logger: Logger
    ) {
        self.api = api
        self.activityPub = activityPub
        self.actor = actor
        self.config = config
        self.logger = logger
        self.cache = ResultCache(store: store, logger: logger)
        self.limiter = RateLimiter(
            store: store,
            salt: config.rateSalt,
            windowSeconds: config.rateWindowSeconds,
            freshLimit: config.freshPerWindow,
            totalLimit: config.totalPerWindow,
            logger: logger
        )
        self.archive = Archive(store: store, logger: logger)
    }

    public func reach(_ post: PostURL, client: String) async throws(AppError) -> Served<ReachSnapshot> {
        let served = try await serve(
            key: ResultCache.reachKey(post),
            ttl: config.reachCacheTTL,
            client: client,
            fetch: { deadline in
                try await Lookups.reach(
                    post,
                    activityPub: activityPub,
                    api: api,
                    maxBoosterPages: config.boosterPages,
                    deadline: deadline,
                    logger: logger
                )
            },
            completeness: \.completeness,
            record: { snapshot, now in await archive.record(snapshot, now: now) }
        )
        // A Mastodon URL names the author, so a cut-off ID that names someone
        // else's post can be caught. Checked after the cache too.
        if
            let reference = try? StatusReference(url: post.url),
            let expected = reference.expectedHandle,
            served.snapshot.authorHandle.lowercased() != expected
        {
            logger.debug("author mismatch", metadata: ["expected": "\(expected)", "id": "\(reference.statusID)"])
            throw .authorMismatch(user: reference.user ?? expected, host: reference.host, statusID: reference.statusID)
        }
        return served
    }

    public func popular(_ reference: AccountReference, client: String) async throws(AppError) -> Served<PopularSnapshot> {
        try await serve(
            key: ResultCache.popularKey(reference),
            ttl: config.popularCacheTTL,
            client: client,
            fetch: { deadline in
                try await Lookups.popular(
                    reference,
                    api: api,
                    maxStatuses: config.popularMax,
                    deadline: deadline,
                    logger: logger
                )
            },
            completeness: \.completeness,
            record: { snapshot, now in await archive.record(snapshot, now: now) }
        )
    }

    /// The account for a popular-posts page whose posts the visitor's browser
    /// fetches. Only the profile is archived.
    public func account(_ reference: AccountReference, client: String) async throws(AppError) -> Served<AccountSnapshot> {
        try await serve(
            key: ResultCache.accountKey(reference),
            ttl: config.popularCacheTTL,
            client: client,
            fetch: { deadline in
                try await Lookups.account(reference, api: api, deadline: deadline, logger: logger)
            },
            completeness: \.completeness,
            record: { snapshot, now in await archive.record(snapshot, now: now) }
        )
    }

    /// Whether a client may have posts laid out; counts against the same limit
    /// as all lookups.
    public func allowRender(client: String) async -> Bool {
        await limiter.allow(.total, client: client, now: Date())
    }

    func serve<Snapshot: Codable & Sendable>(
        key: StoreKey,
        ttl: Int,
        client: String,
        fetch: (Deadline) async throws -> LookupResult<Snapshot>,
        completeness: KeyPath<Snapshot, Completeness>,
        record: (Snapshot, Date) async -> Void
    ) async throws(AppError) -> Served<Snapshot> {
        let now = Date()
        guard await limiter.allow(.total, client: client, now: now) else {
            throw .rateLimited
        }
        if let cached = await cache.get(Snapshot.self, key: key, now: now) {
            return Served(snapshot: cached, cached: true)
        }
        guard await limiter.allow(.fresh, client: client, now: now) else {
            throw .rateLimited
        }

        let deadline = Deadline(after: .seconds(config.deadlineSeconds))
        let result: LookupResult<Snapshot>
        do {
            result = try await fetch(deadline)
        } catch let error as OptedOutError {
            await archive.purge(handles: [error.handle])
            throw .optedOut(handle: error.handle, reason: error.reason)
        } catch let error as MastodonError {
            throw Self.appError(error)
        } catch let error as ResolveError {
            throw Self.appError(error)
        } catch {
            logger.error("lookup failed", metadata: ["error": "\(error)"])
            throw .upstream(String(describing: error))
        }

        await archive.purge(handles: result.optedOutHandles)
        await record(result.snapshot, now)
        if result.snapshot[keyPath: completeness] != .partial {
            await cache.put(result.snapshot, key: key, ttl: ttl, now: now)
        }
        return Served(snapshot: result.snapshot, cached: false)
    }

    static func appError(_ error: MastodonError) -> AppError {
        switch error {
            case .notFound:
                .notFound
            case .timedOut:
                .timedOut
            case .httpStatus(let code):
                .upstream("The server answered with HTTP \(code).")
            case .unreachable:
                .upstream("The server couldn't be reached.")
            case .invalidResponse:
                .upstream("The server's response wasn't what was expected.")
            case .disallowedHost(let host):
                .badInput("\(host) isn't a public server address.")
        }
    }

    static func appError(_ error: ResolveError) -> AppError {
        switch error {
            case .profile:
                .badInput("That's a profile, not a post. Use the popular-posts form for an account.")
            case .notAPost(let type):
                .badInput("That URL is \(type.isEmpty ? "something other than a post" : "a \(type), not a post").")
            case .noActivityPub(let host):
                .badInput("\(host) didn't return a Fediverse post for that URL.")
        }
    }
}
