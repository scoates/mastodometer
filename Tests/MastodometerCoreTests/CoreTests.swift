import Foundation
import Testing
@testable import MastodometerCore

@Suite struct StatusReferenceTests {
    @Test func parsesProfileStyleURL() throws {
        let ref = try StatusReference(url: "https://mastodon.social/@Gargron/110000000000000000")
        #expect(ref == StatusReference(host: "mastodon.social", statusID: "110000000000000000", user: "Gargron"))
        #expect(ref.expectedHandle == "gargron@mastodon.social")
    }

    @Test func parsesActivityPubStyleURL() throws {
        let ref = try StatusReference(url: "https://scoat.es/users/sean/statuses/1234/")
        #expect(ref == StatusReference(host: "scoat.es", statusID: "1234", user: "sean"))
    }

    @Test func keepsRemoteUser() throws {
        let ref = try StatusReference(url: "https://scoat.es/@markstory@mastodon.social/117773756792059529")
        #expect(ref.statusID == "117773756792059529")
        #expect(ref.expectedHandle == "markstory@mastodon.social")
    }

    @Test func lowercasesHost() throws {
        let ref = try StatusReference(url: "https://Scoat.ES/@sean/1")
        #expect(ref.host == "scoat.es")
    }

    @Test(arguments: [
        "http://scoat.es/@sean/1",
        "https://scoat.es/@sean",
        "https://scoat.es/@sean/abc",
        "scoat.es/@sean/1",
    ])
    func rejectsUnparseable(url: String) {
        #expect(throws: MastodonURLError.unparseable(url)) {
            try StatusReference(url: url)
        }
    }

    @Test(arguments: [
        "https://127.0.0.1/@a/1",
        "https://localhost/@a/1",
        "https://scoat.es:8443/@a/1",
        "https://[::1]/@a/1",
        "https://intranet/@a/1",
        "https://box.local/@a/1",
        "https://metadata.internal/@a/1",
        "https://10.0.0.1/@a/1",
    ])
    func rejectsDisallowedHosts(url: String) {
        #expect(throws: (any Error).self) {
            try StatusReference(url: url)
        }
    }
}

@Suite struct AccountReferenceTests {
    @Test func parsesLocalAccount() throws {
        let ref = try AccountReference(url: "https://scoat.es/@sean")
        #expect(ref == AccountReference(host: "scoat.es", acct: "sean"))
    }

    @Test func keepsRemoteDomain() throws {
        let ref = try AccountReference(url: "https://mastodon.social/@sean@scoat.es/")
        #expect(ref == AccountReference(host: "mastodon.social", acct: "sean@scoat.es"))
    }

    @Test func parsesUsersPath() throws {
        let ref = try AccountReference(url: "https://scoat.es/users/sean")
        #expect(ref.acct == "sean")
    }

    @Test func rejectsStatusURL() {
        #expect(throws: (any Error).self) {
            try AccountReference(url: "https://scoat.es/@sean/1234")
        }
    }
}

@Suite struct OptOutTests {
    func account(
        note: String = "",
        fields: [Account.Field] = [],
        noindex: Bool? = nil,
        indexable: Bool? = nil,
        discoverable: Bool? = nil
    ) -> Account {
        Account(
            id: "1",
            acct: "someone",
            note: note,
            fields: fields,
            followersCount: 10,
            noindex: noindex,
            indexable: indexable,
            discoverable: discoverable
        )
    }

    @Test func nullFieldsMeanNoOptOut() {
        #expect(OptOut.classify(account()) == .none)
    }

    @Test func noBotHashtagLinkInNote() {
        let note = #"<p>Hi <a href="https://scoat.es/tags/nobot" class="mention hashtag">#<span>nobot</span></a></p>"#
        #expect(OptOut.classify(account(note: note)) == .hard)
    }

    @Test(arguments: ["#nobots", "#NoBots", "#NOBOT", "(#nobot)"])
    func noBotVariants(tag: String) {
        #expect(OptOut.classify(account(note: "<p>I am \(tag) please</p>")) == .hard)
    }

    @Test func noBotInFieldValue() {
        let fields = [Account.Field(name: "Policy", value: "#nobot")]
        #expect(OptOut.classify(account(fields: fields)) == .hard)
    }

    @Test(arguments: ["#nobotanist", "nobot", "#nobot_policy"])
    func similarWordsDoNotMatch(text: String) {
        #expect(OptOut.classify(account(note: text)) == .none)
    }

    @Test func noindexIsHard() {
        #expect(OptOut.classify(account(noindex: true)) == .hard)
    }

    @Test func indexableFalseIsStorageOnly() {
        #expect(OptOut.classify(account(indexable: false)) == .storageOnly)
    }

    @Test func discoverableFalseIsStorageOnly() {
        #expect(OptOut.classify(account(indexable: true, discoverable: false)) == .storageOnly)
    }

    @Test func hardWinsOverStorageOnly() {
        #expect(OptOut.classify(account(note: "#nobot", indexable: false)) == .hard)
    }
}

/// Expected values come from `estimate_reach` in mastodometer.py.
@Suite struct ReachEstimateTests {
    let counts = [500, 2000, 30, 0, 12345]

    @Test func matchesPythonDefaults() {
        let result = ReachEstimate.estimateReach(authorFollowers: 1000, boosterFollowers: counts, parameters: .default)
        #expect(result == 5992)
    }

    @Test func matchesPythonCustomParameters() {
        let parameters = ReachParameters(overlap: 0.25, decayRate: 0.8)
        let result = ReachEstimate.estimateReach(authorFollowers: 1000, boosterFollowers: counts, parameters: parameters)
        #expect(result == 6381)
    }

    @Test func noBoosters() {
        #expect(ReachEstimate.estimateReach(authorFollowers: 42, boosterFollowers: [], parameters: .default) == 42)
    }

    @Test func noOverlapNoDecay() {
        let parameters = ReachParameters(overlap: 0, decayRate: 1)
        let result = ReachEstimate.estimateReach(
            authorFollowers: 7,
            boosterFollowers: Array(repeating: 3, count: 100),
            parameters: parameters
        )
        #expect(result == 307)
    }

    @Test func upperBoundAndTopBoosters() {
        let boosters = counts.enumerated().map { Booster(handle: "b\($0.offset)", followersCount: $0.element) }
        let estimate = ReachEstimate(authorFollowers: 1000, boosters: boosters, parameters: .default)
        #expect(estimate.naiveUpperBound == 15875)
        #expect(estimate.topBoosters.map(\.handle) == ["b4", "b1", "b0", "b2", "b3"])
    }

    @Test func clampsParameters() {
        let parameters = ReachParameters(overlap: 3, decayRate: -1)
        #expect(parameters == ReachParameters(overlap: 1, decayRate: 0))
    }
}

@Suite struct AttachmentDecodingTests {
    @Test func keepsHTTPSURLsOnlyAndCapsCount() throws {
        let attachment = #"{"type": "image", "url": "https://files.scoat.es/a.png", "preview_url": "javascript:alert(1)", "description": "alt"}"#
        let json = #"""
            {"id": "1", "created_at": "2026-12-12T14:15:11.987Z", "content": "", "sensitive": true,
             "account": {"id": "1", "acct": "sean"},
             "media_attachments": [\#(attachment), \#(attachment), \#(attachment), \#(attachment), \#(attachment),
               {"type": "something-new", "url": null, "remote_url": "https://elsewhere.example/b.png", "description": null}]}
            """#
        let status = try MastodonJSON.decoder().decode(Status.self, from: Data(json.utf8))
        #expect(status.sensitive)
        #expect(status.mediaAttachments.count == 4)
        #expect(status.mediaAttachments[0] == MediaAttachment(kind: .image, url: "https://files.scoat.es/a.png", previewURL: nil, description: "alt"))
    }

    @Test func fallsBackToRemoteURLAndUnknownKind() throws {
        let json = #"""
            {"id": "1", "created_at": "2026-12-12T14:15:11.987Z", "account": {"id": "1", "acct": "sean"},
             "media_attachments": [{"type": "something-new", "url": null, "remote_url": "https://elsewhere.example/b.png"}]}
            """#
        let status = try MastodonJSON.decoder().decode(Status.self, from: Data(json.utf8))
        #expect(status.mediaAttachments == [MediaAttachment(kind: .unknown, url: "https://elsewhere.example/b.png", previewURL: nil, description: "")])
    }
}

@Suite struct PostBodyTests {
    @Test func keepsHTTPSLinksAndLineStructure() {
        let html = #"<p>Hi <a href="https://chaos.social/@foulab" class="mention">@<span>foulab</span></a> &amp; <a href="javascript:alert(1)">bad</a><br>two</p><p></p><p>three</p>"#
        let body = PostBody.parse(html)
        #expect(body.paragraphs == [
            [[.text("Hi "), .link(text: "@foulab", href: "https://chaos.social/@foulab"), .text(" & bad")], [.text("two")]],
            [[.text("three")]],
        ])
        #expect(body.plainText == "Hi @foulab & bad\ntwo\n\nthree")
    }

    @Test func truncationKeepsLinkTarget() {
        let body = PostBody.parse(#"<p>see <a href="https://scoat.es/@sean">https://scoat.es/@sean</a> now</p>"#)
        #expect(body.truncated(to: 10).paragraphs == [[[.text("see "), .link(text: "https:", href: "https://scoat.es/@sean"), .text("…")]]])
        #expect(body.truncated(to: 100) == body)
    }
}

@Suite struct TruncationTests {
    @Test func cutsLongTextAtLimit() {
        #expect(Lookups.truncated("abc def ghi", to: 8) == "abc def…")
        #expect(Lookups.truncated("short", to: 8) == "short")
    }
}

@Suite struct HTMLTextTests {
    @Test func matchesPythonStripHTML() {
        let html = #"<p>Hello &amp; <a href="x">#<span>nobot</span></a></p><p>line<br>two&#39;s &#x1F600;</p>"#
        #expect(HTMLText.strip(html) == "Hello & #nobot\n\nline\ntwo's 😀")
    }

    @Test func leavesUnknownEntities() {
        #expect(HTMLText.strip("a &bogus; b") == "a &bogus; b")
    }

    @Test func collapsesBlankLines() {
        #expect(HTMLText.strip("<p>a</p><p></p><p>b</p>") == "a\n\nb")
    }
}
