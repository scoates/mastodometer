import Foundation
import MastodometerCore

/// The app's ActivityPub actor. Servers that require signed fetches look up
/// its public key to verify requests, and their admins can see and block it.
public struct AppActor: Sendable {
    public static let username = "mastodometer"

    /// The public base URL, without a trailing slash.
    let base: String
    let publicKeyPEM: String

    public init(base: String, publicKeyPEM: String) {
        self.base = base
        self.publicKeyPEM = publicKeyPEM
    }

    public static func id(base: String) -> String {
        "\(base)/actor"
    }

    public static func keyID(base: String) -> String {
        "\(id(base: base))#main-key"
    }

    var id: String { Self.id(base: base) }

    var host: String {
        URLComponents(string: base)?.host ?? base
    }

    var document: JSONValue {
        .object([
            "@context": .array([.string("https://www.w3.org/ns/activitystreams"), .string("https://w3id.org/security/v1")]),
            "id": .string(id),
            "type": .string("Application"),
            "preferredUsername": .string(Self.username),
            "name": .string("Mastodometer"),
            "summary": .string("<p>Estimates the reach of Fediverse posts. It reads public posts and profiles, and never posts or follows.</p>"),
            "url": .string("\(base)/"),
            "inbox": .string("\(id)/inbox"),
            "outbox": .string("\(id)/outbox"),
            "manuallyApprovesFollowers": .bool(true),
            "discoverable": .bool(false),
            "indexable": .bool(false),
            "publicKey": .object([
                "id": .string(Self.keyID(base: base)),
                "owner": .string(id),
                "publicKeyPem": .string(publicKeyPEM),
            ]),
        ])
    }

    var outbox: JSONValue {
        .object([
            "@context": .string("https://www.w3.org/ns/activitystreams"),
            "id": .string("\(id)/outbox"),
            "type": .string("OrderedCollection"),
            "totalItems": .number(0),
            "orderedItems": .array([]),
        ])
    }

    /// The WebFinger answer for `acct:mastodometer@<host>` or the actor's ID;
    /// nil for any other resource.
    func webFinger(resource: String) -> JSONValue? {
        let subject = "acct:\(Self.username)@\(host)"
        guard resource.lowercased() == subject.lowercased() || resource == id else {
            return nil
        }
        return .object([
            "subject": .string(subject),
            "aliases": .array([.string(id)]),
            "links": .array([
                .object([
                    "rel": .string("self"),
                    "type": .string("application/activity+json"),
                    "href": .string(id),
                ]),
            ]),
        ])
    }

    static func encode(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
