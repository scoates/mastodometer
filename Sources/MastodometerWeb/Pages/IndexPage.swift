import Elementary
import MastodometerCore

struct ReachForm: HTML, Sendable {
    let action: String
    var heading = "Estimate a post's reach"
    var url = ""
    var parameters = ReachParameters.default

    var body: some HTML {
        form(.action(action), .method(.get), .class("reach-form")) {
            h2 { heading }
            div(.class("field")) {
                label(.for("reach-url")) { "Post URL" }
                input(
                    .type(.text),
                    .custom(name: "inputmode", value: "url"),
                    .custom(name: "autocapitalize", value: "off"),
                    .custom(name: "spellcheck", value: "false"),
                    .id("reach-url"),
                    .name("url"),
                    .value(url),
                    .placeholder("https://scoat.es/@sean/117560590615911138"),
                    .required
                )
            }
            details(attributes: Options.attributes(open: parameters != .default)) {
                summary { "Options" }
                div(.class("field-row")) {
                    div(.class("field")) {
                        label(.for("overlap")) { "Audience overlap" }
                        input(
                            .type(.number),
                            .id("overlap"),
                            .name("overlap"),
                            .value(String(parameters.overlap)),
                            .min(0),
                            .max(1),
                            .step(0.05),
                            .custom(name: "aria-describedby", value: "overlap-hint")
                        )
                        p(.class("hint"), .id("overlap-hint")) { "0 to 1. The share of a booster's followers who already saw the post." }
                    }
                    div(.class("field")) {
                        label(.for("decay")) { "Per-boost decay" }
                        input(
                            .type(.number),
                            .id("decay"),
                            .name("decay"),
                            .value(String(parameters.decayRate)),
                            .min(0),
                            .max(1),
                            .step(0.01),
                            .custom(name: "aria-describedby", value: "decay-hint")
                        )
                        p(.class("hint"), .id("decay-hint")) { "0 to 1. Each later booster counts this much less than the one before." }
                    }
                }
            }
            button(.type(.submit)) { "Estimate reach" }
        }
    }
}

/// Attributes for a form's collapsible options section.
enum Options {
    static func attributes(open: Bool) -> [HTMLAttribute<HTMLTag.details>] {
        open ? [.class("options"), .custom(name: "open", value: "")] : [.class("options")]
    }
}

struct IndexPage: HTML, Sendable {
    let paths: Paths
    let maxPopular: Int

    var body: some HTML {
        Layout(title: "Mastodometer", paths: paths, noindex: false) {
            p(.class("lede")) {
                "Estimate how many people saw a Fediverse post, or find an account's most favourited and boosted recent posts."
            }
            ReachForm(action: paths.reach)
            PopularForm(
                action: paths.popular,
                options: PopularOptions(sort: .boosts, limit: maxPopular, showAll: false),
                maxLimit: maxPopular,
                defaultLimit: maxPopular
            )
        }
    }
}
