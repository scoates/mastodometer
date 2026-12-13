import Foundation
import Logging
import SotoDynamoDB

/// `Store` on one DynamoDB table with string keys `pk` and `sk`.
public struct DynamoStore: Store {
    static let batchSize = 25
    static let batchRetries = 3

    let dynamo: DynamoDB
    let tableName: String
    let logger: Logger

    public init(dynamo: DynamoDB, tableName: String, logger: Logger) {
        self.dynamo = dynamo
        self.tableName = tableName
        self.logger = logger
    }

    public func get(_ key: StoreKey) async throws -> StoreItem? {
        let output = try await dynamo.getItem(key: Self.keyAttributes(key), tableName: tableName)
        return output.item.flatMap(Self.storeItem)
    }

    public func put(_ items: [StoreItem]) async throws {
        let requests = items.map { DynamoDB.WriteRequest(putRequest: .init(item: Self.attributes(of: $0))) }
        try await batchWrite(requests)
    }

    public func delete(_ keys: [StoreKey]) async throws {
        let requests = keys.map { DynamoDB.WriteRequest(deleteRequest: .init(key: Self.keyAttributes($0))) }
        try await batchWrite(requests)
    }

    public func increment(_ key: StoreKey, expiresAt: Int) async throws -> Int {
        let output = try await dynamo.updateItem(
            expressionAttributeNames: ["#c": "count", "#e": expiresAtAttribute],
            expressionAttributeValues: [":one": .n("1"), ":exp": .n(String(expiresAt))],
            key: Self.keyAttributes(key),
            returnValues: .updatedNew,
            tableName: tableName,
            updateExpression: "ADD #c :one SET #e = :exp"
        )
        guard case .n(let count)? = output.attributes?["count"], let value = Int(count) else {
            return 1
        }
        return value
    }

    public func query(partition: String) async throws -> [StoreItem] {
        var results: [StoreItem] = []
        var startKey: [String: DynamoDB.AttributeValue]? = nil
        repeat {
            let output = try await dynamo.query(
                exclusiveStartKey: startKey,
                expressionAttributeValues: [":pk": .s(partition)],
                keyConditionExpression: "pk = :pk",
                tableName: tableName
            )
            results.append(contentsOf: (output.items ?? []).compactMap(Self.storeItem))
            startKey = output.lastEvaluatedKey
        } while startKey != nil
        return results
    }

    func batchWrite(_ requests: [DynamoDB.WriteRequest]) async throws {
        var start = 0
        while start < requests.count {
            let end = min(start + Self.batchSize, requests.count)
            var pending = Array(requests[start..<end])
            var attempt = 0
            while !pending.isEmpty {
                let output = try await dynamo.batchWriteItem(requestItems: [tableName: pending])
                pending = output.unprocessedItems?[tableName] ?? []
                attempt += 1
                if !pending.isEmpty {
                    guard attempt < Self.batchRetries else {
                        logger.warning("dropping unprocessed writes", metadata: ["count": "\(pending.count)"])
                        break
                    }
                    logger.debug("retrying unprocessed writes", metadata: ["count": "\(pending.count)", "attempt": "\(attempt)"])
                    try await Task.sleep(for: .milliseconds(50 * attempt))
                }
            }
            start = end
        }
    }

    static func keyAttributes(_ key: StoreKey) -> [String: DynamoDB.AttributeValue] {
        ["pk": .s(key.pk), "sk": .s(key.sk)]
    }

    static func attributes(of item: StoreItem) -> [String: DynamoDB.AttributeValue] {
        var result = keyAttributes(item.key)
        for (name, value) in item.attributes {
            switch value {
                case .string(let string):
                    result[name] = .s(string)
                case .number(let number):
                    result[name] = .n(String(number))
            }
        }
        return result
    }

    static func storeItem(_ attributes: [String: DynamoDB.AttributeValue]) -> StoreItem? {
        guard case .s(let pk)? = attributes["pk"], case .s(let sk)? = attributes["sk"] else {
            return nil
        }
        var values: [String: StoreValue] = [:]
        for (name, value) in attributes where name != "pk" && name != "sk" {
            switch value {
                case .s(let string):
                    values[name] = .string(string)
                case .n(let number):
                    if let int = Int(number) {
                        values[name] = .number(int)
                    }
                default:
                    break
            }
        }
        return StoreItem(key: StoreKey(pk: pk, sk: sk), attributes: values)
    }
}
