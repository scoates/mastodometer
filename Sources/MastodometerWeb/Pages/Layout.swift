import Elementary

/// Form actions, filled in from the controller's `$Routing`.
public struct Paths: Sendable {
    let home: String
    let reach: String
    let quotes: String
}

struct Layout<Content: HTML & Sendable>: HTMLDocument, Sendable {
    let title: String
    let paths: Paths
    /// Result and error pages show other people's data and stay out of search engines.
    let noindex: Bool
    let content: Content

    init(title: String, paths: Paths, noindex: Bool = true, @HTMLBuilder content: () -> Content) {
        self.title = title
        self.paths = paths
        self.noindex = noindex
        self.content = content()
    }

    var lang: String { "en-CA" }

    var head: some HTML {
        meta(.name(.viewport), .content("width=device-width, initial-scale=1"))
        if noindex {
            meta(.name("robots"), .content("noindex"))
        }
        style { Stylesheet.css }
    }

    var body: some HTML {
        header {
            a(.href(paths.home), .class("brand")) { "Mastodometer" }
        }
        main {
            content
        }
        footer {
            p {
                "Accounts that tag their profile #nobot or #nobots, or turn off search indexing, are not looked up. "
                "Accounts that turn off discovery or indexing aren't stored."
            }
        }
    }
}

enum Stylesheet {
    static let css = """
        body { font-family: system-ui, sans-serif; max-width: 46rem; margin: 0 auto; padding: 1rem; line-height: 1.5; }
        header { margin-bottom: 1.5rem; }
        .brand { font-weight: bold; font-size: 1.25rem; text-decoration: none; }
        form { margin-bottom: 2rem; padding: 1rem; border: 1px solid #8884; border-radius: 0.5rem; }
        label { display: block; margin-top: 0.5rem; }
        input[type=url] { width: 100%; box-sizing: border-box; }
        button { margin-top: 0.75rem; }
        table { border-collapse: collapse; }
        td, th { padding: 0.2rem 0.75rem 0.2rem 0; text-align: left; }
        td.num, th.num { text-align: right; font-variant-numeric: tabular-nums; }
        .notice { padding: 0.5rem 0.75rem; border-left: 4px solid #c90; background: #c901; }
        .error { border-left-color: #c33; background: #c331; }
        .post { border-top: 1px solid #8884; padding-top: 0.5rem; margin-top: 1rem; }
        .meta { color: #666; font-size: 0.9rem; }
        footer { margin-top: 3rem; color: #666; font-size: 0.85rem; }
        """
}

enum Format {
    /// `12,345`, the same grouping as Python's `{:,}`.
    static func number(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var grouped = ""
        for (index, character) in digits.enumerated() {
            if index > 0 && (digits.count - index) % 3 == 0 {
                grouped.append(",")
            }
            grouped.append(character)
        }
        return value < 0 ? "-" + grouped : grouped
    }

    /// `2025-10-21 15:50 UTC` from Mastodon's `2025-10-21T15:50:12.000Z`.
    static func timestamp(_ iso: String) -> String {
        guard iso.count >= 16 else {
            return iso
        }
        return iso.prefix(16).replacingOccurrences(of: "T", with: " ") + " UTC"
    }
}
