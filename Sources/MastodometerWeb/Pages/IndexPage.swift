import Elementary
import MastodometerCore

struct ReachForm: HTML, Sendable {
    let action: String
    var url = ""
    var parameters = ReachParameters.default

    var body: some HTML {
        form(.action(action), .method(.get)) {
            h2 { "Reach of a post" }
            label(.for("reach-url")) { "Post URL" }
            input(
                .type(.url),
                .id("reach-url"),
                .name("url"),
                .value(url),
                .placeholder("https://mastodon.social/@Gargron/110000000000000000"),
                .required
            )
            label(.for("overlap")) { "Audience overlap (0 to 1)" }
            input(.type(.number), .id("overlap"), .name("overlap"), .value(String(parameters.overlap)), .min(0), .max(1), .step(0.05))
            label(.for("decay")) { "Per-boost decay (0 to 1)" }
            input(.type(.number), .id("decay"), .name("decay"), .value(String(parameters.decayRate)), .min(0), .max(1), .step(0.01))
            button(.type(.submit)) { "Estimate reach" }
        }
    }
}

struct QuotesForm: HTML, Sendable {
    let action: String
    var url = ""
    var limit = 100
    var maxLimit = 200
    var showAll = false

    var body: some HTML {
        form(.action(action), .method(.get)) {
            h2 { "Posts with quotes" }
            label(.for("quotes-url")) { "Profile URL" }
            input(.type(.url), .id("quotes-url"), .name("url"), .value(url), .placeholder("https://scoat.es/@sean"), .required)
            label(.for("limit")) { "Recent posts to examine (1 to \(maxLimit))" }
            input(.type(.number), .id("limit"), .name("limit"), .value(String(limit)), .min(1), .max(maxLimit), .step(1))
            label {
                if showAll {
                    input(.type(.checkbox), .name("all"), .value("1"), .checked)
                } else {
                    input(.type(.checkbox), .name("all"), .value("1"))
                }
                " Also list posts with no quotes"
            }
            button(.type(.submit)) { "Find quotes" }
        }
    }
}

struct IndexPage: HTML, Sendable {
    let paths: Paths
    let maxQuotes: Int

    var body: some HTML {
        Layout(title: "Mastodometer", paths: paths, noindex: false) {
            p { "Estimate how far a Mastodon post travelled, or find which of an account's posts were quoted." }
            ReachForm(action: paths.reach)
            QuotesForm(action: paths.quotes, maxLimit: maxQuotes)
        }
    }
}
