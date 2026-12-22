import Foundation
import MindAnkiSync

/// Conversions between Anki field HTML and Memtree's light Markdown, plus the
/// media-reference and tag helpers shared by `ApkgImporter` and `ApkgExporter`.
///
/// The two directions are designed as inverses for everything Memtree itself can
/// express: `toMarkdown(fromMarkdown(x)) == x` for text using `**bold**`, `*italic*`,
/// `![](image)`, `[sound:…]`, cloze markup, `#tags` and newlines.
public enum AnkiHTML {
    // MARK: - HTML → Markdown

    /// Converts Anki field HTML into Memtree light Markdown.
    ///
    /// - `<br>`, `<div>`, `<p>`, headings, list items → line breaks (`<li>` → `- item`)
    /// - `<b>`/`<strong>` → `**x**`, `<i>`/`<em>` → `*x*`
    /// - `<img src="x.png">` → `![](x.png)`; `[sound:x.mp3]` is plain text and kept as-is
    /// - `<style>`/`<script>` bodies and HTML comments are dropped, other tags stripped
    /// - HTML entities are decoded; raw newlines in the HTML source render as spaces (like Anki)
    public static func toMarkdown(_ html: String) -> String {
        var out = ""
        var hiddenDepth = 0
        var orderedCounters: [Int?] = [] // nil = <ul>, n = next number of an <ol>
        var i = html.startIndex

        func ensureLineBreak() {
            if !out.isEmpty, out.last != "\n" { out.append("\n") }
        }

        while i < html.endIndex {
            let c = html[i]
            if c == "<" {
                if html[i...].hasPrefix("<!--") {
                    guard let end = html.range(of: "-->", range: i..<html.endIndex) else { break }
                    i = end.upperBound
                    continue
                }
                if let tag = parseTag(in: html, at: i) {
                    i = tag.end
                    switch tag.name {
                    case "style", "script", "head", "title":
                        hiddenDepth = max(0, hiddenDepth + (tag.isClosing ? -1 : 1))
                        if tag.isSelfClosing { hiddenDepth = max(0, hiddenDepth - 1) }
                    case _ where hiddenDepth > 0:
                        break
                    case "br":
                        out.append("\n")
                    case "div", "p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre", "tr", "table", "section", "article", "dt", "dd":
                        ensureLineBreak()
                    case "hr":
                        ensureLineBreak()
                        out.append("---\n")
                    case "ul":
                        ensureLineBreak()
                        if tag.isClosing { _ = orderedCounters.popLast() } else { orderedCounters.append(nil) }
                    case "ol":
                        ensureLineBreak()
                        if tag.isClosing { _ = orderedCounters.popLast() } else { orderedCounters.append(1) }
                    case "li":
                        ensureLineBreak()
                        if !tag.isClosing {
                            if let last = orderedCounters.last, let n = last {
                                out.append("\(n). ")
                                orderedCounters[orderedCounters.count - 1] = n + 1
                            } else {
                                out.append("- ")
                            }
                        }
                    case "b", "strong":
                        out.append("**")
                    case "i", "em":
                        out.append("*")
                    case "img":
                        if !tag.isClosing, let src = tag.attributes["src"], !src.isEmpty {
                            out.append("![](\(src))")
                        }
                    case "td", "th":
                        if tag.isClosing { out.append(" ") }
                    default:
                        break // strip unknown / presentational tags (span, font, u, a, …)
                    }
                    continue
                }
                // A lone "<" that does not start a tag is text.
                if hiddenDepth == 0 { out.append("<") }
                i = html.index(after: i)
                continue
            }
            if hiddenDepth > 0 {
                i = html.index(after: i)
                continue
            }
            if c == "&", let (decoded, next) = decodeEntity(in: html, at: i) {
                out.append(decoded)
                i = next
                continue
            }
            if c == "\n" || c == "\r" || c == "\r\n" || c == "\t" {
                out.append(" ")
            } else {
                out.append(c)
            }
            i = html.index(after: i)
        }
        return normalizeWhitespace(out)
    }

    /// Decodes HTML entities (named subset + numeric) in plain text.
    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var i = text.startIndex
        while i < text.endIndex {
            if text[i] == "&", let (decoded, next) = decodeEntity(in: text, at: i) {
                out.append(decoded)
                i = next
            } else {
                out.append(text[i])
                i = text.index(after: i)
            }
        }
        return out
    }

    // MARK: - Markdown → HTML

    /// Converts Memtree light Markdown into Anki field HTML (inverse of `toMarkdown`).
    public static func fromMarkdown(_ markdown: String) -> String {
        if markdown.isEmpty { return "" }
        var html = escape(markdown.replacingOccurrences(of: "\r\n", with: "\n"))
        html = replace(imagePattern, in: html) { groups in
            "<img src=\"\(groups[1].replacingOccurrences(of: "\"", with: "&quot;"))\">"
        }
        html = replace(linkPattern, in: html) { groups in
            "<a href=\"\(groups[2].replacingOccurrences(of: "\"", with: "&quot;"))\">\(groups[1])</a>"
        }
        html = replace(boldPattern, in: html) { "<b>\($0[1])</b>" }
        html = replace(italicPattern, in: html) { "<i>\($0[1])</i>" }
        return html.replacingOccurrences(of: "\n", with: "<br>")
    }

    /// Escapes `&`, `<`, `>` (and `"`) for use as HTML text.
    public static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for c in text {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }

    // MARK: - Sort field / checksum

    /// Anki's `strip_html_preserving_media_filenames`: `<img src="x">` → ` x `, other tags
    /// removed, entities decoded. Used for `notes.sfld` and the `notes.csum` input.
    public static func stripForSortField(_ html: String) -> String {
        var out = ""
        var i = html.startIndex
        while i < html.endIndex {
            if html[i] == "<" {
                if html[i...].hasPrefix("<!--"), let end = html.range(of: "-->", range: i..<html.endIndex) {
                    i = end.upperBound
                    continue
                }
                if let tag = parseTag(in: html, at: i) {
                    if tag.name == "img", let src = tag.attributes["src"] {
                        out += " \(src) "
                    }
                    i = tag.end
                    continue
                }
            }
            out.append(html[i])
            i = html.index(after: i)
        }
        return decodeEntities(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Media references

    /// Local media filenames referenced by `<img src>` and `[sound:…]` in field HTML,
    /// in order of first appearance (remote URLs and `data:` URIs are ignored).
    public static func mediaReferences(inHTML html: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func add(_ name: String) {
            let name = name.trimmingCharacters(in: .whitespaces)
            guard isLocalMediaName(name), seen.insert(name).inserted else { return }
            result.append(name)
        }
        var i = html.startIndex
        while let open = html.range(of: "<", range: i..<html.endIndex) {
            if let tag = parseTag(in: html, at: open.lowerBound) {
                if tag.name == "img", !tag.isClosing, let src = tag.attributes["src"] { add(src) }
                i = tag.end
            } else {
                i = open.upperBound
            }
        }
        for name in soundReferences(in: html) { add(decodeEntities(name)) }
        return result
    }

    /// Local media filenames referenced by `![](…)` and `[sound:…]` in Markdown.
    public static func mediaReferences(inMarkdown markdown: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for match in matches(imagePattern, in: markdown) {
            let name = match[1]
            if isLocalMediaName(name), seen.insert(name).inserted { result.append(name) }
        }
        for name in soundReferences(in: markdown) where isLocalMediaName(name) && seen.insert(name).inserted {
            result.append(name)
        }
        return result
    }

    /// Rewrites `![](old)` and `[sound:old]` references in Markdown using `renames`.
    public static func rewriteMediaReferences(inMarkdown markdown: String, renames: [String: String]) -> String {
        guard !renames.isEmpty else { return markdown }
        var text = replace(imagePattern, in: markdown) { groups in
            "![](\(renames[groups[1]] ?? groups[1]))"
        }
        text = replace(soundPattern, in: text) { groups in
            "[sound:\(renames[groups[1]] ?? groups[1])]"
        }
        return text
    }

    /// Rewrites `<img src="old">` and `[sound:old]` references inside raw Anki HTML using `renames`.
    public static func rewriteMediaReferences(inHTML html: String, renames: [String: String]) -> String {
        guard !renames.isEmpty else { return html }
        var out = ""
        var i = html.startIndex
        while let open = html.range(of: "<", range: i..<html.endIndex) {
            out += html[i..<open.lowerBound]
            if let tag = parseTag(in: html, at: open.lowerBound),
               tag.name == "img", !tag.isClosing,
               let src = tag.attributes["src"]?.trimmingCharacters(in: .whitespaces),
               let newSrc = renames[src] {
                let rawTag = String(html[open.lowerBound..<tag.end])
                let replaced = rawTag
                    .replacingOccurrences(of: "\"\(src)\"", with: "\"\(escape(newSrc))\"")
                    .replacingOccurrences(of: "'\(src)'", with: "'\(escape(newSrc))'")
                out += replaced
                i = tag.end
            } else if let tag = parseTag(in: html, at: open.lowerBound) {
                out += html[open.lowerBound..<tag.end]
                i = tag.end
            } else {
                out += "<"
                i = open.upperBound
            }
        }
        out += html[i...]
        out = replace(soundPattern, in: out) { groups in
            "[sound:\(renames[groups[1]] ?? groups[1])]"
        }
        return out
    }

    static func isLocalMediaName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("://") && !name.lowercased().hasPrefix("data:")
    }

    private static func soundReferences(in text: String) -> [String] {
        matches(soundPattern, in: text).map { $0[1] }
    }

    // MARK: - Tags

    /// Anki tag → Memtree `#tag` body: `::` hierarchy → `/`, characters TagParser does not
    /// accept become `_`. Returns `nil` when nothing usable is left.
    public static func memtreeTag(fromAnki tag: String) -> String? {
        let hierarchical = tag.replacingOccurrences(of: "::", with: "/")
        var body = String(hierarchical.map { c -> Character in
            c.isLetter || c.isNumber || c == "_" || c == "-" || c == "/" ? c : "_"
        })
        while let first = body.first, first == "/" { body.removeFirst() }
        while let last = body.last, last == "/" || last == "-" { body.removeLast() }
        guard !body.isEmpty else { return nil }
        // Pure numbers are not tags for TagParser (`#2024`): keep them recognisable.
        if body.allSatisfy(\.isNumber) { body = "_" + body }
        return body
    }

    /// Memtree tag → Anki tag (`/` → `::`).
    public static func ankiTag(fromMemtree tag: String) -> String {
        tag.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "::")
    }

    /// Removes every `#tag` TagParser would recognise (plus the whitespace before it).
    public static func stripTags(_ text: String) -> String {
        guard text.contains("#") else { return text }
        var out = ""
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]
            if ch == "#", previous == nil || previous!.isWhitespace {
                var end = text.index(after: index)
                while end < text.endIndex, isTagCharacter(text[end]) { end = text.index(after: end) }
                var body = text[text.index(after: index)..<end]
                while let last = body.last, last == "/" || last == "-" { body = body.dropLast() }
                if !body.isEmpty, !body.allSatisfy(\.isNumber) {
                    while let last = out.last, last == " " || last == "\t" { out.removeLast() }
                    previous = text[text.index(before: end)]
                    index = end
                    continue
                }
            }
            out.append(ch)
            previous = ch
            index = text.index(after: index)
        }
        return out.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                var l = Substring(line)
                while let last = l.last, last == " " || last == "\t" { l = l.dropLast() }
                return String(l)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isTagCharacter(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_" || c == "-" || c == "/"
    }

    // MARK: - Cloze helpers

    /// Replaces cloze markup with its answer (`{{c1::A::hint}}` → `A`).
    public static func revealClozes(_ text: String) -> String {
        guard text.contains("{{c") else { return text }
        return ClozeParser.parse(text).map { segment in
            switch segment {
            case let .text(t): t
            case let .cloze(c): c.answer
            }
        }.joined()
    }

    /// Normalised comparison key for outline text: clozes revealed, tags and Markdown
    /// emphasis removed, whitespace collapsed. Used to match breadcrumb segments and
    /// list items with outline nodes.
    public static func matchKey(_ text: String) -> String {
        let plain = stripTags(revealClozes(text)).replacingOccurrences(of: "*", with: "")
        return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Tag parsing

    struct Tag {
        var name: String
        var isClosing: Bool
        var isSelfClosing: Bool
        var attributes: [String: String]
        /// Index right after the closing `>`.
        var end: String.Index
    }

    /// Parses an HTML tag starting at `start` (which must be `<`). Returns `nil` when the
    /// text is not a tag (e.g. `a < b`).
    static func parseTag(in s: String, at start: String.Index) -> Tag? {
        var i = s.index(after: start)
        guard i < s.endIndex else { return nil }
        var closing = false
        if s[i] == "/" {
            closing = true
            i = s.index(after: i)
        }
        guard i < s.endIndex, s[i].isASCII, s[i].isLetter else { return nil }
        let nameStart = i
        while i < s.endIndex, s[i].isASCII, s[i].isLetter || s[i].isNumber || s[i] == "-" || s[i] == ":" {
            i = s.index(after: i)
        }
        let name = s[nameStart..<i].lowercased()
        var attributes: [String: String] = [:]
        var selfClosing = false

        while i < s.endIndex {
            let c = s[i]
            if c == ">" {
                return Tag(name: name, isClosing: closing, isSelfClosing: selfClosing, attributes: attributes, end: s.index(after: i))
            }
            if c == "/" {
                selfClosing = true
                i = s.index(after: i)
                continue
            }
            if c.isWhitespace {
                i = s.index(after: i)
                continue
            }
            if c == "<" { return nil } // unterminated tag followed by another tag
            // Attribute name
            let attrStart = i
            while i < s.endIndex, !s[i].isWhitespace, s[i] != "=", s[i] != ">", s[i] != "/" {
                i = s.index(after: i)
            }
            let attrName = s[attrStart..<i].lowercased()
            while i < s.endIndex, s[i].isWhitespace { i = s.index(after: i) }
            var value = ""
            if i < s.endIndex, s[i] == "=" {
                i = s.index(after: i)
                while i < s.endIndex, s[i].isWhitespace { i = s.index(after: i) }
                if i < s.endIndex, s[i] == "\"" || s[i] == "'" {
                    let quote = s[i]
                    let valueStart = s.index(after: i)
                    guard let close = s[valueStart...].firstIndex(of: quote) else { return nil }
                    value = String(s[valueStart..<close])
                    i = s.index(after: close)
                } else {
                    let valueStart = i
                    while i < s.endIndex, !s[i].isWhitespace, s[i] != ">" { i = s.index(after: i) }
                    value = String(s[valueStart..<i])
                }
            }
            if !attrName.isEmpty, attributes[attrName] == nil {
                attributes[attrName] = decodeEntities(value)
            }
        }
        return nil
    }

    // MARK: - Entities

    static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "nbsp": " ", "ensp": " ", "emsp": " ", "thinsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…", "middot": "·", "bull": "•",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»",
        "copy": "©", "reg": "®", "trade": "™", "deg": "°", "plusmn": "±",
        "times": "×", "divide": "÷", "micro": "µ", "para": "¶", "sect": "§",
        "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "harr": "↔",
        "le": "≤", "ge": "≥", "ne": "≠", "asymp": "≈", "infin": "∞",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "pi": "π", "sigma": "σ", "lambda": "λ", "mu": "μ",
        "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "shy": "",
    ]

    /// Decodes one entity starting at `&`. Returns `nil` for text that is not an entity.
    static func decodeEntity(in s: String, at start: String.Index) -> (String, String.Index)? {
        var i = s.index(after: start)
        let bodyStart = i
        var length = 0
        while i < s.endIndex, s[i] != ";", length < 12 {
            guard s[i].isASCII, s[i].isLetter || s[i].isNumber || s[i] == "#" else { return nil }
            i = s.index(after: i)
            length += 1
        }
        guard i < s.endIndex, s[i] == ";", length > 0 else { return nil }
        let body = String(s[bodyStart..<i])
        let next = s.index(after: i)
        if body.hasPrefix("#") {
            let digits = body.dropFirst()
            let value: UInt32?
            if digits.first == "x" || digits.first == "X" {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits, radix: 10)
            }
            guard let value, let scalar = Unicode.Scalar(value) else { return nil }
            return (value == 0xA0 ? " " : String(Character(scalar)), next)
        }
        guard let decoded = namedEntities[body] ?? namedEntities[body.lowercased()] else { return nil }
        return (decoded, next)
    }

    // MARK: - Whitespace

    /// Trims line ends, collapses 3+ consecutive newlines to a blank line, trims the result.
    static func normalizeWhitespace(_ text: String) -> String {
        var lines: [String] = []
        var blankRun = 0
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = Substring(raw)
            while let last = line.last, last == " " || last == "\t" { line = line.dropLast() }
            if line.isEmpty {
                blankRun += 1
                if blankRun > 1 { continue }
            } else {
                blankRun = 0
            }
            lines.append(String(line))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Regex helpers

    /// `NSRegularExpression` is documented as thread-safe; the box only makes that
    /// explicit to the Swift 6 checker on every platform.
    private struct Pattern: @unchecked Sendable {
        let regex: NSRegularExpression
        init(_ pattern: String) {
            // Patterns are compile-time constants; a failure is a programming error.
            // swiftlint:disable:next force_try
            regex = try! NSRegularExpression(pattern: pattern, options: [])
        }
    }

    // Filenames may contain spaces (common in Anki media), but not `)` or newlines.
    private static let imagePattern = Pattern(#"!\[[^\]\n]*\]\(([^)\n]+)\)"#)
    private static let linkPattern = Pattern(#"(?<!!)\[([^\]\n]+)\]\(([^)\s]+)\)"#)
    private static let boldPattern = Pattern(#"\*\*(?=\S)(.+?)(?<=\S)\*\*"#)
    // CommonMark allows intraword `*` emphasis (important for CJK text without spaces).
    private static let italicPattern = Pattern(#"(?<!\*)\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?!\*)"#)
    private static let soundPattern = Pattern(#"\[sound:([^\]\n]+)\]"#)

    private static func matches(_ pattern: Pattern, in text: String) -> [[String]] {
        let ns = text as NSString
        return pattern.regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { idx in
                let r = match.range(at: idx)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    private static func replace(_ pattern: Pattern, in text: String, with transform: ([String]) -> String) -> String {
        let ns = text as NSString
        let found = pattern.regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !found.isEmpty else { return text }
        var result = ""
        var cursor = 0
        for match in found {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let groups = (0..<match.numberOfRanges).map { idx -> String in
                let r = match.range(at: idx)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            result += transform(groups)
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }
}
