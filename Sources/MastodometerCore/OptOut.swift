import Foundation

/// How far an account has opted out of tools like this one. Pages show the
/// reasons, since most of these signals aren't visible on a profile.
public enum OptOut: Sendable, Equatable {
    /// No opt-out signal.
    case none
    /// May be looked up live, but nothing about it is kept long-term.
    /// Never empty.
    case storageOnly([StorageReason])
    /// Must not be processed at all.
    case hard(Reason)

    /// What set a hard opt-out.
    public enum Reason: Sendable, Equatable {
        /// `#nobot` or `#nobots` in the bio (`field` nil) or in the value of
        /// the named profile field.
        case noBotTag(field: String?)
    }

    /// What keeps an account out of long-term storage. Each is a setting that
    /// isn't shown on the profile.
    public enum StorageReason: String, Codable, Sendable, CaseIterable {
        /// Mastodon's `noindex`: "Include profile page in search engines" is
        /// off. Servers can make that the default, and many do.
        case noindex
        /// `indexable: false`: "Include public posts in search results" is
        /// off. On Mastodon it's off unless the account turns it on.
        case notIndexable
        /// `discoverable: false`: "Feature me in discovery experiences" is off.
        case notDiscoverable
    }

    public static func classify(_ account: Account) -> OptOut {
        if let reason = noBotTag(bio: account.note, fields: account.fields) {
            return .hard(reason)
        }
        return storage(noindex: account.noindex, indexable: account.indexable, discoverable: account.discoverable)
    }

    /// The same rules for an ActivityPub actor. Mastodon's `noindex` isn't in
    /// actor documents, so only the tags and the indexing flags apply.
    public static func classify(_ actor: APActor) -> OptOut {
        if let reason = noBotTag(bio: actor.summary, fields: actor.fields) {
            return .hard(reason)
        }
        return storage(noindex: nil, indexable: actor.indexable, discoverable: actor.discoverable)
    }

    static func storage(noindex: Bool?, indexable: Bool?, discoverable: Bool?) -> OptOut {
        var reasons: [StorageReason] = []
        if noindex == true {
            reasons.append(.noindex)
        }
        if indexable == false {
            reasons.append(.notIndexable)
        }
        if discoverable == false {
            reasons.append(.notDiscoverable)
        }
        return reasons.isEmpty ? .none : .storageOnly(reasons)
    }

    public var allowsProcessing: Bool {
        guard case .hard = self else {
            return true
        }
        return false
    }

    public var allowsStorage: Bool {
        self == .none
    }

    /// The hard opt-out's reason, or nil.
    public var reason: Reason? {
        guard case .hard(let reason) = self else {
            return nil
        }
        return reason
    }

    /// Why the account isn't stored; empty when it is, or when it isn't
    /// processed at all.
    public var storageReasons: [StorageReason] {
        guard case .storageOnly(let reasons) = self else {
            return []
        }
        return reasons
    }

    static func noBotTag(bio: String, fields: [Account.Field]) -> Reason? {
        if containsNoBotTag(HTMLText.strip(bio)) {
            return .noBotTag(field: nil)
        }
        if let field = fields.first(where: { containsNoBotTag(HTMLText.strip($0.value)) }) {
            return .noBotTag(field: HTMLText.strip(field.name))
        }
        return nil
    }

    static func containsNoBotTag(_ text: String) -> Bool {
        text.contains(/(?i)#nobots?(?![\p{L}\p{N}_])/)
    }
}
