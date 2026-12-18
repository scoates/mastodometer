import Configuration
import Crypto
import Foundation
import Hummingbird
import HummingbirdTesting
import Logging
import Synchronization
import Testing
@testable import MastodometerCore
@testable import MastodometerWeb

/// In-memory Mastodon instance that counts its calls.
final class StubMastodon: MastodonAPI {
    struct State {
        var statuses: [String: Status] = [:]
        var boosters: [String: Paged<Account>] = [:]
        var accounts: [String: Account] = [:]
        var accountStatuses: [String: [Status]] = [:]
        var delay: Duration = .zero
        var calls = 0
        /// The host of each `status` call.
        var statusHosts: [String] = []
    }

    let state = Mutex(State())

    var calls: Int { state.withLock { $0.calls } }

    func record() async throws(MastodonError) -> Duration {
        let delay = state.withLock { state in
            state.calls += 1
            return state.delay
        }
        return delay
    }

    func wait(_ delay: Duration, deadline: Deadline) async throws(MastodonError) {
        guard delay > .zero else {
            return
        }
        try? await Task.sleep(for: delay)
        if deadline.hasPassed {
            throw .timedOut
        }
    }

    func status(host: String, id: String, deadline: Deadline) async throws(MastodonError) -> Status {
        state.withLock { $0.statusHosts.append(host) }
        try await wait(try await record(), deadline: deadline)
        guard let status = state.withLock({ $0.statuses[id] }) else {
            throw .notFound
        }
        return status
    }

    func rebloggedBy(host: String, statusID: String, maxPages: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Account> {
        try await wait(try await record(), deadline: deadline)
        return state.withLock { $0.boosters[statusID] } ?? Paged(items: [], completeness: .complete)
    }

    func lookupAccount(host: String, acct: String, deadline: Deadline) async throws(MastodonError) -> Account {
        try await wait(try await record(), deadline: deadline)
        guard let account = state.withLock({ $0.accounts[acct] }) else {
            throw .notFound
        }
        return account
    }

    func accountStatuses(host: String, accountID: String, limit: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Status> {
        try await wait(try await record(), deadline: deadline)
        let statuses = state.withLock { $0.accountStatuses[accountID] } ?? []
        return Paged(items: Array(statuses.prefix(limit)), completeness: .complete)
    }
}

/// In-memory ActivityPub servers. A URL with no document answers 401, as a
/// server that requires signed fetches does.
final class StubActivityPub: ActivityPubAPI {
    struct State {
        var documents: [String: APDocument] = [:]
        var fetched: [String] = []
    }

    let state = Mutex(State())

    var fetched: [String] { state.withLock { $0.fetched } }

    func add(_ url: String, json: String) throws {
        let value = try JSONValue.decode(Data(json.utf8))
        state.withLock { $0.documents[url] = .object(value) }
    }

    func add(_ url: String, page alternate: String?) {
        state.withLock { $0.documents[url] = .page(alternate: alternate) }
    }

    func fetch(_ url: String, deadline: Deadline) async throws(MastodonError) -> APFetched {
        let document = state.withLock { state in
            state.fetched.append(url)
            return state.documents[url]
        }
        guard let document else {
            throw .httpStatus(401)
        }
        return APFetched(url: url, document: document)
    }
}

func account(_ acct: String, followers: Int, note: String = "", noindex: Bool? = nil, indexable: Bool? = nil) -> Account {
    Account(id: "id-\(acct)", acct: acct, note: note, followersCount: followers, noindex: noindex, indexable: indexable)
}

func status(
    _ id: String,
    by author: Account,
    reblogs: Int = 0,
    favourites: Int = 0,
    quotes: Int? = nil,
    content: String = "<p>hello</p>",
    spoiler: String = "",
    media: [MediaAttachment] = [],
    sensitive: Bool = false
) -> Status {
    Status(
        id: id,
        url: "https://scoat.es/@\(author.acct)/\(id)",
        createdAt: "2025-10-21T15:50:12.000Z",
        content: content,
        spoilerText: spoiler,
        sensitive: sensitive,
        mediaAttachments: media,
        reblogsCount: reblogs,
        favouritesCount: favourites,
        quotesCount: quotes,
        account: author
    )
}

struct Harness {
    let stub = StubMastodon()
    let activityPub = StubActivityPub()
    let store = MemoryStore()
    let config: AppConfig
    let actor: AppActor?

    init(config: AppConfig = AppConfig(rateSalt: "test"), actor: AppActor? = nil) {
        self.config = config
        self.actor = actor
    }

    func test(_ body: @Sendable (any TestClientProtocol) async throws -> Void) async throws {
        var logger = Logger(label: "test")
        logger.logLevel = .debug
        let app = Mastodometer(api: stub, activityPub: activityPub, actor: actor, store: store, config: config, logger: logger)
        let responder: ContextAdapter<LocalRequestContext> = AppRouter.responder(app: app) { $0.clientAddress }
        let application = Application(responder: responder, logger: logger)
        try await application.test(.router, body)
    }
}

extension TestResponse {
    var text: String { String(buffer: body) }
}

let postURL = "https://scoat.es/@sean/111"
let reachPath = "/reach/scoat.es/@sean/111"

@Suite struct ReachRouteTests {
    @Test func rendersEstimateAndArchivesStorableAccounts() async throws {
        let harness = Harness()
        let author = account("sean", followers: 1000)
        harness.stub.state.withLock { state in
            state.statuses["111"] = status("111", by: author, reblogs: 3)
            state.boosters["111"] = Paged(
                items: [
                    account("alice", followers: 500),
                    account("bob@other.example", followers: 2000, indexable: false),
                    account("carol", followers: 30, note: "<p>#nobot</p>"),
                ],
                completeness: .complete
            )
        }
        try await harness.test { client in
            let response = try await client.execute(uri: reachPath, method: .get)
            #expect(response.status == .ok)
            let html = response.text
            #expect(html.contains("Reach of a post by @sean@scoat.es"))
            #expect(html.contains("@alice@scoat.es"))
            #expect(html.contains("@bob@other.example"))
            #expect(!html.contains("carol"))
            #expect(html.contains("Boosters left out (#nobot)"))
            #expect(html.contains("@sean@scoat.es has no opt-out settings"))
            #expect(html.contains("1 booster was left out of the estimate, because they have #nobot or #nobots"))
            #expect(html.contains("1 booster was counted but not stored"))
            // 1000 + 500*0.4 + 2000*0.4*0.95 = 1960, with carol left out
            #expect(html.contains("1,960"))
            #expect(response.headers[.contentSecurityPolicy] != nil)
        }
        let keys = await harness.store.allKeys().map { "\($0.pk) \($0.sk)" }
        #expect(keys.contains("ACCT#sean@scoat.es PROFILE"))
        #expect(keys.contains("ACCT#alice@scoat.es BOOSTED#sean@scoat.es#scoat.es#111"))
        #expect(keys.contains("ACCT#sean@scoat.es BOOSTEDBY#alice@scoat.es#scoat.es#111"))
        #expect(!keys.contains { $0.contains("bob") })
        #expect(!keys.contains { $0.contains("carol") })
        let cached = try #require(await harness.store.get(ResultCache.reachKey(PostURL(url: postURL))))
        #expect(cached["payload"]?.string?.contains("carol") == false)
    }

    @Test func refusesOptedOutAuthorAndPurgesStoredData() async throws {
        let harness = Harness()
        let author = account("sean", followers: 1000, note: "<p>Hi. #NoBots</p>")
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: author, reblogs: 1) }
        let archive = Archive(store: harness.store, logger: Logger(label: "test"))
        let earlier = ReachSnapshot(
            host: "scoat.es",
            statusID: "99",
            statusURL: nil,
            statusCreatedAt: "2025-01-01T00:00:00.000Z",
            body: PostBody(paragraphs: []),
            spoilerText: "",
            sensitive: false,
            media: [],
            quotesCount: nil,
            authorHandle: "sean@scoat.es",
            authorDisplayName: "",
            authorFollowers: 900,
            authorAllowsStorage: true,
            reblogsCount: 1,
            boosters: [Booster(handle: "alice@scoat.es", followersCount: 5)],
            excludedBoosters: 0,
            completeness: .complete,
            fetchedAt: Date()
        )
        await archive.record(earlier, now: Date())
        #expect(await !harness.store.allKeys().isEmpty)

        try await harness.test { client in
            let response = try await client.execute(uri: reachPath, method: .get)
            #expect(response.status == .forbidden)
            #expect(response.text.contains("@sean@scoat.es has #nobot or #nobots in their bio"))
        }
        #expect(harness.stub.calls == 1)
        let remaining = await harness.store.allKeys().filter { !$0.pk.hasPrefix("RATE#") }
        // alice's profile stays; every item tying her to sean's post is gone.
        #expect(remaining.map(\.pk) == ["ACCT#alice@scoat.es"])
        #expect(remaining.map(\.sk) == ["PROFILE"])
    }

    @Test func secondRequestIsServedFromCache() async throws {
        let harness = Harness()
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: account("sean", followers: 10)) }
        try await harness.test { client in
            let first = try await client.execute(uri: reachPath, method: .get)
            #expect(first.text.contains("Fetched just now."))
            let second = try await client.execute(uri: reachPath + "?overlap=0.1", method: .get)
            #expect(second.text.contains("Fetched earlier and cached."))
            #expect(second.text.contains("Overlap (0.1)"))
        }
        #expect(harness.stub.calls == 1)
    }

    @Test func freshLookupsAreRateLimited() async throws {
        let harness = Harness(config: AppConfig(freshPerWindow: 2, totalPerWindow: 100, rateSalt: "test"))
        harness.stub.state.withLock { state in
            for id in ["1", "2", "3"] {
                state.statuses[id] = status(id, by: account("sean", followers: 10))
            }
        }
        try await harness.test { client in
            for id in ["1", "2"] {
                let response = try await client.execute(uri: "/reach/scoat.es/@sean/\(id)", method: .get)
                #expect(response.status == .ok)
            }
            let limited = try await client.execute(uri: "/reach/scoat.es/@sean/3", method: .get)
            #expect(limited.status == .tooManyRequests)
            #expect(limited.headers[.retryAfter] == "600")
            // Cached results don't count against the fresh limit.
            let cached = try await client.execute(uri: "/reach/scoat.es/@sean/1", method: .get)
            #expect(cached.status == .ok)
        }
        #expect(harness.stub.calls == 2)
    }

    @Test func slowInstanceTimesOut() async throws {
        let harness = Harness(config: AppConfig(deadlineSeconds: 0, rateSalt: "test"))
        harness.stub.state.withLock { state in
            state.statuses["111"] = status("111", by: account("sean", followers: 10))
            state.delay = .milliseconds(20)
        }
        try await harness.test { client in
            let response = try await client.execute(uri: reachPath, method: .get)
            #expect(response.status == .gatewayTimeout)
        }
    }

    @Test func partialBoosterListIsShownButNotCached() async throws {
        let harness = Harness()
        harness.stub.state.withLock { state in
            state.statuses["111"] = status("111", by: account("sean", followers: 10), reblogs: 200)
            state.boosters["111"] = Paged(items: [account("alice", followers: 5)], completeness: .partial)
        }
        try await harness.test { client in
            let response = try await client.execute(uri: reachPath, method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains("results are partial"))
        }
        let cached = await harness.store.allKeys().contains { $0.pk.hasPrefix("CACHE#") }
        #expect(!cached)
    }

    @Test(arguments: ["https://127.0.0.1/@a/1", "https://localhost/@a/1", "not a url"])
    func rejectsBadInputWithoutUpstreamCalls(url: String) async throws {
        let harness = Harness()
        let encoded = url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach?url=\(encoded)", method: .get)
            #expect(response.status == .badRequest)
        }
        #expect(harness.stub.calls == 0)
        #expect(harness.activityPub.fetched.isEmpty)
    }
}

@Suite struct PostDisplayTests {
    @Test func showsPostTextAndAuthor() async throws {
        let harness = Harness()
        let author = Account(id: "1", acct: "sean", displayName: "Sean Coates", followersCount: 10)
        harness.stub.state.withLock {
            $0.statuses["111"] = status("111", by: author, content: "<p>first<br>line two</p><p>&lt;b&gt;not bold&lt;/b&gt;</p>")
        }
        try await harness.test { client in
            let html = try await client.execute(uri: reachPath, method: .get).text
            #expect(html.contains("Sean Coates"))
            #expect(html.contains("<p>first<br>line two</p>"))
            #expect(html.contains("&lt;b&gt;not bold&lt;/b&gt;"))
            #expect(html.contains("View the original post"))
        }
    }

    @Test func linksMentions() async throws {
        let harness = Harness()
        let content = #"<p>Hi <span class="h-card"><a href="https://chaos.social/@foulab" class="u-url mention">@<span>foulab</span></a></span>!</p>"#
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: account("sean", followers: 10), content: content) }
        try await harness.test { client in
            let html = try await client.execute(uri: reachPath, method: .get).text
            #expect(html.contains(#"<p>Hi <a href="https://chaos.social/@foulab" rel="nofollow noopener">@foulab</a>!</p>"#))
        }
    }

    @Test func foldsTextBehindContentWarning() async throws {
        let harness = Harness()
        harness.stub.state.withLock {
            $0.statuses["111"] = status("111", by: account("sean", followers: 10), content: "<p>spoilers</p>", spoiler: "film ending")
        }
        try await harness.test { client in
            let html = try await client.execute(uri: reachPath, method: .get).text
            #expect(html.contains("<details><summary>Content warning: film ending</summary><p>spoilers</p></details>"))
        }
    }
}

@Suite struct AttachmentTests {
    @Test func listsAltTextWithPreviewFoldedAway() async throws {
        let harness = Harness()
        let media = [
            MediaAttachment(
                kind: .image,
                url: "https://files.scoat.es/cat.png",
                previewURL: "https://files.scoat.es/cat-small.png",
                description: "A cat asleep on a keyboard"
            ),
            MediaAttachment(kind: .audio, url: "https://files.scoat.es/purr.mp3", previewURL: nil, description: ""),
        ]
        harness.stub.state.withLock {
            $0.statuses["111"] = status("111", by: account("sean", followers: 10), media: media, sensitive: true)
        }
        try await harness.test { client in
            let response = try await client.execute(uri: reachPath, method: .get)
            let html = response.text
            #expect(html.contains("Image</span>: A cat asleep on a keyboard"))
            #expect(html.contains(#"<a href="https://files.scoat.es/cat.png">Open</a>"#))
            #expect(html.contains(#"<summary>Load preview (marked sensitive)</summary><img src="https://files.scoat.es/cat-small.png" alt="A cat asleep on a keyboard" loading="lazy">"#))
            #expect(html.contains("Audio</span><span class=\"muted\"> (no description)</span>"))
            #expect(response.headers[.contentSecurityPolicy]?.contains("img-src https:") == true)
        }
    }
}

@Suite struct AuthorMismatchTests {
    /// A truncated ID can name an unrelated older post on the same instance.
    @Test func refusesPostBySomeoneElse() async throws {
        let harness = Harness()
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: account("someone", followers: 10)) }
        try await harness.test { client in
            let response = try await client.execute(uri: reachPath, method: .get)
            #expect(response.status == .notFound)
            #expect(response.text.contains("That post isn&#39;t by @sean") || response.text.contains("That post isn't by @sean"))
            #expect(!response.text.contains("someone"))
            #expect(response.text.contains(#"value="\#(postURL)""#))

            // The cached snapshot from the first request gets the same check.
            let again = try await client.execute(uri: reachPath, method: .get)
            #expect(again.status == .notFound)
        }
        #expect(harness.stub.calls == 1)
    }

    @Test func acceptsRemoteAuthorOnLocalInstance() async throws {
        let harness = Harness()
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: account("Mark@Mastodon.Social", followers: 10)) }
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/scoat.es/@mark@mastodon.social/111", method: .get)
            #expect(response.status == .ok)
        }
    }
}

@Suite struct ReachQuotesTests {
    @Test func showsQuoteCountWithLink() async throws {
        let harness = Harness()
        let author = account("sean", followers: 10)
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: author, quotes: 2) }
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/scoat.es/@sean/111", method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains(#"<a href="https://scoat.es/@sean/111/quotes">2</a>"#))
        }
    }

    @Test func zeroQuotesHasNoLink() async throws {
        let harness = Harness()
        let author = account("sean", followers: 10)
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: author, quotes: 0) }
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/scoat.es/@sean/111", method: .get)
            #expect(response.status == .ok)
            #expect(!response.text.contains("/111/quotes"))
        }
    }

    @Test func olderInstanceSaysNotReported() async throws {
        let harness = Harness()
        let author = account("sean", followers: 10)
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: author, quotes: nil) }
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/scoat.es/@sean/111", method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains("not reported"))
        }
    }
}

@Suite struct PopularRouteTests {
    func harnessWithPosts(_ build: (Account) -> [Status], sean: Account = account("sean", followers: 10)) -> Harness {
        let harness = Harness()
        harness.stub.state.withLock { state in
            state.accounts["sean"] = sean
            state.accountStatuses[sean.id] = build(sean)
        }
        return harness
    }

    func order(_ html: String, of markers: [String]) -> [String] {
        markers.compactMap { marker in html.range(of: marker).map { (marker, $0.lowerBound) } }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    @Test func sortsWithoutRefetching() async throws {
        let harness = harnessWithPosts { sean in
            [
                status("3", by: sean, reblogs: 1, favourites: 5, content: "<p>post three</p>"),
                status("2", by: sean, reblogs: 9, favourites: 1, content: "<p>post two</p>"),
                status("1", by: sean, reblogs: 4, favourites: 7, content: "<p>post one</p>"),
            ]
        }
        let markers = ["post one", "post two", "post three"]
        try await harness.test { client in
            let byFavourites = try await client.execute(uri: "/popular/scoat.es/@sean?fetch=server&sort=favourites", method: .get)
            #expect(byFavourites.status == .ok)
            #expect(order(byFavourites.text, of: markers) == ["post one", "post three", "post two"])
            #expect(byFavourites.text.contains("3 recent posts looked at"))
            #expect(byFavourites.text.contains("href=\"/reach/scoat.es/@sean/1\""))

            // Boosts is the default sort.
            let byBoosts = try await client.execute(uri: "/popular/scoat.es/@sean?fetch=server", method: .get)
            #expect(order(byBoosts.text, of: markers) == ["post two", "post one", "post three"])
            #expect(byBoosts.text.contains("Fetched earlier and cached."))

            let byDate = try await client.execute(uri: "/popular/scoat.es/@sean?fetch=server&sort=date&limit=2", method: .get)
            #expect(order(byDate.text, of: markers) == ["post three", "post two"])
        }
        #expect(harness.stub.calls == 2)
    }

    @Test func shortListLinksToFullList() async throws {
        let harness = harnessWithPosts { sean in
            (1...30).map { status(String($0), by: sean, favourites: $0, content: "<p>post \($0)</p>") }
        }
        try await harness.test { client in
            let short = try await client.execute(uri: "/popular/scoat.es/@sean?fetch=server&sort=favourites", method: .get)
            #expect(short.text.contains("<p>post 30</p>"))
            #expect(!short.text.contains("<p>post 5</p>"))
            #expect(short.text.contains("Show all 30 posts"))
            #expect(short.text.contains(#"href="/popular/scoat.es/@sean?fetch=server&amp;sort=favourites&amp;all=1""#))

            let all = try await client.execute(uri: "/popular/scoat.es/@sean?fetch=server&sort=favourites&all=1", method: .get)
            #expect(all.text.contains("<p>post 5</p>"))
        }
    }

    @Test func storageOnlyOptOutIsShownButNotArchived() async throws {
        let harness = harnessWithPosts({ sean in [status("1", by: sean, favourites: 1)] }, sean: account("sean", followers: 10, indexable: false))
        try await harness.test { client in
            let response = try await client.execute(uri: "/popular/scoat.es/@sean?fetch=server", method: .get)
            #expect(response.status == .ok)
        }
        let archived = await harness.store.allKeys().filter { $0.pk.hasPrefix("ACCT#") || $0.pk.hasPrefix("STATUS#") }
        #expect(archived.isEmpty)
    }

    @Test func archivesFavouriteCounts() async throws {
        let harness = harnessWithPosts { sean in [status("1", by: sean, reblogs: 2, favourites: 3)] }
        try await harness.test { client in
            _ = try await client.execute(uri: "/popular/scoat.es/@sean?fetch=server", method: .get)
        }
        let meta = try #require(await harness.store.get(StoreKey(pk: "STATUS#scoat.es#1", sk: "META")))
        #expect(meta["favouritesCount"] == .number(3))
        #expect(meta["schema"] == .number(1))
        #expect(await harness.store.get(StoreKey(pk: "ACCT#sean@scoat.es", sk: "AUTHORED#scoat.es#1")) != nil)
    }

    /// foulab@chaos.social's case: `noindex` alone, which chaos.social sets by
    /// default. Looked up, not stored, and the page says why.
    @Test func noindexAccountIsShownButNotStored() async throws {
        let harness = Harness()
        harness.stub.state.withLock { $0.accounts["sean"] = account("sean", followers: 10, noindex: true) }
        try await harness.test { client in
            let response = try await client.execute(uri: "/popular/scoat.es/@sean", method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains("@sean@scoat.es is shown here but not stored, because “Include profile page in search engines” is off."))
            #expect(response.text.contains("Some servers turn the first one off for everyone by default."))
        }
        let archived = await harness.store.allKeys().contains { $0.pk.hasPrefix("ACCT#") }
        #expect(!archived)
    }
}

@Suite struct PageTests {
    @Test func indexHasBothForms() async throws {
        try await Harness().test { client in
            let response = try await client.execute(uri: "/", method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains(#"action="/reach""#))
            #expect(response.text.contains(#"action="/popular""#))
            #expect(response.text.components(separatedBy: #"<details class="options">"#).count == 3)
        }
    }

    @Test func optionsOpenWhenNotDefault() async throws {
        let harness = Harness()
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: account("sean", followers: 10)) }
        try await harness.test { client in
            let defaults = try await client.execute(uri: reachPath, method: .get)
            #expect(defaults.text.contains(#"<details class="options">"#))
            let adjusted = try await client.execute(uri: reachPath + "?overlap=0.1", method: .get)
            #expect(adjusted.text.contains(#"<details class="options" open"#))
        }
    }

    @Test func scriptComesFromThisSite() async throws {
        try await Harness().test { client in
            let page = try await client.execute(uri: "/", method: .get)
            let csp = try #require(page.headers[.contentSecurityPolicy])
            #expect(csp.contains("script-src 'self';"))
            #expect(csp.contains("connect-src 'self' https:;"))
            #expect(page.text.contains(#"<script src="\#(AppScript.path)" defer"#))

            let script = try await client.execute(uri: AppScript.path, method: .get)
            #expect(script.status == .ok)
            #expect(script.headers[.contentType] == "text/javascript; charset=utf-8")
            #expect(script.text == AppScript.js)
        }
    }

    @Test func robotsDisallowsResultPages() async throws {
        try await Harness().test { client in
            let response = try await client.execute(uri: "/robots.txt", method: .get)
            #expect(response.text == "User-agent: *\nDisallow: /reach\nDisallow: /popular\n")
        }
    }
}

/// The environment variable names here are the ones deploy/template.yaml sets.
@Suite struct AppConfigTests {
    @Test func readsTemplateEnvironmentNames() {
        let provider = EnvironmentVariablesProvider(environmentVariables: [
            "TABLE_NAME": "mastodometer-Table",
            "AWS_REGION": "ca-central-1",
            "CACHE_TTL_REACH": "61",
            "CACHE_TTL_POPULAR": "62",
            "LIMITS_DEADLINE": "9",
            "LIMITS_UPSTREAM_TIMEOUT": "3",
            "LIMITS_BOOSTERS_PAGES": "2",
            "LIMITS_POPULAR_MAX": "120",
            "RATE_FRESH_PER_WINDOW": "5",
            "RATE_TOTAL_PER_WINDOW": "50",
            "RATE_WINDOW": "300",
            "RATE_SALT": "salty",
        ])
        let config = AppConfig(reader: ConfigReader(provider: provider))
        #expect(config.tableName == "mastodometer-Table")
        #expect(config.reachCacheTTL == 61)
        #expect(config.popularCacheTTL == 62)
        #expect(config.deadlineSeconds == 9)
        #expect(config.upstreamTimeoutSeconds == 3)
        #expect(config.boosterPages == 2)
        #expect(config.popularMax == 120)
        #expect(config.freshPerWindow == 5)
        #expect(config.totalPerWindow == 50)
        #expect(config.rateWindowSeconds == 300)
        #expect(config.rateSalt == "salty")
    }

    @Test func emptyTableNameMeansMemoryStore() {
        let provider = EnvironmentVariablesProvider(environmentVariables: ["TABLE_NAME": ""])
        #expect(AppConfig(reader: ConfigReader(provider: provider)).tableName == nil)
    }
}

@Suite struct CleanURLTests {
    @Test func formSubmissionRedirectsToPathFormWithoutDefaults() async throws {
        let harness = Harness()
        try await harness.test { client in
            let response = try await client.execute(
                uri: "/reach?url=https%3A%2F%2Fscoat.es%2F%40sean%2F111&overlap=0.6&decay=0.9",
                method: .get
            )
            #expect(response.status == .seeOther)
            #expect(response.headers[.location] == "/reach/scoat.es/@sean/111?decay=0.9")
        }
        #expect(harness.stub.calls == 0)
    }

    @Test func schemeIsOptional() async throws {
        let harness = Harness()
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach?url=scoat.es%2F%40sean%2F111", method: .get)
            #expect(response.headers[.location] == "/reach/scoat.es/@sean/111")
        }
    }

    @Test func popularRedirectKeepsOnlyNonDefaultOptions() async throws {
        let harness = Harness()
        try await harness.test { client in
            let defaults = try await client.execute(
                uri: "/popular?url=https%3A%2F%2Fscoat.es%2F%40sean&limit=10000&sort=boosts",
                method: .get
            )
            #expect(defaults.headers[.location] == "/popular/scoat.es/@sean")
            let custom = try await client.execute(
                uri: "/popular?url=https%3A%2F%2Fscoat.es%2F%40sean&limit=50&sort=date",
                method: .get
            )
            #expect(custom.headers[.location] == "/popular/scoat.es/@sean?sort=date&limit=50")
        }
    }

    @Test func unparseableURLIsNotRedirected() async throws {
        let harness = Harness()
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach?url=localhost%2Fabout", method: .get)
            #expect(response.status == .badRequest)
        }
    }

    @Test func escapedURLsStayInQueryForm() {
        let flipboard = "https://flipboard.com/@cbcnews/toronto-qajtcaoiz/-/a-4tEUvZt0SDygypdU1Br_nw%3Aa%3A107108217-%2F0"
        #expect(Links.pathForm(flipboard) == nil)
        #expect(Links.reach("/reach", url: flipboard).hasPrefix("/reach?url=https%3A%2F%2Fflipboard.com%2F"))
        #expect(Links.pathForm("https://scoat.es/@sean/1?x=1") == nil)
        #expect(Links.pathForm("https://scoat.es//x") == nil)
        #expect(Links.pathForm("http://scoat.es/@sean/1") == nil)
        #expect(Links.pathForm("https://scoat.es/@sean@chaos.social/1") == "scoat.es/@sean@chaos.social/1")
    }

    @Test func headAnswersLikeGetWithoutBody() async throws {
        let harness = Harness()
        harness.stub.state.withLock { $0.statuses["111"] = status("111", by: account("sean", followers: 10)) }
        try await harness.test { client in
            let head = try await client.execute(uri: reachPath, method: .head)
            #expect(head.status == .ok)
            #expect(head.body.readableBytes == 0)
            #expect(head.headers[.contentSecurityPolicy] != nil)
            let index = try await client.execute(uri: "/", method: .head)
            #expect(index.status == .ok)
        }
    }
}

/// Posts read over ActivityPub. The fixtures are trimmed from real responses
/// (flipboard.com and scoat.es, December 2026).
@Suite struct ActivityPubReachTests {
    static let flipboardPage = "https://flipboard.com/@cbcnews/top-stories-01r3k2ttz/-/a-CosOGIKhSeSLuXzgpmcoZA%3Aa%3A107108217-%2F0"
    static let flipboardNote = "https://flipboard.com/users/cbcnews/statuses/CosOGIKhSeSLuXzgpmcoZA:a:107108217"

    static func flipboardHarness(summary: String = "<p>Canadian breaking news and analysis</p>") throws -> Harness {
        let harness = Harness()
        harness.activityPub.add(flipboardPage, page: flipboardNote)
        try harness.activityPub.add(
            flipboardNote,
            json: """
                {"id":"\(flipboardNote)","type":"Note","attributedTo":"https://flipboard.com/users/cbcnews",
                "published":"2026-12-18T03:04:35Z","url":"\(flipboardPage)",
                "content":"<p>Metal detectorist finds man's wedding ring &mdash; 8 years later</p>"}
                """
        )
        try harness.activityPub.add(
            "https://flipboard.com/users/cbcnews",
            json: """
                {"type":"Person","id":"https://flipboard.com/users/cbcnews","preferredUsername":"cbcnews",
                "name":"CBC News","followers":"https://flipboard.com/users/cbcnews/followers",
                "discoverable":true,"indexable":true,"attachment":null,"summary":"\(summary)"}
                """
        )
        try harness.activityPub.add(
            "https://flipboard.com/users/cbcnews/followers",
            json: #"{"type":"OrderedCollection","id":"https://flipboard.com/users/cbcnews/followers","totalItems":70713}"#
        )
        return harness
    }

    static func uri(_ url: String) -> String {
        "/reach?url=" + (url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
    }

    @Test func serverWithoutBoosterListShowsFollowersAsFloor() async throws {
        let harness = try Self.flipboardHarness()
        try await harness.test { client in
            let response = try await client.execute(uri: Self.uri(Self.flipboardPage), method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains("Reach of a post by @cbcnews@flipboard.com"))
            #expect(response.text.contains("At least 70,713 people"))
            #expect(response.text.contains("flipboard.com doesn't say who boosted this post"))
            #expect(response.text.contains("not reported"))
            #expect(response.text.contains("Metal detectorist finds man's wedding ring — 8 years later"))
            #expect(!response.text.contains("How this is estimated"))
        }
        #expect(harness.stub.calls == 0)
        let keys = await harness.store.allKeys().map { "\($0.pk) \($0.sk)" }
        #expect(keys.contains("ACCT#cbcnews@flipboard.com PROFILE"))
    }

    @Test func actorOptOutIsRefused() async throws {
        let harness = try Self.flipboardHarness(summary: "<p>Please, #nobot</p>")
        try await harness.test { client in
            let response = try await client.execute(uri: Self.uri(Self.flipboardPage), method: .get)
            #expect(response.status == .forbidden)
        }
        #expect(!harness.activityPub.fetched.contains("https://flipboard.com/users/cbcnews/followers"))
    }

    @Test func sharesCountIsShownWithoutBoosterList() async throws {
        let harness = Harness()
        let note = "https://example.social/objects/1"
        try harness.activityPub.add(
            note,
            json: """
                {"id":"\(note)","type":"Note","attributedTo":"https://example.social/users/ann",
                "content":"<p>hi</p>","shares":{"type":"Collection","totalItems":3}}
                """
        )
        try harness.activityPub.add(
            "https://example.social/users/ann",
            json: #"{"type":"Person","id":"https://example.social/users/ann","preferredUsername":"ann","followers":{"totalItems":12}}"#
        )
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/example.social/objects/1", method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains("At least 12 people"))
            #expect(response.text.contains("<dt>Boosts</dt><dd>3</dd>"))
        }
    }

    /// A Mastodon post seen through another server's copy: the post is read
    /// from its origin, and the boosters from the origin's API.
    @Test func remoteCopySwitchesToOrigin() async throws {
        let harness = Harness()
        let copy = "https://scoat.es/@alice@other.example/555"
        let origin = "https://other.example/users/alice/statuses/777"
        let note = """
            {"id":"\(origin)","type":"Note","attributedTo":"https://other.example/users/alice",
            "url":"https://other.example/@alice/777","content":"<p>hi</p>",
            "shares":{"type":"Collection","totalItems":1}}
            """
        try harness.activityPub.add(copy, json: note)
        try harness.activityPub.add(origin, json: note)
        let alice = account("alice", followers: 40)
        harness.stub.state.withLock { state in
            state.statuses["777"] = status("777", by: alice, reblogs: 1)
            state.boosters["777"] = Paged(items: [account("bob", followers: 100)], completeness: .complete)
        }
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/scoat.es/@alice@other.example/555", method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains("Reach of a post by @alice@other.example"))
            #expect(response.text.contains("@bob@other.example"))
        }
        #expect(harness.activityPub.fetched == [copy, origin])
        #expect(harness.stub.state.withLock { $0.statusHosts } == ["other.example"])
    }

    @Test func profileURLIsRefused() async throws {
        let harness = Harness()
        try harness.activityPub.add(
            "https://example.social/@ann",
            json: #"{"type":"Person","id":"https://example.social/users/ann","preferredUsername":"ann"}"#
        )
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/example.social/@ann", method: .get)
            #expect(response.status == .badRequest)
            #expect(response.text.contains("a profile, not a post"))
        }
    }

    @Test func pageWithoutActivityPubIsRefused() async throws {
        let harness = Harness()
        harness.activityPub.add("https://example.com/news/1", page: nil)
        try await harness.test { client in
            let response = try await client.execute(uri: "/reach/example.com/news/1", method: .get)
            #expect(response.status == .badRequest)
            #expect(response.text.contains("example.com didn't return a Fediverse post"))
        }
    }
}

@Suite struct ActorTests {
    static let base = "https://mastodometer.via.sc"

    @Test func servesActorAndWebFingerWithKey() async throws {
        let harness = Harness(actor: AppActor(base: Self.base, publicKeyPEM: "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----"))
        try await harness.test { client in
            let actor = try await client.execute(uri: "/actor", method: .get)
            #expect(actor.status == .ok)
            #expect(actor.headers[.contentType] == "application/activity+json")
            let document = try JSONValue.decode(Data(actor.text.utf8))
            #expect(document["id"]?.string == "\(Self.base)/actor")
            #expect(document["publicKey"]?["id"]?.string == "\(Self.base)/actor#main-key")
            #expect(document["publicKey"]?["owner"]?.string == "\(Self.base)/actor")

            let finger = try await client.execute(
                uri: "/.well-known/webfinger?resource=acct:mastodometer@mastodometer.via.sc",
                method: .get
            )
            #expect(finger.status == .ok)
            let links = try JSONValue.decode(Data(finger.text.utf8))["links"]?.list ?? []
            #expect(links.first?["href"]?.string == "\(Self.base)/actor")

            let other = try await client.execute(uri: "/.well-known/webfinger?resource=acct:sean@scoat.es", method: .get)
            #expect(other.status == .notFound)

            let inbox = try await client.execute(uri: "/actor/inbox", method: .post)
            #expect(inbox.status == .accepted)
        }
    }

    @Test func noActorWithoutKey() async throws {
        try await Harness().test { client in
            let response = try await client.execute(uri: "/actor", method: .get)
            #expect(response.status == .notFound)
        }
    }
}

/// The popular-posts page whose posts the visitor's browser fetches.
@Suite struct BrowserPopularTests {
    static func harness(note: String = "", statuses: Int? = 3728) -> Harness {
        let harness = Harness()
        let sean = Account(id: "id-sean", acct: "sean", displayName: "Sean", note: note, followersCount: 786, statusesCount: statuses)
        harness.stub.state.withLock { $0.accounts["sean"] = sean }
        return harness
    }

    @Test func shellCarriesWhatTheScriptNeeds() async throws {
        let harness = Self.harness()
        try await harness.test { client in
            let response = try await client.execute(uri: "/popular/scoat.es/@sean?sort=date", method: .get)
            #expect(response.status == .ok)
            let html = response.text
            #expect(html.contains(#"id="popular-loader""#))
            #expect(html.contains(#"data-host="scoat.es""#))
            #expect(html.contains(#"data-account-id="id-sean""#))
            #expect(html.contains(#"data-expected="3728""#))
            #expect(html.contains(#"data-render="/popular/render""#))
            #expect(html.contains("3,728 posts, boosts and replies"))
            #expect(html.contains(#"<noscript><meta http-equiv="refresh" content="0;url=/popular/scoat.es/@sean?fetch=server&amp;sort=date"></noscript>"#))
        }
        // Only the account lookup; the posts are the browser's to fetch.
        #expect(harness.stub.calls == 1)
    }

    @Test func noBotAccountIsRefusedBeforeTheShell() async throws {
        let harness = Self.harness(note: "<p>#nobot</p>")
        try await harness.test { client in
            let response = try await client.execute(uri: "/popular/scoat.es/@sean", method: .get)
            #expect(response.status == .forbidden)
            #expect(!response.text.contains("popular-loader"))
        }
    }

    static func renderBody(posts: [String], sort: String = "favourites", stopped: String = "complete", examined: Int? = nil) -> ByteBuffer {
        ByteBuffer(string: """
            {"handle":"sean@scoat.es","url":"https://scoat.es/@sean","sort":"\(sort)","limit":10000,"all":false,
            "examined":\(examined ?? posts.count),"stopped":"\(stopped)","posts":[\(posts.joined(separator: ","))]}
            """)
    }

    static func post(_ id: Int, favourites: Int, content: String? = nil) -> String {
        let body = content ?? "<p>post \(id)</p>"
        let encoded = String(decoding: (try? JSONEncoder().encode(body)) ?? Data(), as: UTF8.self)
        return """
            {"id":"\(id)","url":"https://scoat.es/@sean/\(id)","created_at":"2026-12-0\(id)T10:00:00.000Z",
            "content":\(encoded),"spoiler_text":"","sensitive":false,"media_attachments":[],
            "reblogs_count":0,"favourites_count":\(favourites)}
            """
    }

    @Test func rendersAndCleansBrowserPosts() async throws {
        let hostile = #"<p>hi</p><script>alert(1)</script><a href="javascript:alert(2)">bad</a><a href="https://example.com/">good</a>"#
        let body = Self.renderBody(
            posts: [Self.post(1, favourites: 2), Self.post(2, favourites: 9, content: hostile), Self.post(3, favourites: 5)],
            stopped: "rateLimit",
            examined: 40
        )
        try await Harness().test { client in
            let response = try await client.execute(
                uri: "/popular/render",
                method: .post,
                headers: [.contentType: "application/json"],
                body: body
            )
            #expect(response.status == .ok)
            let html = response.text
            #expect(!html.contains("<script>alert"))
            #expect(!html.contains("javascript:"))
            #expect(html.contains(#"<a href="https://example.com/" rel="nofollow noopener">good</a>"#))
            #expect(html.contains("Stopped after 40 posts to stay well inside scoat.es's rate limit"))
            #expect(html.contains(#"href="/popular/scoat.es/@sean?sort=date" data-popular"#))
            #expect(!html.contains("fetch=server"))
            let order = ["post 3", "post 1"].compactMap { html.range(of: $0)?.lowerBound }
            #expect(order.count == 2 && order[0] < order[1])
            #expect(html.range(of: "good")!.lowerBound < html.range(of: "post 3")!.lowerBound)
        }
    }

    @Test func renderTakesOnlyJSON() async throws {
        try await Harness().test { client in
            let response = try await client.execute(
                uri: "/popular/render",
                method: .post,
                headers: [.contentType: "application/x-www-form-urlencoded"],
                body: ByteBuffer(string: "posts=[]")
            )
            #expect(response.status == .unsupportedMediaType)
        }
    }

    @Test func renderRefusesTooManyPosts() async throws {
        let posts = (1...(PopularRenderRequest.maxPosts + 1)).map { Self.post($0 % 9 + 1, favourites: $0) }
        try await Harness().test { client in
            let response = try await client.execute(
                uri: "/popular/render",
                method: .post,
                headers: [.contentType: "application/json"],
                body: Self.renderBody(posts: posts)
            )
            #expect(response.status == .badRequest)
        }
    }
}
