import Testing
@testable import MastodometerCore

@Suite struct StatusReferenceTests {
    @Test func parsesProfileStyleURL() throws {
        let ref = try StatusReference(url: "https://mastodon.social/@Gargron/110000000000000000")
        #expect(ref == StatusReference(host: "mastodon.social", statusID: "110000000000000000"))
    }

    @Test func parsesActivityPubStyleURL() throws {
        let ref = try StatusReference(url: "https://scoat.es/users/sean/statuses/1234/")
        #expect(ref == StatusReference(host: "scoat.es", statusID: "1234"))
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
