import Foundation

/// A post's text with its links kept: paragraphs of lines of text runs and links.
/// Every other tag is dropped, so pages can render it without trusting the
/// instance's HTML. Cached with snapshots.
public struct PostBody: Codable, Sendable, Equatable {
    public enum Inline: Codable, Sendable, Equatable {
        case text(String)
        /// `href` is always https.
        case link(text: String, href: String)

        var text: String {
            switch self {
                case .text(let text), .link(let text, _):
                    text
            }
        }

        func withText(_ text: String) -> Inline {
            switch self {
                case .text:
                    .text(text)
                case .link(_, let href):
                    .link(text: text, href: href)
            }
        }
    }

    public typealias Line = [Inline]
    public typealias Paragraph = [Line]

    public let paragraphs: [Paragraph]

    public init(paragraphs: [Paragraph]) {
        self.paragraphs = paragraphs
    }

    public var isEmpty: Bool { paragraphs.isEmpty }

    /// The text without links, paragraphs separated by a blank line.
    public var plainText: String {
        paragraphs
            .map { paragraph in paragraph.map { line in line.map(\.text).joined() }.joined(separator: "\n") }
            .joined(separator: "\n\n")
    }

    /// Parses a status's HTML: `<br>` ends a line, `</p>` a paragraph, `<a href>`
    /// with an https URL becomes a link, other tags are dropped and entities decoded.
    public static func parse(_ html: String) -> PostBody {
        var builder = Builder()
        var cursor = html.startIndex
        var openLink: (href: String?, text: String)?
        for match in html.matches(of: /<(\/?)([a-zA-Z0-9]+)([^>]*)>/) {
            let between = HTMLText.decodeEntities(String(html[cursor..<match.range.lowerBound]))
            if openLink != nil {
                openLink?.text += between
            } else {
                builder.append(.text(between))
            }
            cursor = match.range.upperBound

            let closing = !match.1.isEmpty
            switch (match.2.lowercased(), closing) {
                case ("br", _):
                    flush(&openLink, into: &builder)
                    builder.endLine()
                case ("p", true):
                    flush(&openLink, into: &builder)
                    builder.endParagraph()
                case ("a", false):
                    flush(&openLink, into: &builder)
                    openLink = (href: httpsURL(href(in: String(match.3))), text: "")
                case ("a", true):
                    flush(&openLink, into: &builder)
                default:
                    break
            }
        }
        let rest = HTMLText.decodeEntities(String(html[cursor...]))
        if openLink != nil {
            openLink?.text += rest
            flush(&openLink, into: &builder)
        } else {
            builder.append(.text(rest))
        }
        builder.endParagraph()
        return PostBody(paragraphs: builder.paragraphs)
    }

    private static func flush(_ link: inout (href: String?, text: String)?, into builder: inout Builder) {
        guard let current = link else {
            return
        }
        if let href = current.href {
            builder.append(.link(text: current.text, href: href))
        } else {
            builder.append(.text(current.text))
        }
        link = nil
    }

    private static func href(in attributes: String) -> String? {
        guard let match = attributes.firstMatch(of: /(?i)\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')/) else {
            return nil
        }
        return (match.1 ?? match.2).map { HTMLText.decodeEntities(String($0)) }
    }

    /// The body cut to `limit` characters of text, counting each line break as one,
    /// with an ellipsis at the cut.
    public func truncated(to limit: Int) -> PostBody {
        var remaining = limit
        var result: [Paragraph] = []
        for (paragraphIndex, paragraph) in paragraphs.enumerated() {
            var lines: [Line] = []
            for (lineIndex, line) in paragraph.enumerated() {
                if paragraphIndex > 0 || lineIndex > 0 {
                    remaining -= 1
                }
                var inlines: Line = []
                for inline in line {
                    if inline.text.count <= remaining {
                        inlines.append(inline)
                        remaining -= inline.text.count
                        continue
                    }
                    let kept = String(inline.text.prefix(max(remaining, 0)).reversed().drop(while: \.isWhitespace).reversed())
                    if !kept.isEmpty {
                        inlines.append(inline.withText(kept))
                    }
                    inlines.append(.text("…"))
                    lines.append(inlines)
                    result.append(lines)
                    return PostBody(paragraphs: result)
                }
                lines.append(inlines)
            }
            result.append(lines)
        }
        return self
    }

    /// Collects inlines into lines and paragraphs, merging adjacent text and
    /// trimming whitespace at the edges of each line.
    private struct Builder {
        var paragraphs: [Paragraph] = []
        var lines: [Line] = []
        var line: Line = []

        mutating func append(_ inline: Inline) {
            guard !inline.text.isEmpty else {
                return
            }
            if case .text(let new) = inline, case .text(let previous)? = line.last {
                line[line.count - 1] = .text(previous + new)
            } else {
                line.append(inline)
            }
        }

        mutating func endLine() {
            lines.append(Self.trimmed(line))
            line = []
        }

        mutating func endParagraph() {
            endLine()
            var kept = lines
            while kept.first?.isEmpty == true {
                kept.removeFirst()
            }
            while kept.last?.isEmpty == true {
                kept.removeLast()
            }
            if !kept.isEmpty {
                paragraphs.append(kept)
            }
            lines = []
        }

        static func trimmed(_ line: Line) -> Line {
            var line = line
            if case .text(let first)? = line.first {
                let trimmed = String(first.drop(while: \.isWhitespace))
                if trimmed.isEmpty {
                    line.removeFirst()
                } else {
                    line[0] = .text(trimmed)
                }
            }
            if case .text(let last)? = line.last {
                let trimmed = String(last.reversed().drop(while: \.isWhitespace).reversed())
                if trimmed.isEmpty {
                    line.removeLast()
                } else {
                    line[line.count - 1] = .text(trimmed)
                }
            }
            return line
        }
    }
}
