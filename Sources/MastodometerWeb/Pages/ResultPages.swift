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
                p(.class("notice")) { "The server was slow to answer, so these results are partial. They aren't cached; try again shortly." }
        }
    }
}

/// The post's author, text and date, as plain text. Links, mentions and
/// attachments aren't rendered; the content warning, if any, folds the text away.
struct PostView: HTML, Sendable {
    let snapshot: ReachSnapshot

    var body: some HTML {
        article(.class("post")) {
            p(.class("post-author")) {
                if !snapshot.authorDisplayName.isEmpty {
                    span(.class("name")) { snapshot.authorDisplayName }
                    " "
                }
                span(.class("handle")) { "@\(snapshot.authorHandle)" }
            }
            if snapshot.spoilerText.isEmpty {
                PostText(content: snapshot.body)
            } else {
                details {
                    summary { "Content warning: \(snapshot.spoilerText)" }
                    PostText(content: snapshot.body)
                }
            }
            AttachmentList(media: snapshot.media, sensitive: snapshot.sensitive)
            p(.class("post-meta")) {
                "Posted "
                time(.custom(name: "datetime", value: snapshot.statusCreatedAt)) { Format.timestamp(snapshot.statusCreatedAt) }
                if let statusURL = snapshot.statusURL {
                    " · "
                    a(.href(statusURL)) { "View the original post" }
                }
            }
        }
    }
}

/// Each attachment's kind and alt text, a link to the file, and its preview
/// image folded inside `<details>`. The image is lazy, so browsers don't fetch it
/// from the media host until the visitor opens it.
struct AttachmentList: HTML, Sendable {
    let media: [MediaAttachment]
    let sensitive: Bool

    var body: some HTML {
        if !media.isEmpty {
            ul(.class("attachments")) {
                for item in media {
                    li {
                        span(.class("kind")) { Self.label(item.kind) }
                        if item.description.isEmpty {
                            span(.class("muted")) { " (no description)" }
                        } else {
                            ": \(item.description)"
                        }
                        if let url = item.url {
                            " · "
                            a(.href(url)) { "Open" }
                        }
                        if let preview = item.previewURL {
                            details(.class("media")) {
                                summary { sensitive ? "Load preview (marked sensitive)" : "Load preview" }
                                img(.src(preview), .alt(item.description), .custom(name: "loading", value: "lazy"))
                            }
                        }
                    }
                }
            }
        }
    }

    static func label(_ kind: MediaAttachment.Kind) -> String {
        switch kind {
            case .image:
                "Image"
            case .gifv:
                "GIF"
            case .video:
                "Video"
            case .audio:
                "Audio"
            case .unknown:
                "Attachment"
        }
    }
}

/// A post body as paragraphs, with `<br>` between lines and its https links.
struct PostText: HTML, Sendable {
    let content: PostBody

    var body: some HTML {
        if content.isEmpty {
            p(.class("empty")) { "(no text)" }
        } else {
            for paragraph in content.paragraphs {
                p {
                    for (index, line) in paragraph.enumerated() {
                        if index > 0 {
                            br()
                        }
                        for inline in line {
                            switch inline {
                                case .text(let text):
                                    text
                                case .link(let text, let href):
                                    a(.href(href), .custom(name: "rel", value: "nofollow noopener")) { text }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// What a lookup stored, and why anything was left out. Most opt-out
/// signals are settings that don't show on a profile, so they're named here.
struct OptOutNotes: HTML, Sendable {
    let handle: String
    let allowsStorage: Bool
    /// Nil for snapshots cached before reasons were recorded.
    let storageReasons: [OptOut.StorageReason]?
    var excludedBoosters = 0
    var unstoredBoosters = 0

    var body: some HTML {
        section(.class("opt-outs")) {
            h2 { "Opt-outs" }
            ul {
                li {
                    if allowsStorage {
                        "@\(handle) has no opt-out settings, so their follower count and post counts are kept."
                    } else if let storageReasons, !storageReasons.isEmpty {
                        "@\(handle) is shown here but not stored, because "
                        Self.settings(storageReasons)
                        storageReasons.count == 1 ? " is off." : " are off."
                        if storageReasons.contains(.noindex) {
                            " Some servers turn the first one off for everyone by default."
                        }
                    } else {
                        "@\(handle) is shown here but not stored, because they turned off search indexing or discovery."
                    }
                }
                if excludedBoosters > 0 {
                    li {
                        "\(Self.boosters(excludedBoosters)) left out of the estimate, because they have #nobot or #nobots in their bio or a profile field."
                    }
                }
                if unstoredBoosters > 0 {
                    li {
                        "\(Self.boosters(unstoredBoosters)) counted but not stored, because they turned off search indexing or discovery."
                    }
                }
            }
        }
    }

    static func boosters(_ count: Int) -> String {
        count == 1 ? "1 booster was" : "\(Format.number(count)) boosters were"
    }

    /// The settings' labels as Mastodon shows them, joined into a phrase.
    static func settings(_ reasons: [OptOut.StorageReason]) -> String {
        let labels = reasons.map { reason in
            switch reason {
                case .noindex:
                    "“Include profile page in search engines”"
                case .notIndexable:
                    "“Include public posts in search results”"
                case .notDiscoverable:
                    "“Feature me in discovery experiences”"
            }
        }
        guard labels.count > 1, let last = labels.last else {
            return labels.first ?? ""
        }
        return labels.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// A count, or a muted note when the server doesn't give it.
struct CountText: HTML, Sendable {
    let count: Int?
    let missing: String

    var body: some HTML {
        if let count {
            Format.number(count)
        } else {
            span(.class("muted")) { missing }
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
            h1 { "Reach of a post by @\(snapshot.authorHandle)" }
            PostView(snapshot: snapshot)
            CompletenessNotice(
                completeness: snapshot.completeness,
                cappedText: "Only the first \(Format.number(snapshot.boosters.count + snapshot.excludedBoosters)) boosters were read."
            )
            section(.class("result")) {
                if snapshot.listsBoosters {
                    p(.class("result-label")) { "Estimated reach" }
                    p(.class("result-value")) { "\(Format.number(estimate.estimated)) people" }
                    p(.class("result-detail")) {
                        "At most \(Format.number(estimate.naiveUpperBound)) if none of these accounts share any followers."
                    }
                } else {
                    p(.class("result-label")) { "Reach" }
                    if let followers = snapshot.authorFollowers {
                        p(.class("result-value")) { "At least \(Format.number(followers)) people" }
                    } else {
                        p(.class("result-value")) { "Unknown" }
                    }
                    p(.class("result-detail")) {
                        "\(snapshot.host) doesn't say who boosted this post, so only the author's followers are counted."
                    }
                }
            }
            dl(.class("stats")) {
                div {
                    dt { "Author followers" }
                    dd { CountText(count: snapshot.authorFollowers, missing: "hidden") }
                }
                div {
                    dt { "Boosts" }
                    dd { CountText(count: snapshot.reblogsCount, missing: "not reported") }
                }
                if snapshot.listsBoosters {
                    div {
                        dt { "Boosters counted" }
                        dd { Format.number(snapshot.boosters.count) }
                    }
                }
                if snapshot.excludedBoosters > 0 {
                    div {
                        dt { "Boosters left out (#nobot)" }
                        dd { Format.number(snapshot.excludedBoosters) }
                    }
                }
                div {
                    dt { "Quotes" }
                    dd {
                        if let quotesCount = snapshot.quotesCount {
                            if quotesCount > 0, let statusURL = snapshot.statusURL {
                                a(.href("\(statusURL)/quotes")) { Format.number(quotesCount) }
                            } else {
                                Format.number(quotesCount)
                            }
                        } else {
                            span(.class("muted")) { "not reported" }
                        }
                    }
                }
            }
            if !estimate.topBoosters.isEmpty {
                h2 { "Top boosters by followers" }
                table(.class("boosters")) {
                    thead {
                        tr {
                            th { "Account" }
                            th(.class("num")) { "Followers" }
                        }
                    }
                    tbody {
                        for booster in estimate.topBoosters {
                            tr {
                                td { "@\(booster.handle)" }
                                td(.class("num")) { Format.number(booster.followersCount) }
                            }
                        }
                    }
                }
            }
            OptOutNotes(
                handle: snapshot.authorHandle,
                allowsStorage: snapshot.authorAllowsStorage,
                storageReasons: snapshot.authorStorageReasons,
                excludedBoosters: snapshot.excludedBoosters,
                unstoredBoosters: snapshot.boosters.filter { !$0.allowsStorage }.count
            )
            if snapshot.listsBoosters {
                details(.class("explainer")) {
                    summary { "How this is estimated" }
                    p {
                        "The estimate starts with the author's followers and adds each counted booster's followers, discounted twice. "
                        "Overlap (\(parameters.overlap)) is the share of a booster's followers assumed to have seen the post already. "
                        "Decay (\(parameters.decayRate)) multiplies each later booster's contribution again, in the order the server lists them. "
                        "Quotes, replies and boosts of boosts aren't counted."
                    }
                }
            }
            p(.class("meta")) {
                cached ? "Fetched earlier and cached." : "Fetched just now."
            }
            ReachForm(action: paths.reach, heading: "Adjust or look up another post", url: url, parameters: parameters)
        }
    }
}

struct ErrorPage: HTML, Sendable {
    let paths: Paths
    let error: AppError
    /// The URL the visitor entered, offered back in the form for correction.
    var url: String?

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
            case .authorMismatch(let user, _, _):
                "That post isn't by @\(user)"
            case .timedOut:
                "The server took too long"
            case .upstream:
                "The server had a problem"
        }
    }

    var message: String {
        switch error {
            case .badInput(let detail):
                detail
            case .optedOut(let handle, .noBotTag(nil)):
                "@\(handle) has #nobot or #nobots in their bio, asking tools like this one to leave them alone. Their posts aren't looked up, and anything stored about them earlier has been deleted."
            case .optedOut(let handle, .noBotTag(let field?)):
                "@\(handle) has #nobot or #nobots in their “\(field)” profile field, asking tools like this one to leave them alone. Their posts aren't looked up, and anything stored about them earlier has been deleted."
            case .rateLimited:
                "Too many lookups from your address. Wait a few minutes and try again."
            case .notFound:
                "The server says that post or account doesn't exist, or isn't public."
            case .authorMismatch(_, let host, let statusID):
                "On \(host), post \(statusID) belongs to a different account. The URL may have been cut off; check that the number matches the post you meant."
            case .timedOut:
                "The server didn't answer in time. Try again shortly."
            case .upstream(let detail):
                detail
        }
    }

    var body: some HTML {
        Layout(title: title, paths: paths) {
            h1 { title }
            p(.class("notice error")) { message }
            if let url, error != .rateLimited {
                ReachForm(action: paths.reach, heading: "Try again", url: url)
            } else {
                p { a(.href(paths.home)) { "Start over" } }
            }
        }
    }
}
