import Foundation

public enum HTMLText {
    /// Plain text from a status's or bio's HTML: `<br>` becomes a newline, `</p>` a
    /// paragraph break, other tags are dropped, and entities are decoded.
    public static func strip(_ html: String) -> String {
        var text = html.replacing(/(?i)<br\s*\/?>/, with: "\n")
        text = text.replacing(/(?i)<\/p>/, with: "\n\n")
        text = text.replacing(/<[^>]+>/, with: "")
        text = decodeEntities(text)
        text = text.replacing(/\n{3,}/, with: "\n\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let namedEntities: [Substring: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": "\u{00A0}",
        "mdash": "\u{2014}",
        "ndash": "\u{2013}",
        "hellip": "\u{2026}",
        "lsquo": "\u{2018}",
        "rsquo": "\u{2019}",
        "ldquo": "\u{201C}",
        "rdquo": "\u{201D}",
        "laquo": "\u{00AB}",
        "raquo": "\u{00BB}",
        "middot": "\u{00B7}",
        "bull": "\u{2022}",
        "copy": "\u{00A9}",
        "reg": "\u{00AE}",
        "trade": "\u{2122}",
        "deg": "\u{00B0}",
        "times": "\u{00D7}",
    ]

    /// Decodes numeric entities, the named ones Mastodon emits, and common
    /// typographic ones other servers use (Flipboard sends `&mdash;`). Unknown
    /// entities are left as written.
    static func decodeEntities(_ text: String) -> String {
        text.replacing(/&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/) { match in
            let body = match.1
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                if let code = UInt32(body.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code) {
                    return String(Character(scalar))
                }
            } else if body.hasPrefix("#") {
                if let code = UInt32(body.dropFirst()), let scalar = Unicode.Scalar(code) {
                    return String(Character(scalar))
                }
            } else if let named = namedEntities[body] {
                return named
            }
            return String(match.0)
        }
    }
}
