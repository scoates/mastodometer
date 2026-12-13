import Foundation

public enum StoreValue: Sendable, Equatable {
    case string(String)
    case number(Int)

    var string: String? {
        if case .string(let value) = self {
            return value
        }
        return nil
    }

    var number: Int? {
        if case .number(let value) = self {
            return value
        }
        return nil
    }
}

/// Partition and sort key of one item in the single-table layout.
public struct StoreKey: Sendable, Hashable, Comparable {
    public let pk: String
    public let sk: String

    public init(pk: String, sk: String) {
        self.pk = pk
        self.sk = sk
    }

    public static func < (lhs: StoreKey, rhs: StoreKey) -> Bool {
        (lhs.pk, lhs.sk) < (rhs.pk, rhs.sk)
    }
}

public struct StoreItem: Sendable, Equatable {
    public let key: StoreKey
    public let attributes: [String: StoreValue]

    public init(key: StoreKey, attributes: [String: StoreValue]) {
        self.key = key
        self.attributes = attributes
    }

    public subscript(_ name: String) -> StoreValue? {
        attributes[name]
    }
}

/// Attribute that DynamoDB's TTL reads, in epoch seconds.
let expiresAtAttribute = "expiresAt"

/// The table operations the app needs. `DynamoStore` backs it in production and
/// `MemoryStore` locally and in tests.
public protocol Store: Sendable {
    func get(_ key: StoreKey) async throws -> StoreItem?
    /// Writes items, replacing any with the same key.
    func put(_ items: [StoreItem]) async throws
    func delete(_ keys: [StoreKey]) async throws
    /// Atomically adds one to the item's `count` and sets its `expiresAt`;
    /// returns the new count.
    func increment(_ key: StoreKey, expiresAt: Int) async throws -> Int
    /// Every item in a partition, in sort-key order.
    func query(partition: String) async throws -> [StoreItem]
}

public actor MemoryStore: Store {
    private var items: [StoreKey: StoreItem] = [:]

    public init() {}

    public func get(_ key: StoreKey) -> StoreItem? {
        items[key]
    }

    public func put(_ newItems: [StoreItem]) {
        for item in newItems {
            items[item.key] = item
        }
    }

    public func delete(_ keys: [StoreKey]) {
        for key in keys {
            items[key] = nil
        }
    }

    public func increment(_ key: StoreKey, expiresAt: Int) -> Int {
        let count = (items[key]?["count"]?.number ?? 0) + 1
        items[key] = StoreItem(key: key, attributes: ["count": .number(count), expiresAtAttribute: .number(expiresAt)])
        return count
    }

    public func query(partition: String) -> [StoreItem] {
        items.values.filter { $0.key.pk == partition }.sorted { $0.key < $1.key }
    }

    /// Every stored key, for tests.
    public func allKeys() -> [StoreKey] {
        items.keys.sorted()
    }
}
