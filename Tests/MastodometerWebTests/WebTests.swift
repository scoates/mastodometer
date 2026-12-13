import Configuration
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

func account(_ acct: String, followers: Int, note: String = "", noindex: Bool? = nil, indexable: Bool? = nil) -> Account {
    Account(id: "id-\(acct)", acct: acct, note: note, followersCount: followers, noindex: noindex, indexable: indexable)
}

func status(_ id: String, by author: Account, reblogs: Int = 0, quotes: Int? = nil, content: String = "<p>hello</p>") -> Status {
    Status(
        id: id,
        url: "https://scoat.es/@\(author.acct)/\(id)",
        createdAt: "2025-10-21T15:50:12.000Z",
        content: content,
        reblogsCount: reblogs,
        quotesCount: quotes,
        account: author
    )
}

struct Harness {
    let stub = StubMastodon()
    let store = MemoryStore()
    let config: AppConfig

    init(config: AppConfig = AppConfig(rateSalt: "test")) {
        self.config = config
    }

    func test(_ body: @Sendable (any TestClientProtocol) async throws -> Void) async throws {
        var logger = Logger(label: "test")
        logger.logLevel = .debug
        let app = Mastodometer(api: stub, store: store, config: config, logger: logger)
        let responder: ContextAdapter<LocalRequestContext> = AppRouter.responder(app: app) { $0.clientAddress }
        let application = Application(responder: responder, logger: logger)
        try await application.test(.router, body)
    }
}

extension TestResponse {
    var text: String { String(buffer: body) }
}

let postURL = "https://scoat.es/@sean/111"
let reachPath = "/reach?url=\(postURL)"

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
            #expect(html.contains("Post by @sean@scoat.es"))
            #expect(html.contains("@alice@scoat.es"))
            #expect(html.contains("@bob@other.example"))
            #expect(!html.contains("carol"))
            #expect(html.contains("Boosters excluded (opted out)"))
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
        let cached = try #require(await harness.store.get(ResultCache.reachKey(StatusReference(host: "scoat.es", statusID: "111"))))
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
            quotesCount: nil,
            authorHandle: "sean@scoat.es",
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
            #expect(response.text.contains("has asked not to be processed"))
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
            let second = try await client.execute(uri: reachPath + "&overlap=0.1", method: .get)
            #expect(second.text.contains("Fetched earlier and cached."))
            #expect(second.text.contains("Overlap 0.1"))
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
                let response = try await client.execute(uri: "/reach?url=https://scoat.es/@sean/\(id)", method: .get)
                #expect(response.status == .ok)
            }
            let limited = try await client.execute(uri: "/reach?url=https://scoat.es/@sean/3", method: .get)
            #expect(limited.status == .tooManyRequests)
            #expect(limited.headers[.retryAfter] == "600")
            // Cached results don't count against the fresh limit.
            let cached = try await client.execute(uri: "/reach?url=https://scoat.es/@sean/1", method: .get)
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
    }
}

@Suite struct QuotesRouteTests {
    @Test func listsQuotedPosts() async throws {
        let harness = Harness()
        let sean = account("sean", followers: 10)
        harness.stub.state.withLock { state in
            state.accounts["sean"] = sean
            state.accountStatuses[sean.id] = [
                status("3", by: sean, quotes: 2, content: "<p>quoted twice</p>"),
                status("2", by: sean, quotes: 0, content: "<p>never quoted</p>"),
                status("1", by: sean, quotes: 1, content: "<p>first<br>line two</p>"),
            ]
        }
        try await harness.test { client in
            let response = try await client.execute(uri: "/quotes?url=https://scoat.es/@sean", method: .get)
            #expect(response.status == .ok)
            let html = response.text
            #expect(html.contains("3 posts examined, 2 with quotes."))
            #expect(html.contains("https://scoat.es/@sean/3/quotes"))
            #expect(html.contains("first<br>line two"))
            #expect(!html.contains("never quoted"))

            let all = try await client.execute(uri: "/quotes?url=https://scoat.es/@sean&all=1&limit=2", method: .get)
            #expect(all.text.contains("2 posts examined, 1 with quotes."))
            #expect(all.text.contains("never quoted"))
        }
        #expect(harness.stub.calls == 2)
    }

    @Test func reportsInstancesWithoutQuoteCounts() async throws {
        let harness = Harness()
        let sean = account("sean", followers: 10)
        harness.stub.state.withLock { state in
            state.accounts["sean"] = sean
            state.accountStatuses[sean.id] = [status("1", by: sean, quotes: nil)]
        }
        try await harness.test { client in
            let response = try await client.execute(uri: "/quotes?url=https://scoat.es/@sean", method: .get)
            #expect(response.status == .badGateway)
            #expect(response.text.contains("older than Mastodon 4.5"))
        }
    }

    @Test func storageOnlyOptOutIsShownButNotArchived() async throws {
        let harness = Harness()
        let sean = account("sean", followers: 10, indexable: false)
        harness.stub.state.withLock { state in
            state.accounts["sean"] = sean
            state.accountStatuses[sean.id] = [status("1", by: sean, quotes: 1)]
        }
        try await harness.test { client in
            let response = try await client.execute(uri: "/quotes?url=https://scoat.es/@sean", method: .get)
            #expect(response.status == .ok)
        }
        let archived = await harness.store.allKeys().filter { $0.pk.hasPrefix("ACCT#") || $0.pk.hasPrefix("STATUS#") }
        #expect(archived.isEmpty)
    }

    @Test func noindexAccountIsRefused() async throws {
        let harness = Harness()
        harness.stub.state.withLock { $0.accounts["sean"] = account("sean", followers: 10, noindex: true) }
        try await harness.test { client in
            let response = try await client.execute(uri: "/quotes?url=https://scoat.es/@sean", method: .get)
            #expect(response.status == .forbidden)
        }
        #expect(harness.stub.calls == 1)
    }
}

@Suite struct PageTests {
    @Test func indexHasBothForms() async throws {
        try await Harness().test { client in
            let response = try await client.execute(uri: "/", method: .get)
            #expect(response.status == .ok)
            #expect(response.text.contains(#"action="/reach""#))
            #expect(response.text.contains(#"action="/quotes""#))
        }
    }

    @Test func robotsDisallowsResultPages() async throws {
        try await Harness().test { client in
            let response = try await client.execute(uri: "/robots.txt", method: .get)
            #expect(response.text == "User-agent: *\nDisallow: /reach\nDisallow: /quotes\n")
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
            "CACHE_TTL_QUOTES": "62",
            "LIMITS_DEADLINE": "9",
            "LIMITS_UPSTREAM_TIMEOUT": "3",
            "LIMITS_BOOSTERS_PAGES": "2",
            "LIMITS_QUOTES_MAX": "120",
            "RATE_FRESH_PER_WINDOW": "5",
            "RATE_TOTAL_PER_WINDOW": "50",
            "RATE_WINDOW": "300",
            "RATE_SALT": "salty",
        ])
        let config = AppConfig(reader: ConfigReader(provider: provider))
        #expect(config.tableName == "mastodometer-Table")
        #expect(config.reachCacheTTL == 61)
        #expect(config.quotesCacheTTL == 62)
        #expect(config.deadlineSeconds == 9)
        #expect(config.upstreamTimeoutSeconds == 3)
        #expect(config.boosterPages == 2)
        #expect(config.quotesMax == 120)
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
