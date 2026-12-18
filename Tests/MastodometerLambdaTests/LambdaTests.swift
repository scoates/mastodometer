import AWSLambdaEvents
import HummingbirdLambda
import HummingbirdLambdaTesting
import Logging
import Testing
@testable import MastodometerCore
@testable import MastodometerWeb

/// A server that answers every ActivityPub fetch with 401, so lookups use
/// the Mastodon API.
struct NoActivityPub: ActivityPubAPI {
    func fetch(_ url: String, deadline: Deadline) async throws(MastodonError) -> APFetched {
        throw .httpStatus(401)
    }
}

struct OnePost: MastodonAPI {
    let post = Status(
        id: "111",
        url: "https://scoat.es/@sean/111",
        createdAt: "2025-10-21T15:50:12.000Z",
        content: "<p>hello</p>",
        account: Account(id: "1", acct: "sean", followersCount: 786)
    )

    func status(host: String, id: String, deadline: Deadline) async throws(MastodonError) -> Status {
        post
    }

    func rebloggedBy(host: String, statusID: String, maxPages: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Account> {
        Paged(items: [], completeness: .complete)
    }

    func lookupAccount(host: String, acct: String, deadline: Deadline) async throws(MastodonError) -> Account {
        throw .notFound
    }

    func accountStatuses(host: String, accountID: String, limit: Int, deadline: Deadline) async throws(MastodonError) -> Paged<Status> {
        throw .notFound
    }
}

@Suite struct LambdaTests {
    /// Same wiring as Sources/MastodometerLambda/main.swift, with a stub API and
    /// in-memory store.
    @Test func servesPagesAndRateLimitsBySourceIP() async throws {
        let store = MemoryStore()
        let app = Mastodometer(api: OnePost(), activityPub: NoActivityPub(), actor: nil, store: store, config: AppConfig(rateSalt: "test"), logger: Logger(label: "test"))
        let responder: ContextAdapter<BasicLambdaRequestContext<APIGatewayV2Request>> = AppRouter.responder(app: app) {
            $0.event.context.http.sourceIp
        }
        let lambda = APIGatewayV2LambdaFunction(responder: responder)
        try await lambda.test { client in
            try await client.execute(uri: "/", method: .get) { index in
                #expect(index.statusCode == .ok)
                #expect(index.body?.contains(#"action="/reach""#) == true)
            }
            try await client.execute(uri: "/reach/scoat.es/@sean/111", method: .get) { reach in
                #expect(reach.statusCode == .ok)
                #expect(reach.body?.contains("Reach of a post by @sean@scoat.es") == true)
            }
        }
        // HummingbirdLambdaTesting's synthetic events come from 91.64.117.86.
        let expected = app.limiter.clientID("91.64.117.86")
        let rateKeys = await store.allKeys().map(\.pk).filter { $0.hasPrefix("RATE#") }
        #expect(!rateKeys.isEmpty)
        #expect(rateKeys.allSatisfy { $0.hasPrefix("RATE#\(expected)#") })
    }
}
