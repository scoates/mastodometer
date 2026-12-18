import Foundation
import Logging
import MastodometerCore

/// Long-term account, post and boost data, kept for features that aren't built
/// yet. Only accounts with no opt-out are written.
///
/// Items, all in the shared table:
/// - `ACCT#<handle>` / `PROFILE`: followersCount, lastSeen
/// - `ACCT#<handle>` / `AUTHORED#<host>#<id>`: a post by this account
/// - `ACCT#<booster>` / `BOOSTED#<author>#<host>#<id>`
/// - `ACCT#<author>` / `BOOSTEDBY#<booster>#<host>#<id>`
/// - `STATUS#<host>#<id>` / `META`: author, reblogsCount, favouritesCount,
///   quotesCount, createdAt
/// - `STATUS#<host>#<id>` / `BOOST#<booster>`
///
/// `<id>` is the post's Mastodon API ID, or its ActivityPub ID (a URL) for a
/// post from a server without that API. Counts a server doesn't report are
/// left out.
///
/// Each boost is written from both accounts' sides so either one can be purged
/// with a partition query. Every item carries `schema`, so a later version can
/// tell old items from new ones without rewriting the table.
struct Archive: Sendable {
    static let schemaVersion = 1

    let store: any Store
    let logger: Logger

    static func accountPK(_ handle: String) -> String {
        "ACCT#\(handle.lowercased())"
    }

    static func statusPK(host: String, id: String) -> String {
        "STATUS#\(host)#\(id)"
    }

    func record(_ snapshot: ReachSnapshot, now: Date) async {
        guard snapshot.authorAllowsStorage else {
            logger.debug("author opted out of storage; not archiving", metadata: ["handle": "\(snapshot.authorHandle)"])
            return
        }
        let seen = Int(now.timeIntervalSince1970)
        let author = snapshot.authorHandle.lowercased()
        let statusPK = Self.statusPK(host: snapshot.host, id: snapshot.statusID)
        let statusRef = "\(snapshot.host)#\(snapshot.statusID)"

        var items = [
            profile(handle: author, followers: snapshot.authorFollowers, seen: seen),
            statusMeta(
                pk: statusPK,
                author: author,
                reblogsCount: snapshot.reblogsCount,
                quotesCount: snapshot.quotesCount,
                createdAt: snapshot.statusCreatedAt,
                seen: seen
            ),
            authored(author: author, host: snapshot.host, id: snapshot.statusID),
        ]
        for booster in snapshot.boosters where booster.allowsStorage {
            let handle = booster.handle.lowercased()
            let edge: [String: StoreValue] = [
                "author": .string(author),
                "booster": .string(handle),
                "statusHost": .string(snapshot.host),
                "statusID": .string(snapshot.statusID),
                "seenAt": .number(seen),
            ]
            items.append(profile(handle: handle, followers: booster.followersCount, seen: seen))
            items.append(StoreItem(key: StoreKey(pk: statusPK, sk: "BOOST#\(handle)"), attributes: edge))
            items.append(StoreItem(key: StoreKey(pk: Self.accountPK(handle), sk: "BOOSTED#\(author)#\(statusRef)"), attributes: edge))
            items.append(StoreItem(key: StoreKey(pk: Self.accountPK(author), sk: "BOOSTEDBY#\(handle)#\(statusRef)"), attributes: edge))
        }
        await write(items)
    }

    func record(_ snapshot: PopularSnapshot, now: Date) async {
        guard snapshot.allowsStorage else {
            logger.debug("account opted out of storage; not archiving", metadata: ["handle": "\(snapshot.handle)"])
            return
        }
        let seen = Int(now.timeIntervalSince1970)
        let author = snapshot.handle.lowercased()
        var items = [profile(handle: author, followers: snapshot.followersCount, seen: seen)]
        for post in snapshot.posts {
            items.append(
                statusMeta(
                    pk: Self.statusPK(host: snapshot.host, id: post.id),
                    author: author,
                    reblogsCount: post.reblogsCount,
                    favouritesCount: post.favouritesCount,
                    quotesCount: nil,
                    createdAt: post.createdAt,
                    seen: seen
                )
            )
            items.append(authored(author: author, host: snapshot.host, id: post.id))
        }
        await write(items)
    }

    func record(_ snapshot: AccountSnapshot, now: Date) async {
        guard snapshot.allowsStorage else {
            logger.debug("account opted out of storage; not archiving", metadata: ["handle": "\(snapshot.handle)"])
            return
        }
        await write([profile(handle: snapshot.handle.lowercased(), followers: snapshot.followersCount, seen: Int(now.timeIntervalSince1970))])
    }

    /// Deletes everything stored about each handle, including the other side of
    /// its boost edges and the boosts of its posts.
    func purge(handles: [String]) async {
        for handle in Set(handles.map { $0.lowercased() }) {
            do {
                let keys = try await keysToPurge(handle: handle)
                guard !keys.isEmpty else {
                    continue
                }
                logger.info("purging opted-out account", metadata: ["items": "\(keys.count)"])
                try await store.delete(keys.sorted())
            } catch {
                logger.error("purge failed", metadata: ["error": "\(error)"])
            }
        }
    }

    func keysToPurge(handle: String) async throws -> Set<StoreKey> {
        let items = try await store.query(partition: Self.accountPK(handle))
        var keys = Set(items.map(\.key))
        for item in items {
            guard
                let host = item["statusHost"]?.string,
                let id = item["statusID"]?.string
            else {
                continue
            }
            let statusPK = Self.statusPK(host: host, id: id)
            let statusRef = "\(host)#\(id)"
            if item.key.sk.hasPrefix("BOOSTED#"), let author = item["author"]?.string {
                keys.insert(StoreKey(pk: statusPK, sk: "BOOST#\(handle)"))
                keys.insert(StoreKey(pk: Self.accountPK(author), sk: "BOOSTEDBY#\(handle)#\(statusRef)"))
            } else if item.key.sk.hasPrefix("AUTHORED#") {
                for statusItem in try await store.query(partition: statusPK) {
                    keys.insert(statusItem.key)
                    if let booster = statusItem["booster"]?.string {
                        keys.insert(StoreKey(pk: Self.accountPK(booster), sk: "BOOSTED#\(handle)#\(statusRef)"))
                    }
                }
            } else if item.key.sk.hasPrefix("BOOSTEDBY#"), let booster = item["booster"]?.string {
                keys.insert(StoreKey(pk: statusPK, sk: "BOOST#\(booster)"))
                keys.insert(StoreKey(pk: Self.accountPK(booster), sk: "BOOSTED#\(handle)#\(statusRef)"))
            }
        }
        return keys
    }

    /// `followers` is nil when the server hides the count; it's left out.
    func profile(handle: String, followers: Int?, seen: Int) -> StoreItem {
        var attributes: [String: StoreValue] = ["handle": .string(handle), "lastSeen": .number(seen)]
        if let followers {
            attributes["followersCount"] = .number(followers)
        }
        return StoreItem(key: StoreKey(pk: Self.accountPK(handle), sk: "PROFILE"), attributes: attributes)
    }

    func authored(author: String, host: String, id: String) -> StoreItem {
        StoreItem(
            key: StoreKey(pk: Self.accountPK(author), sk: "AUTHORED#\(host)#\(id)"),
            attributes: ["statusHost": .string(host), "statusID": .string(id)]
        )
    }

    func statusMeta(
        pk: String,
        author: String,
        reblogsCount: Int?,
        favouritesCount: Int? = nil,
        quotesCount: Int?,
        createdAt: String,
        seen: Int
    ) -> StoreItem {
        var attributes: [String: StoreValue] = [
            "author": .string(author),
            "createdAt": .string(createdAt),
            "fetchedAt": .number(seen),
        ]
        if let reblogsCount {
            attributes["reblogsCount"] = .number(reblogsCount)
        }
        if let favouritesCount {
            attributes["favouritesCount"] = .number(favouritesCount)
        }
        if let quotesCount {
            attributes["quotesCount"] = .number(quotesCount)
        }
        return StoreItem(key: StoreKey(pk: pk, sk: "META"), attributes: attributes)
    }

    /// Writes items, keeping the last of any with the same key; a DynamoDB batch
    /// rejects duplicate keys, which a self-boost would produce.
    func write(_ items: [StoreItem]) async {
        var unique: [StoreKey: StoreItem] = [:]
        for item in items {
            var attributes = item.attributes
            attributes["schema"] = .number(Self.schemaVersion)
            unique[item.key] = StoreItem(key: item.key, attributes: attributes)
        }
        do {
            try await store.put(unique.values.sorted { $0.key < $1.key })
            logger.debug("archived", metadata: ["items": "\(items.count)"])
        } catch {
            logger.error("archive write failed", metadata: ["error": "\(error)"])
        }
    }
}
