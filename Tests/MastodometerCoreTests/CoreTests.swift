import Foundation
import Testing
import _CryptoExtras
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

    @Test func parsesAkkomaNoticeURL() throws {
        let ref = try StatusReference(url: "https://akko.wtf/notice/BDa4EOoYHXegbRh9Au")
        #expect(ref == StatusReference(host: "akko.wtf", statusID: "BDa4EOoYHXegbRh9Au", user: nil))
        #expect(ref.expectedHandle == nil)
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
        #expect(OptOut.classify(account(note: note)) == .hard(.noBotTag(field: nil)))
    }

    @Test(arguments: ["#nobots", "#NoBots", "#NOBOT", "(#nobot)"])
    func noBotVariants(tag: String) {
        #expect(OptOut.classify(account(note: "<p>I am \(tag) please</p>")) == .hard(.noBotTag(field: nil)))
    }

    @Test func noBotInFieldValue() {
        let fields = [Account.Field(name: "Policy", value: "#nobot")]
        #expect(OptOut.classify(account(fields: fields)) == .hard(.noBotTag(field: "Policy")))
    }

    @Test(arguments: ["#nobotanist", "nobot", "#nobot_policy"])
    func similarWordsDoNotMatch(text: String) {
        #expect(OptOut.classify(account(note: text)) == .none)
    }

    /// Mastodon servers can make `noindex` the default, and it's aimed at
    /// search engines, so it only keeps the account out of storage.
    @Test func noindexIsStorageOnly() {
        #expect(OptOut.classify(account(noindex: true)) == .storageOnly([.noindex]))
    }

    @Test func listsEveryStorageReason() {
        let optOut = OptOut.classify(account(noindex: true, indexable: false, discoverable: false))
        #expect(optOut.storageReasons == [.noindex, .notIndexable, .notDiscoverable])
        #expect(optOut.allowsProcessing)
        #expect(!optOut.allowsStorage)
    }

    @Test func indexableFalseIsStorageOnly() {
        #expect(OptOut.classify(account(indexable: false)) == .storageOnly([.notIndexable]))
    }

    @Test func discoverableFalseIsStorageOnly() {
        #expect(OptOut.classify(account(indexable: true, discoverable: false)) == .storageOnly([.notDiscoverable]))
    }

    @Test func hardWinsOverStorageOnly() {
        #expect(OptOut.classify(account(note: "#nobot", indexable: false)) == .hard(.noBotTag(field: nil)))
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

@Suite struct PostURLTests {
    @Test func acceptsAnyHTTPSPage() throws {
        let url = "https://flipboard.com/@cbcnews/top-stories-01r3k2ttz/-/a-CosOGIKhSeSLuXzgpmcoZA%3Aa%3A107108217-%2F0"
        let post = try PostURL(url: url)
        #expect(post.host == "flipboard.com")
        #expect(post.url == url)
    }

    @Test(arguments: [
        "http://scoat.es/@sean/1",
        "https://127.0.0.1/@a/1",
        "https://localhost/@a/1",
        "https://scoat.es:8443/@a/1",
        "https://user@scoat.es/@a/1",
        "https://scoat.es/@a/1#top",
        "not a url",
    ])
    func rejects(url: String) {
        #expect(throws: MastodonURLError.self) {
            try PostURL(url: url)
        }
    }
}

/// draft-cavage-http-signatures-12, appendix C.2 ("Basic Test").
@Suite struct HTTPSignatureTests {
    static let testKey = """
        -----BEGIN RSA PRIVATE KEY-----
        MIICXgIBAAKBgQDCFENGw33yGihy92pDjZQhl0C36rPJj+CvfSC8+q28hxA161QF
        NUd13wuCTUcq0Qd2qsBe/2hFyc2DCJJg0h1L78+6Z4UMR7EOcpfdUE9Hf3m/hs+F
        UR45uBJeDK1HSFHD8bHKD6kv8FPGfJTotc+2xjJwoYi+1hqp1fIekaxsyQIDAQAB
        AoGBAJR8ZkCUvx5kzv+utdl7T5MnordT1TvoXXJGXK7ZZ+UuvMNUCdN2QPc4sBiA
        QWvLw1cSKt5DsKZ8UETpYPy8pPYnnDEz2dDYiaew9+xEpubyeW2oH4Zx71wqBtOK
        kqwrXa/pzdpiucRRjk6vE6YY7EBBs/g7uanVpGibOVAEsqH1AkEA7DkjVH28WDUg
        f1nqvfn2Kj6CT7nIcE3jGJsZZ7zlZmBmHFDONMLUrXR/Zm3pR5m0tCmBqa5RK95u
        412jt1dPIwJBANJT3v8pnkth48bQo/fKel6uEYyboRtA5/uHuHkZ6FQF7OUkGogc
        mSJluOdc5t6hI1VsLn0QZEjQZMEOWr+wKSMCQQCC4kXJEsHAve77oP6HtG/IiEn7
        kpyUXRNvFsDE0czpJJBvL/aRFUJxuRK91jhjC68sA7NsKMGg5OXb5I5Jj36xAkEA
        gIT7aFOYBFwGgQAQkWNKLvySgKbAZRTeLBacpHMuQdl1DfdntvAyqpAZ0lY0RKmW
        G6aFKaqQfOXKCyWoUiVknQJAXrlgySFci/2ueKlIE1QqIiLSZ8V8OlpFLRnb1pzI
        7U1yQXnTAEFYM560yJlzUpOb1V4cScGd365tiSMvxLOvTA==
        -----END RSA PRIVATE KEY-----
        """

    @Test func matchesDraftBasicTest() throws {
        // The draft's key is 1024 bits, below what `HTTPSigner(pem:)` accepts.
        let key = try _RSA.Signing.PrivateKey(unsafePEMRepresentation: Self.testKey)
        let signer = HTTPSigner(keyID: "Test", key: key)
        let headers = try signer.sign(
            method: "POST",
            target: "/foo?param=value&pet=dog",
            host: "example.com",
            date: Date(timeIntervalSince1970: 1_388_957_500)
        )
        #expect(headers.date == "Sun, 05 Jan 2014 21:31:40 GMT")
        let expected = "qdx+H7PHHDZgy4y/Ahn9Tny9V3GP6YgBPyUXMmoxWtLbHpUnXS2mg2+SbrQDMCJypxBLSPQR2aAjn7ndmw2iicw3HMbe8VfEdKFYRqzic+efkb3nndiv/x1xSHDJWeSWkx3ButlYSuBskLu6kd9Fswtemr3lgdDEmn04swr2Os0="
        #expect(headers.signature == #"keyId="Test",algorithm="rsa-sha256",headers="(request-target) host date",signature="\#(expected)""#)
    }

    @Test func refusesShortKeysFromPEM() {
        #expect(throws: (any Error).self) {
            try HTTPSigner(keyID: "Test", pem: Self.testKey)
        }
    }
}

/// Fixtures trimmed from real responses (December 2026).
@Suite struct ActivityPubParsingTests {
    static func json(_ text: String) throws -> JSONValue {
        try JSONValue.decode(Data(text.utf8))
    }

    @Test func findsAlternateLinkInFlipboardPage() {
        let html = #"<head><link rel="canonical" href="https://flipboard.com/x"/><link href="https://flipboard.com/users/cbcnews/statuses/CosOGIKhSeSLuXzgpmcoZA:a:107108217" rel="alternate" type="application/activity+json"/></head>"#
        #expect(ActivityPub.alternateLink(inHTML: html) == "https://flipboard.com/users/cbcnews/statuses/CosOGIKhSeSLuXzgpmcoZA:a:107108217")
    }

    @Test func ignoresOtherAlternates() {
        let html = #"<link rel='alternate' type='application/rss+xml' href='/feed'><LINK REL=alternate TYPE='application/ld+json; profile="https://www.w3.org/ns/activitystreams"' HREF='/objects/1?a=1&amp;b=2'>"#
        #expect(ActivityPub.alternateLink(inHTML: html) == "/objects/1?a=1&b=2")
    }

    @Test func readsMastodonNote() throws {
        let note = try APPost(Self.json("""
            {"id":"https://scoat.es/users/sean/statuses/117560590615911138","type":"Note",
            "url":"https://scoat.es/@sean/117560590615911138","attributedTo":"https://scoat.es/users/sean",
            "likes":{"id":"https://scoat.es/users/sean/statuses/117560590615911138/likes","type":"Collection","totalItems":25},
            "shares":{"id":"https://scoat.es/users/sean/statuses/117560590615911138/shares","type":"Collection","totalItems":10},
            "published":"2026-11-04T22:44:14Z","summary":null,"sensitive":false,"content":"<p>MeshCoCo</p>",
            "attachment":[{"type":"Document","mediaType":"image/jpeg",
            "url":"https://cdn.masto.host/scoates/media_attachments/files/117/560/590/495/133/349/original/5256707e64116157.jpeg",
            "name":"MeshCoCo: a Tandy Color Computer 3"}]}
            """))
        #expect(note.url == "https://scoat.es/@sean/117560590615911138")
        #expect(note.attributedTo == "https://scoat.es/users/sean")
        #expect(note.shares == .known(10))
        #expect(note.likes == .known(25))
        #expect(note.summary == "")
        #expect(note.media.first?.kind == .image)
        #expect(note.media.first?.description == "MeshCoCo: a Tandy Color Computer 3")
    }

    @Test func unwrapsCreateAndPicksPersonAuthor() throws {
        let note = try APPost(Self.json("""
            {"type":"Create","object":{"id":"https://video.example/videos/1","type":"Video",
            "attributedTo":[{"type":"Group","id":"https://video.example/c/chan"},{"type":"Person","id":"https://video.example/a/ann"}],
            "url":[{"type":"Link","mediaType":"video/mp4","href":"https://video.example/1.mp4"},{"type":"Link","mediaType":"text/html","href":"https://video.example/w/1"}],
            "contentMap":{"en":"<p>hello</p>"},"shares":"https://video.example/videos/1/shares"}}
            """))
        #expect(note.attributedTo == "https://video.example/a/ann")
        #expect(note.url == "https://video.example/w/1")
        #expect(note.content == "<p>hello</p>")
        #expect(note.shares == .link("https://video.example/videos/1/shares"))
    }

    @Test func actorIsNotAPost() throws {
        let person = try Self.json(#"{"type":"Person","id":"https://flipboard.com/users/cbcnews","preferredUsername":"cbcnews"}"#)
        #expect(throws: ResolveError.profile) {
            try APPost(person)
        }
        let actor = try APActor(person)
        #expect(actor.handle == "cbcnews@flipboard.com")
    }

    @Test func readsActorFieldsAndOptOut() throws {
        let actor = try APActor(Self.json("""
            {"type":"Person","id":"https://scoat.es/users/sean","preferredUsername":"sean","indexable":false,
            "followers":"https://scoat.es/users/sean/followers",
            "attachment":[{"type":"PropertyValue","name":"bots","value":"<p>#NoBot</p>"}]}
            """))
        #expect(actor.followers == .link("https://scoat.es/users/sean/followers"))
        #expect(OptOut.classify(actor) == .hard(.noBotTag(field: "bots")))
    }
}
