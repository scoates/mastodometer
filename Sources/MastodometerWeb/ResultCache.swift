import Foundation
import Logging
import MastodometerCore

/// Lookup snapshots stored as JSON with a TTL. Store errors are logged and
/// treated as a miss, so a table outage only costs extra upstream requests.
struct ResultCache: Sendable {
    let store: any Store
    let logger: Logger

    static func reachKey(_ post: PostURL) -> StoreKey {
        StoreKey(pk: "CACHE#reach#\(post.url)", sk: "RESULT")
    }

    static func popularKey(_ reference: AccountReference) -> StoreKey {
        StoreKey(pk: "CACHE#popular#\(reference.host)#\(reference.acct.lowercased())", sk: "RESULT")
    }

    static func accountKey(_ reference: AccountReference) -> StoreKey {
        StoreKey(pk: "CACHE#account#\(reference.host)#\(reference.acct.lowercased())", sk: "RESULT")
    }

    func get<Value: Decodable>(_ type: Value.Type, key: StoreKey, now: Date) async -> Value? {
        do {
            guard let item = try await store.get(key) else {
                logger.debug("cache miss", metadata: ["key": "\(key.pk)"])
                return nil
            }
            // DynamoDB removes expired items lazily, so check the expiry here too.
            guard
                let expiresAt = item[expiresAtAttribute]?.number,
                expiresAt > Int(now.timeIntervalSince1970),
                let payload = item["payload"]?.string
            else {
                logger.debug("cache expired", metadata: ["key": "\(key.pk)"])
                return nil
            }
            let value = try JSONDecoder().decode(Value.self, from: Data(payload.utf8))
            logger.debug("cache hit", metadata: ["key": "\(key.pk)"])
            return value
        } catch {
            logger.error("cache read failed", metadata: ["key": "\(key.pk)", "error": "\(error)"])
            return nil
        }
    }

    func put(_ value: some Encodable, key: StoreKey, ttl: Int, now: Date) async {
        do {
            let data = try JSONEncoder().encode(value)
            let payload = String(decoding: data, as: UTF8.self)
            let expiresAt = Int(now.timeIntervalSince1970) + ttl
            let item = StoreItem(key: key, attributes: ["payload": .string(payload), expiresAtAttribute: .number(expiresAt)])
            try await store.put([item])
            logger.debug("cache write", metadata: ["key": "\(key.pk)", "bytes": "\(data.count)", "ttl": "\(ttl)"])
        } catch {
            logger.error("cache write failed", metadata: ["key": "\(key.pk)", "error": "\(error)"])
        }
    }
}
