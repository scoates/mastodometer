import Elementary

/// Form actions, filled in from the controller's `$Routing`.
public struct Paths: Sendable {
    let home: String
    let reach: String
    let popular: String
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
        script { HTMLRaw(Script.js) }
    }

    var body: some HTML {
        header(.class("site-header")) {
            a(.href(paths.home), .class("brand")) { "Mastodometer" }
            span(.class("tagline")) { "Reach and popularity for Fediverse posts" }
        }
        main {
            content
        }
        footer(.class("site-footer")) {
            p {
                "Accounts with #nobot or #nobots in their bio or a profile field aren't looked up. "
                "Accounts that turn off search indexing or discovery are looked up but not stored. "
                "Each result says which applied."
            }
        }
    }
}

/// Swaps a form's button for a spinner and disables it once the form is
/// submitted, since a lookup can take several seconds. A page restored from
/// the back-forward cache gets its buttons back.
enum Script {
    static let js = """
        addEventListener("submit", function (event) {
          var button = event.target.querySelector("button[type=submit]");
          if (button) { button.disabled = true; button.classList.add("busy"); button.setAttribute("aria-busy", "true"); }
        });
        addEventListener("pageshow", function (event) {
          if (!event.persisted) { return; }
          document.querySelectorAll("button.busy").forEach(function (button) {
            button.disabled = false; button.classList.remove("busy"); button.removeAttribute("aria-busy");
          });
        });
        """
}

enum Stylesheet {
    static let css = """
        :root {
          color-scheme: light dark;
          --bg: #f7f6f2; --surface: #ffffff; --text: #1c1c1a; --muted: #66645e;
          --line: #dcd9d0; --accent: #0b6e4f; --on-accent: #ffffff;
          --notice: #a86b00; --notice-bg: #fbf3e2; --error: #b3261e; --error-bg: #fbe9e7;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #141413; --surface: #1d1d1b; --text: #ebe9e3; --muted: #a19e95;
            --line: #353430; --accent: #5fbf97; --on-accent: #0d1f18;
            --notice: #e0b35c; --notice-bg: #2a2416; --error: #f08a80; --error-bg: #2d1a18;
          }
        }
        *, *::before, *::after { box-sizing: border-box; }
        body {
          margin: 0; background: var(--bg); color: var(--text);
          font: 1rem/1.55 system-ui, -apple-system, "Segoe UI", sans-serif;
        }
        .site-header, main, .site-footer { max-width: 42rem; margin: 0 auto; padding: 0 1.25rem; }
        .site-header { display: flex; flex-wrap: wrap; align-items: baseline; gap: 0.25rem 0.75rem; padding-top: 1.5rem; padding-bottom: 1rem; border-bottom: 1px solid var(--line); }
        .brand { font-weight: 700; font-size: 1.2rem; color: var(--text); text-decoration: none; letter-spacing: -0.01em; }
        .tagline { color: var(--muted); font-size: 0.9rem; }
        main { padding-top: 1.5rem; padding-bottom: 2rem; }
        h1 { font-size: 1.5rem; line-height: 1.25; margin: 0 0 1rem; letter-spacing: -0.01em; overflow-wrap: anywhere; }
        h2 { font-size: 1.1rem; margin: 2rem 0 0.75rem; }
        a { color: var(--accent); text-underline-offset: 0.15em; }
        p { margin: 0 0 0.75rem; }
        .lede { font-size: 1.1rem; }
        .muted, .meta { color: var(--muted); }
        .meta { font-size: 0.9rem; }

        .post { background: var(--surface); border: 1px solid var(--line); border-radius: 0.6rem; padding: 1rem 1.1rem; margin-bottom: 1.5rem; overflow-wrap: anywhere; }
        .post-author { margin-bottom: 0.5rem; }
        .post-author .name { font-weight: 600; }
        .post-author .handle { color: var(--muted); }
        .post .empty { color: var(--muted); font-style: italic; }
        .attachments { list-style: none; margin: 0.5rem 0 0; padding: 0; font-size: 0.95rem; }
        .attachments li { padding: 0.4rem 0; border-top: 1px dashed var(--line); }
        .attachments .kind { font-weight: 600; }
        .media summary { cursor: pointer; color: var(--accent); font-size: 0.9rem; margin-top: 0.25rem; }
        .media img { display: block; max-width: 100%; max-height: 28rem; height: auto; margin-top: 0.5rem; border-radius: 0.4rem; background: var(--line); }
        .post > details > summary { cursor: pointer; font-weight: 600; margin-bottom: 0.5rem; }
        .post-meta { color: var(--muted); font-size: 0.9rem; margin: 0.75rem 0 0; padding-top: 0.6rem; border-top: 1px solid var(--line); }

        .result { margin: 1.5rem 0; }
        .result-label { color: var(--muted); font-size: 0.85rem; text-transform: uppercase; letter-spacing: 0.06em; margin: 0; }
        .result-value { font-size: 2.6rem; font-weight: 700; line-height: 1.15; margin: 0.1rem 0 0.25rem; font-variant-numeric: tabular-nums; letter-spacing: -0.02em; }
        .result-detail { color: var(--muted); }

        .stats { display: flex; flex-wrap: wrap; gap: 0.5rem; margin: 0 0 1.5rem; }
        .stats div { flex: 1 1 6.5rem; background: var(--surface); border: 1px solid var(--line); border-radius: 0.5rem; padding: 0.6rem 0.8rem; display: flex; flex-direction: column; }
        .stats dt { color: var(--muted); font-size: 0.85rem; line-height: 1.3; }
        .stats dd { margin: auto 0 0; padding-top: 0.5rem; text-align: right; font-size: 1.9rem; font-weight: 650; line-height: 1.1; font-variant-numeric: tabular-nums; letter-spacing: -0.02em; }

        table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
        th, td { text-align: left; padding: 0.4rem 0.5rem 0.4rem 0; border-bottom: 1px solid var(--line); }
        th { color: var(--muted); font-weight: 500; font-size: 0.85rem; }
        td { overflow-wrap: anywhere; }
        .num { text-align: right; padding-right: 0; white-space: nowrap; }

        .sort { display: flex; flex-wrap: wrap; gap: 0.4rem; align-items: center; margin: 1rem 0; }
        .sort a { padding: 0.25rem 0.7rem; border: 1px solid var(--line); border-radius: 999px; text-decoration: none; font-size: 0.9rem; }
        .sort a[aria-current] { background: var(--accent); border-color: var(--accent); color: var(--on-accent); font-weight: 600; }
        .post-list { list-style: none; margin: 0; padding: 0; }
        .post-list .post { margin-bottom: 0.75rem; }
        .counts { display: flex; flex-wrap: wrap; gap: 0.25rem 1rem; color: var(--muted); font-size: 0.9rem; font-variant-numeric: tabular-nums; }
        .counts strong { color: var(--text); font-size: 1.05rem; }

        .explainer { margin: 1.5rem 0 1rem; }
        .explainer summary { cursor: pointer; color: var(--accent); }
        .explainer p { margin-top: 0.5rem; }

        .notice { padding: 0.6rem 0.8rem; border-left: 4px solid var(--notice); background: var(--notice-bg); border-radius: 0 0.4rem 0.4rem 0; }
        .notice.error { border-left-color: var(--error); background: var(--error-bg); }

        .reach-form { margin-top: 2rem; padding: 1.1rem; background: var(--surface); border: 1px solid var(--line); border-radius: 0.6rem; }
        .reach-form h2 { margin-top: 0; }
        .field { margin-bottom: 0.9rem; }
        .options { margin-bottom: 0.9rem; }
        .options > summary { cursor: pointer; color: var(--accent); }
        .options[open] > summary { margin-bottom: 0.6rem; }
        .field-row { display: grid; grid-template-columns: repeat(auto-fit, minmax(12rem, 1fr)); gap: 0 1rem; }
        label { display: block; font-weight: 600; font-size: 0.95rem; margin-bottom: 0.3rem; }
        input, select { font: inherit; color: inherit; width: 100%; height: 2.6rem; margin: 0; padding: 0 0.6rem; background: var(--bg); border: 1px solid var(--line); border-radius: 0.4rem; }
        select {
          appearance: none; padding-right: 2rem;
          background-image: linear-gradient(45deg, transparent 50%, var(--muted) 50%), linear-gradient(135deg, var(--muted) 50%, transparent 50%);
          background-position: right 1rem center, right calc(1rem - 5px) center;
          background-size: 5px 5px; background-repeat: no-repeat;
        }
        input:focus-visible, button:focus-visible, a:focus-visible, summary:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
        .hint { color: var(--muted); font-size: 0.85rem; margin: 0.3rem 0 0; }
        button { font: inherit; font-weight: 600; color: var(--on-accent); background: var(--accent); border: 0; border-radius: 0.4rem; padding: 0.55rem 1.1rem; cursor: pointer; }
        button:hover { filter: brightness(1.08); }
        button.busy { position: relative; color: transparent; cursor: progress; filter: none; }
        button.busy::after {
          content: ""; position: absolute; inset: 0; margin: auto; width: 1.1em; height: 1.1em;
          border: 2px solid var(--on-accent); border-right-color: transparent; border-radius: 50%;
          animation: spin 0.8s linear infinite;
        }
        @keyframes spin { to { transform: rotate(360deg); } }
        @media (prefers-reduced-motion: reduce) { button.busy::after { animation-duration: 2.4s; } }

        .site-footer { color: var(--muted); font-size: 0.85rem; padding-top: 1rem; padding-bottom: 2rem; border-top: 1px solid var(--line); }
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

    /// `2025-10-21 15:50 UTC` from `2025-10-21T15:50:12.000Z` or `2025-10-21T15:50:12Z`.
    static func timestamp(_ iso: String) -> String {
        guard iso.count >= 16 else {
            return iso
        }
        return iso.prefix(16).replacingOccurrences(of: "T", with: " ") + " UTC"
    }
}
