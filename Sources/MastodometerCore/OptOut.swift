import Foundation

/// How far an account has opted out of tools like this one.
public enum OptOut: Sendable, Equatable {
    /// No opt-out signal.
    case none
    /// May be looked up live, but nothing about it is kept long-term.
    /// Set by `indexable == false` or `discoverable == false`.
    case storageOnly
    /// Must not be processed at all. Set by `#nobot`/`#nobots` in the bio or a
    /// profile field value, or `noindex == true`.
    case hard

    public static func classify(_ account: Account) -> OptOut {
        if account.noindex == true || hasNoBotTag(account) {
            return .hard
        }
        if account.indexable == false || account.discoverable == false {
            return .storageOnly
        }
        return .none
    }

    /// The same rules for an ActivityPub actor. Mastodon's `noindex` isn't in
    /// actor documents, so only the tags and the indexing flags apply.
    public static func classify(_ actor: APActor) -> OptOut {
        let texts = [actor.summary] + actor.fields.map(\.value)
        if texts.contains(where: { containsNoBotTag(HTMLText.strip($0)) }) {
            return .hard
        }
        if actor.indexable == false || actor.discoverable == false {
            return .storageOnly
        }
        return .none
    }

    public var allowsProcessing: Bool {
        self != .hard
    }

    public var allowsStorage: Bool {
        self == .none
    }

    static func hasNoBotTag(_ account: Account) -> Bool {
        let texts = [account.note] + account.fields.map(\.value)
        return texts.contains { containsNoBotTag(HTMLText.strip($0)) }
    }

    static func containsNoBotTag(_ text: String) -> Bool {
        text.contains(/(?i)#nobots?(?![\p{L}\p{N}_])/)
    }
}
