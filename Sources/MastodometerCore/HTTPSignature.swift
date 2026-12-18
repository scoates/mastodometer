import Crypto
import Foundation
import _CryptoExtras

/// Signs requests as the app's ActivityPub actor, with HTTP Signatures
/// (draft-cavage-http-signatures-12): rsa-sha256 over `(request-target)`,
/// `host` and `date`. Servers that require signed fetches verify it with the
/// public key in the actor document.
public struct HTTPSigner: Sendable {
    public static let signedHeaders = "(request-target) host date"

    /// The URL of the public key, `<actor>#main-key`.
    public let keyID: String
    let key: _RSA.Signing.PrivateKey

    public init(keyID: String, key: _RSA.Signing.PrivateKey) {
        self.keyID = keyID
        self.key = key
    }

    /// Reads a PEM private key (PKCS#1 or PKCS#8) of at least 2048 bits.
    public init(keyID: String, pem: String) throws {
        self.init(keyID: keyID, key: try _RSA.Signing.PrivateKey(pemRepresentation: pem))
    }

    /// The public key as an SPKI PEM, for the actor document.
    public var publicKeyPEM: String {
        key.publicKey.pemRepresentation
    }

    /// The `Date` and `Signature` header values for a request.
    public struct Headers: Sendable, Equatable {
        public let date: String
        public let signature: String
    }

    /// Signs a request. `target` is the path plus query, as sent.
    public func sign(method: String, target: String, host: String, date: Date) throws -> Headers {
        let httpDate = Self.httpDate(date)
        let text = Self.signingString(method: method, target: target, host: host, date: httpDate)
        let signature = try key.signature(for: SHA256.hash(data: Data(text.utf8)), padding: .insecurePKCS1v1_5)
        let encoded = signature.rawRepresentation.base64EncodedString()
        return Headers(
            date: httpDate,
            signature: #"keyId="\#(keyID)",algorithm="rsa-sha256",headers="\#(Self.signedHeaders)",signature="\#(encoded)""#
        )
    }

    static func signingString(method: String, target: String, host: String, date: String) -> String {
        "(request-target): \(method.lowercased()) \(target)\nhost: \(host)\ndate: \(date)"
    }

    /// An IMF-fixdate, such as `Sun, 05 Jan 2014 21:31:40 GMT`.
    static func httpDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }
}
