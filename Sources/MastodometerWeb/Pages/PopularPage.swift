import Elementary
import Foundation
import MastodometerCore

enum PopularSort: String, CaseIterable, Sendable {
    case boosts
    case favourites
    case date

    var label: String {
        switch self {
            case .boosts:
                "Boosts"
            case .favourites:
                "Favourites"
            case .date:
                "Newest"
        }
    }

    /// Most first; ties keep the API's newest-first order.
    func sorted(_ posts: [PopularPost]) -> [PopularPost] {
        let key: (PopularPost) -> Int
        switch self {
            case .favourites:
                key = \.favouritesCount
            case .boosts:
                key = \.reblogsCount
            case .date:
                return posts
        }
        return posts.enumerated()
            .sorted { lhs, rhs in
                let (left, right) = (key(lhs.element), key(rhs.element))
                return left != right ? left > right : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

/// The popular page's query options; all applied to the cached snapshot.
struct PopularOptions: Sendable, Equatable {
    static let shortList = 25

    var sort: PopularSort
    var limit: Int
    var showAll: Bool

    /// The number of posts looked at when the request doesn't say.
    static func defaultLimit(max: Int) -> Int {
        min(100, max)
    }
}

enum Query {
    private static let allowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func encode(_ items: [(String, String)]) -> String {
        items
            .map { name, value in
                "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
            }
            .joined(separator: "&")
    }
}

struct PopularForm: HTML, Sendable {
    let action: String
    var heading = "Find an account's popular posts"
    var url = ""
    var options = PopularOptions(sort: .boosts, limit: 100, showAll: false)
    var maxLimit = 200
    /// The limit treated as unchanged when deciding whether the options start
    /// open; nil means `PopularOptions.defaultLimit(max:)`.
    var defaultLimit: Int? = nil

    var body: some HTML {
        form(.action(action), .method(.get), .class("reach-form")) {
            h2 { heading }
            div(.class("field")) {
                label(.for("popular-url")) { "Profile URL" }
                input(
                    .type(.text),
                    .custom(name: "inputmode", value: "url"),
                    .custom(name: "autocapitalize", value: "off"),
                    .custom(name: "spellcheck", value: "false"),
                    .id("popular-url"),
                    .name("url"),
                    .value(url),
                    .placeholder("https://scoat.es/@sean"),
                    .required
                )
            }
            details(attributes: Options.attributes(open: options.sort != .boosts || options.limit != (defaultLimit ?? PopularOptions.defaultLimit(max: maxLimit)))) {
                summary { "Options" }
                div(.class("field-row")) {
                    div(.class("field")) {
                        label(.for("limit")) { "Recent posts to look at" }
                        input(
                            .type(.number),
                            .id("limit"),
                            .name("limit"),
                            .value(String(options.limit)),
                            .min(1),
                            .max(maxLimit),
                            .step(1),
                            .custom(name: "aria-describedby", value: "limit-hint")
                        )
                        p(.class("hint"), .id("limit-hint")) { "1 to \(maxLimit). Boosts of other people's posts aren't included." }
                    }
                    div(.class("field")) {
                        label(.for("sort")) { "Sort by" }
                        select(.id("sort"), .name("sort")) {
                            for sort in PopularSort.allCases {
                                if sort == options.sort {
                                    option(.value(sort.rawValue), .selected) { sort.label }
                                } else {
                                    option(.value(sort.rawValue)) { sort.label }
                                }
                            }
                        }
                    }
                }
            }
            button(.type(.submit)) { "Find popular posts" }
        }
    }
}

/// Builds a popular-posts page's own links: sort, "show all", and the
/// options form's target.
struct PopularLinks: Sendable {
    let base: String
    let url: String
    /// The limit left out of links.
    let defaultLimit: Int
    /// Keeps links on the server-fetched page, for visitors without JavaScript.
    let serverFetch: Bool

    func href(_ options: PopularOptions) -> String {
        Links.popular(base, url: url, options: options, defaultLimit: defaultLimit, serverFetch: serverFetch)
    }
}

/// The sort links, the listed posts and the "show all" link. Rendered into
/// the server-fetched page, and on its own for posts the visitor's browser
/// fetched. Links carry `data-popular` so the browser's script can re-sort
/// in place.
struct PopularResults: HTML, Sendable {
    let handle: String
    /// Already sorted and cut to what's shown.
    let listed: [PopularPost]
    /// How many posts were looked at.
    let examinedCount: Int
    let options: PopularOptions
    let links: PopularLinks
    let reachPath: String

    var body: some HTML {
        if examinedCount == 0 {
            p { "@\(handle) has no public posts to look at." }
        } else {
            nav(.class("sort"), .custom(name: "aria-label", value: "Sort")) {
                span(.class("muted")) { "Sort by " }
                for sort in PopularSort.allCases {
                    let target = links.href(PopularOptions(sort: sort, limit: options.limit, showAll: options.showAll))
                    if sort == options.sort {
                        a(.href(target), .custom(name: "data-popular", value: ""), .custom(name: "aria-current", value: "page")) { sort.label }
                    } else {
                        a(.href(target), .custom(name: "data-popular", value: "")) { sort.label }
                    }
                }
            }
            ol(.class("post-list")) {
                for post in listed {
                    li { PopularPostView(post: post, reachPath: reachPath) }
                }
            }
            if listed.count < examinedCount && !options.showAll {
                let all = links.href(PopularOptions(sort: options.sort, limit: options.limit, showAll: true))
                p { a(.href(all), .custom(name: "data-popular", value: "")) { "Show all \(Format.number(examinedCount)) posts" } }
            }
        }
    }
}

/// What the visitor's browser sends to `/popular/render`.
struct PopularRenderRequest: Decodable, Sendable {
    static let maxBytes = 3 * 1024 * 1024
    static let maxPosts = 500

    let handle: String
    /// The profile URL, for the page's links.
    let url: String
    let sort: String
    let limit: Int
    let all: Bool
    /// How many posts the browser looked at.
    let examined: Int
    /// Why the browser stopped paging; see `Popular.collect` in `AppScript`.
    let stopped: String
    let posts: [BrowserPost]
}

/// The browser-fetched list: a notice if paging stopped early, then the results.
struct PopularFragment: HTML, Sendable {
    let host: String
    let stopped: String
    let results: PopularResults

    var body: some HTML {
        switch stopped {
            case "rateLimit":
                p(.class("notice")) {
                    "Stopped after \(Format.number(results.examinedCount)) posts to stay well inside \(host)'s rate limit for your connection. Wait a few minutes and reload for more."
                }
            case "stopped":
                p(.class("notice")) { "Stopped after \(Format.number(results.examinedCount)) posts, as you asked." }
            case "error":
                p(.class("notice")) {
                    "\(host) stopped answering after \(Format.number(results.examinedCount)) posts, so these results are partial."
                }
            default:
                EmptyHTML()
        }
        results
        if results.options.showAll && results.listed.count < results.examinedCount {
            p(.class("meta")) {
                "Showing the top \(Format.number(results.listed.count)) of \(Format.number(results.examinedCount)) posts."
            }
        }
    }
}

/// Popular posts fetched by the server, for visitors without JavaScript.
struct PopularPage: HTML, Sendable {
    let paths: Paths
    let url: String
    let snapshot: PopularSnapshot
    let options: PopularOptions
    let maxLimit: Int
    let cached: Bool

    var body: some HTML {
        let examined = Array(snapshot.posts.prefix(options.limit))
        let sorted = options.sort.sorted(examined)
        let listed = options.showAll ? sorted : Array(sorted.prefix(PopularOptions.shortList))
        let links = PopularLinks(
            base: paths.popular,
            url: url,
            defaultLimit: PopularOptions.defaultLimit(max: maxLimit),
            serverFetch: true
        )
        Layout(title: "Popular posts by @\(snapshot.handle)", paths: paths) {
            h1 { "Popular posts by @\(snapshot.handle)" }
            p(.class("meta")) {
                if !snapshot.displayName.isEmpty {
                    "\(snapshot.displayName) · "
                }
                "\(Format.number(snapshot.followersCount)) followers · \(Format.number(examined.count)) recent posts looked at"
            }
            if examined.count < options.limit {
                CompletenessNotice(completeness: snapshot.completeness, cappedText: "")
            }
            PopularResults(
                handle: snapshot.handle,
                listed: listed,
                examinedCount: examined.count,
                options: options,
                links: links,
                reachPath: paths.reach
            )
            OptOutNotes(handle: snapshot.handle, allowsStorage: snapshot.allowsStorage, storageReasons: snapshot.storageReasons)
            p(.class("meta")) { cached ? "Fetched earlier and cached." : "Fetched just now." }
            PopularForm(action: paths.popular, heading: "Look up another account", url: url, options: options, maxLimit: maxLimit)
        }
    }
}

/// The popular-posts page whose posts the visitor's browser fetches from the
/// account's server. `/app.js` pages the server's API, shows progress, and
/// asks `/popular/render` for the list. Without JavaScript, the page moves
/// to the server-fetched version.
struct PopularShell: HTML, Sendable {
    let paths: Paths
    let url: String
    let account: AccountSnapshot
    let options: PopularOptions
    let maxLimit: Int
    let renderPath: String
    let serverFetchURL: String

    var body: some HTML {
        let expected = min(options.limit, account.statusesCount ?? options.limit)
        Layout(title: "Popular posts by @\(account.handle)", paths: paths, refreshTo: serverFetchURL) {
            h1 { "Popular posts by @\(account.handle)" }
            p(.class("meta")) {
                if !account.displayName.isEmpty {
                    "\(account.displayName) · "
                }
                "\(Format.number(account.followersCount)) followers"
                if let statuses = account.statusesCount {
                    " · \(Format.number(statuses)) posts, boosts and replies"
                }
            }
            div(
                .id("popular-loader"),
                .class("loader"),
                .custom(name: "data-host", value: account.host),
                .custom(name: "data-account-id", value: account.accountID),
                .custom(name: "data-handle", value: account.handle),
                .custom(name: "data-url", value: url),
                .custom(name: "data-default-limit", value: String(maxLimit)),
                .custom(name: "data-max", value: String(maxLimit)),
                .custom(name: "data-expected", value: String(expected)),
                .custom(name: "data-render", value: renderPath),
                .custom(name: "data-server-url", value: serverFetchURL)
            ) {
                p(.class("loading-status"), .custom(name: "aria-live", value: "polite")) {
                    "Loading posts by @\(account.handle)…"
                }
                progress(.custom(name: "max", value: String(max(expected, 1))), .custom(name: "value", value: "0")) {}
                button(.type(.button), .class("secondary"), .custom(name: "data-stop", value: "")) { "Stop and show what's loaded" }
            }
            div(.id("popular-results")) {}
            OptOutNotes(handle: account.handle, allowsStorage: account.allowsStorage, storageReasons: account.storageReasons)
            p(.class("meta")) {
                "Posts are fetched by your browser directly from \(account.host), and aren't sent to or stored by this site except to lay out the list you're viewing."
            }
            PopularForm(
                action: paths.popular,
                heading: "Look up another account",
                url: url,
                options: options,
                maxLimit: maxLimit,
                defaultLimit: maxLimit
            )
        }
    }
}

struct PopularPostView: HTML, Sendable {
    let post: PopularPost
    let reachPath: String

    var body: some HTML {
        article(.class("post")) {
            p(.class("counts")) {
                span {
                    strong { Format.number(post.favouritesCount) }
                    post.favouritesCount == 1 ? " favourite" : " favourites"
                }
                span {
                    strong { Format.number(post.reblogsCount) }
                    post.reblogsCount == 1 ? " boost" : " boosts"
                }
            }
            if post.spoilerText.isEmpty {
                PostText(content: post.body)
            } else {
                details {
                    summary { "Content warning: \(post.spoilerText)" }
                    PostText(content: post.body)
                }
            }
            AttachmentList(media: post.media, sensitive: post.sensitive)
            p(.class("post-meta")) {
                time(.custom(name: "datetime", value: post.createdAt)) { Format.timestamp(post.createdAt) }
                if let url = post.url {
                    " · "
                    a(.href(url)) { "View" }
                    " · "
                    a(.href(Links.reach(reachPath, url: url))) { "Estimate reach" }
                }
            }
        }
    }
}
