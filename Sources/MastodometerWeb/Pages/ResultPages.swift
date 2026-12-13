import Elementary
import MastodometerCore

struct CompletenessNotice: HTML, Sendable {
    let completeness: Completeness
    let cappedText: String

    var body: some HTML {
        switch completeness {
            case .complete:
                EmptyHTML()
            case .capped:
                p(.class("notice")) { cappedText }
            case .partial:
                p(.class("notice")) { "The instance was slow to answer, so these results are partial. They aren't cached; try again shortly." }
        }
    }
}

struct ReachPage: HTML, Sendable {
    let paths: Paths
    let url: String
    let snapshot: ReachSnapshot
    let parameters: ReachParameters
    let cached: Bool

    var body: some HTML {
        let estimate = snapshot.estimate(parameters)
        Layout(title: "Reach of a post by @\(snapshot.authorHandle)", paths: paths) {
            h1 { "Post by @\(snapshot.authorHandle)" }
            if let statusURL = snapshot.statusURL {
                p(.class("meta")) {
                    a(.href(statusURL)) { statusURL }
                    " · \(Format.timestamp(snapshot.statusCreatedAt))"
                }
            }
            CompletenessNotice(
                completeness: snapshot.completeness,
                cappedText: "Only the first \(Format.number(snapshot.boosters.count + snapshot.excludedBoosters)) boosters were read."
            )
            table {
                tr {
                    th { "Author followers" }
                    td(.class("num")) { Format.number(snapshot.authorFollowers) }
                }
                tr {
                    th { "Boosts" }
                    td(.class("num")) { Format.number(snapshot.reblogsCount) }
                }
                tr {
                    th { "Boosters counted" }
                    td(.class("num")) { Format.number(snapshot.boosters.count) }
                }
                if snapshot.excludedBoosters > 0 {
                    tr {
                        th { "Boosters excluded (opted out)" }
                        td(.class("num")) { Format.number(snapshot.excludedBoosters) }
                    }
                }
                tr {
                    th { "Naive upper bound" }
                    td(.class("num")) { Format.number(estimate.naiveUpperBound) }
                }
                tr {
                    th { "Estimated reach" }
                    td(.class("num")) {
                        strong { Format.number(estimate.estimated) }
                    }
                }
            }
            if !estimate.topBoosters.isEmpty {
                h2 { "Top boosters by followers" }
                table {
                    for booster in estimate.topBoosters {
                        tr {
                            td(.class("num")) { Format.number(booster.followersCount) }
                            td { "@\(booster.handle)" }
                        }
                    }
                }
            }
            p(.class("meta")) {
                "Overlap \(parameters.overlap), decay \(parameters.decayRate). "
                cached ? "Fetched earlier and cached." : "Fetched just now."
            }
            ReachForm(action: paths.reach, url: url, parameters: parameters)
        }
    }
}

struct QuotesPage: HTML, Sendable {
    static let textLimit = 400

    let paths: Paths
    let url: String
    let snapshot: QuotesSnapshot
    let limit: Int
    let maxLimit: Int
    let showAll: Bool
    let cached: Bool

    var body: some HTML {
        let examined = Array(snapshot.statuses.prefix(limit))
        let quoted = examined.filter { ($0.quotesCount ?? 0) > 0 }
        let listed = showAll ? examined : quoted
        Layout(title: "Quotes of posts by @\(snapshot.handle)", paths: paths) {
            h1 { "@\(snapshot.handle)" }
            if examined.isEmpty {
                p { "@\(snapshot.handle) has no posts to examine." }
            } else {
                p { "\(examined.count) posts examined, \(quoted.count) with quotes." }
                if examined.count < limit {
                    CompletenessNotice(completeness: snapshot.completeness, cappedText: "")
                }
                for status in listed {
                    QuotedStatusView(status: status)
                }
            }
            p(.class("meta")) { cached ? "Fetched earlier and cached." : "Fetched just now." }
            QuotesForm(action: paths.quotes, url: url, limit: limit, maxLimit: maxLimit, showAll: showAll)
        }
    }
}

struct QuotedStatusView: HTML, Sendable {
    let status: QuotedStatus

    var body: some HTML {
        let count = status.quotesCount ?? 0
        div(.class("post")) {
            p(.class("meta")) {
                "\(Format.timestamp(status.createdAt)) · \(Format.number(count)) \(count == 1 ? "quote" : "quotes")"
            }
            if status.text.isEmpty {
                p { em { "(no text)" } }
            } else {
                for paragraph in Self.truncated(status.text).components(separatedBy: "\n\n") {
                    p {
                        let lines = paragraph.components(separatedBy: "\n")
                        for (index, line) in lines.enumerated() {
                            if index > 0 {
                                br()
                            }
                            line
                        }
                    }
                }
            }
            if let url = status.url {
                let target = count > 0 ? "\(url)/quotes" : url
                p { a(.href(target)) { target } }
            }
        }
    }

    /// Port of quotefinder.py's `format_text` truncation.
    static func truncated(_ text: String) -> String {
        guard text.count > QuotesPage.textLimit else {
            return text
        }
        let prefix = text.prefix(QuotesPage.textLimit)
        return String(prefix.reversed().drop(while: \.isWhitespace).reversed()) + "…"
    }
}

struct ErrorPage: HTML, Sendable {
    let paths: Paths
    let error: AppError

    var title: String {
        switch error {
            case .badInput:
                "That doesn't look right"
            case .optedOut:
                "This account has opted out"
            case .rateLimited:
                "Slow down"
            case .notFound:
                "Not found"
            case .timedOut:
                "The instance took too long"
            case .upstream:
                "The instance had a problem"
            case .quotesUnsupported:
                "Quote counts unavailable"
        }
    }

    var message: String {
        switch error {
            case .badInput(let detail):
                detail
            case .optedOut(let handle):
                "@\(handle) has asked not to be processed by tools like this one (a #nobot or #nobots tag, or search indexing turned off), so it won't be looked up."
            case .rateLimited:
                "Too many lookups from your address. Wait a few minutes and try again."
            case .notFound:
                "The instance says that post or account doesn't exist, or isn't public."
            case .timedOut:
                "The instance didn't answer in time. Try again shortly."
            case .upstream(let detail):
                detail
            case .quotesUnsupported(let host):
                "\(host) doesn't report quote counts; it runs a version older than Mastodon 4.5."
        }
    }

    var body: some HTML {
        Layout(title: title, paths: paths) {
            h1 { title }
            p(.class("notice error")) { message }
            p { a(.href(paths.home)) { "Start over" } }
        }
    }
}
