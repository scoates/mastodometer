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
            details(attributes: Options.attributes(open: options.sort != .boosts || options.limit != PopularOptions.defaultLimit(max: maxLimit))) {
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
            if examined.isEmpty {
                p { "@\(snapshot.handle) has no public posts to look at." }
            } else {
                nav(.class("sort"), .custom(name: "aria-label", value: "Sort")) {
                    span(.class("muted")) { "Sort by " }
                    for sort in PopularSort.allCases {
                        let target = href(PopularOptions(sort: sort, limit: options.limit, showAll: options.showAll))
                        if sort == options.sort {
                            a(.href(target), .custom(name: "aria-current", value: "page")) { sort.label }
                        } else {
                            a(.href(target)) { sort.label }
                        }
                    }
                }
                ol(.class("post-list")) {
                    for post in listed {
                        li { PopularPostView(post: post, reachPath: paths.reach) }
                    }
                }
                if listed.count < sorted.count {
                    let all = href(PopularOptions(sort: options.sort, limit: options.limit, showAll: true))
                    p { a(.href(all)) { "Show all \(Format.number(sorted.count)) posts" } }
                }
            }
            OptOutNotes(handle: snapshot.handle, allowsStorage: snapshot.allowsStorage, storageReasons: snapshot.storageReasons)
            p(.class("meta")) { cached ? "Fetched earlier and cached." : "Fetched just now." }
            PopularForm(action: paths.popular, heading: "Look up another account", url: url, options: options, maxLimit: maxLimit)
        }
    }

    func href(_ target: PopularOptions) -> String {
        Links.popular(paths.popular, url: url, options: target, defaultLimit: PopularOptions.defaultLimit(max: maxLimit))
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
