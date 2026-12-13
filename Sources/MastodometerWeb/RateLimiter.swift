import Crypto
import Foundation
import Logging

/// Fixed-window request counters per client, keyed by an HMAC of the client
/// address so raw IPs are never written to the table.
struct RateLimiter: Sendable {
    enum Bucket: String {
        /// Every lookup request.
        case total
        /// Lookups that missed the cache and went upstream.
        case fresh
    }

    let store: any Store
    /// Key bytes; swift-crypto's `SymmetricKey` isn't `Sendable` on Linux.
    let keyBytes: Data
    let windowSeconds: Int
    let limits: [Bucket: Int]
    let logger: Logger

    init(store: any Store, salt: String, windowSeconds: Int, freshLimit: Int, totalLimit: Int, logger: Logger) {
        self.store = store
        if salt.isEmpty {
            logger.warning("rate.salt is unset; using a random key for this process")
            self.keyBytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        } else {
            self.keyBytes = Data(salt.utf8)
        }
        self.windowSeconds = windowSeconds
        self.limits = [.fresh: freshLimit, .total: totalLimit]
        self.logger = logger
    }

    /// Counts this request and returns whether it is within the limit. Store
    /// errors allow the request; API Gateway throttling still caps the total.
    func allow(_ bucket: Bucket, client: String, now: Date) async -> Bool {
        let limit = limits[bucket] ?? 0
        let epoch = Int(now.timeIntervalSince1970)
        let window = epoch / windowSeconds
        let storeKey = StoreKey(pk: "RATE#\(clientID(client))#\(bucket.rawValue)#\(window)", sk: "COUNT")
        let expiresAt = (window + 1) * windowSeconds + 60
        do {
            let count = try await store.increment(storeKey, expiresAt: expiresAt)
            logger.debug("rate count", metadata: ["bucket": "\(bucket.rawValue)", "count": "\(count)", "limit": "\(limit)"])
            return count <= limit
        } catch {
            logger.error("rate limit check failed", metadata: ["error": "\(error)"])
            return true
        }
    }

    func clientID(_ client: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(client.utf8), using: SymmetricKey(data: keyBytes))
        return mac.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
