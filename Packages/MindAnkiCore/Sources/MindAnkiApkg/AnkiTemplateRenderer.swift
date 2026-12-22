import Foundation
import MindAnkiSync

/// Renders genuine Anki card templates (`qfmt` / `afmt` + `notetype.css`) into
/// self-contained HTML fragments for rich flashcard display.
///
/// Supports:
/// - `{{#Field}}…{{/Field}}` and `{{^Field}}…{{/Field}}` Mustache conditionals
/// - `{{Field}}` raw HTML substitution (preserving `<details><summary>`, tables, inline styles, classes, `<script>`)
/// - `{{hint:Field}}` collapsible `<details class="anki-hint">` blocks
/// - `{{cloze:Field}}` / `{{cloze-only:Field}}` keeping `{{cN::answer::hint}}` markers for per-slot expansion
/// - `{{text:Field}}`, `{{type:Field}}`, `{{FrontSide}}`, `{{Tags}}`, `{{Deck}}`, `{{Subdeck}}`, `{{Type}}`, `{{Card}}`
/// - Rewriting local `<img src="…">` filenames when media deduplication renames collisions.
public enum AnkiTemplateRenderer {
    public struct RenderedTemplate: Sendable, Hashable {
        public var frontHTML: String
        public var backHTML: String
        public var css: String

        public init(frontHTML: String, backHTML: String, css: String) {
            self.frontHTML = frontHTML
            self.backHTML = backHTML
            self.css = css
        }
    }

    public static func render(
        note: AnkiNote,
        notetype: AnkiNotetype,
        templateOrd: Int = 0,
        deckPath: [String] = [],
        mediaRenames: [String: String] = [:]
    ) -> RenderedTemplate? {
        let template: AnkiTemplate
        if notetype.kind == .cloze {
            guard let first = notetype.templates.first else { return nil }
            template = first
        } else {
            guard let matched = notetype.templates.first(where: { $0.ord == templateOrd }) ?? (templateOrd == 0 ? notetype.templates.first : nil) else {
                return nil
            }
            template = matched
        }

        var rawFields: [String: String] = [:]
        for (idx, name) in notetype.fieldNames.enumerated() {
            let val = note.fields.indices.contains(idx) ? note.fields[idx] : ""
            rawFields[name] = mediaRenames.isEmpty ? val : AnkiHTML.rewriteMediaReferences(inHTML: val, renames: mediaRenames)
        }

        let deckFull = deckPath.joined(separator: "::")
        let subdeck = deckPath.last ?? deckFull
        let tagsJoined = note.tags.joined(separator: " ")

        let specials: [String: String] = [
            "Tags": AnkiHTML.escape(tagsJoined),
            "Type": AnkiHTML.escape(notetype.name),
            "Deck": AnkiHTML.escape(deckFull),
            "Subdeck": AnkiHTML.escape(subdeck),
            "Card": AnkiHTML.escape(template.name),
            "CardFlag": "",
        ]

        let front = expandTemplate(
            template.questionFormat,
            fields: rawFields,
            specials: specials,
            frontSide: nil,
            isBack: false
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        // Anki skips generating a standard card when its rendered front side has no visible text/media.
        if notetype.kind == .standard && isEffectivelyEmptyHTML(front) {
            return nil
        }

        var specialsWithFront = specials
        specialsWithFront["FrontSide"] = front
        let back = expandTemplate(
            template.answerFormat,
            fields: rawFields,
            specials: specialsWithFront,
            frontSide: front,
            isBack: true
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        return RenderedTemplate(
            frontHTML: front,
            backHTML: back,
            css: notetype.css
        )
    }

    // MARK: - Template expansion

    private static func expandTemplate(
        _ format: String,
        fields: [String: String],
        specials: [String: String],
        frontSide: String?,
        isBack: Bool
    ) -> String {
        let afterConditionals = evaluateConditionals(in: format, fields: fields, specials: specials)
        return substituteVariables(in: afterConditionals, fields: fields, specials: specials, frontSide: frontSide, isBack: isBack)
    }

    /// Evaluates `{{#Field}}…{{/Field}}` and `{{^Field}}…{{/Field}}` blocks (supports nesting).
    private static func evaluateConditionals(
        in input: String,
        fields: [String: String],
        specials: [String: String],
        depth: Int = 0
    ) -> String {
        guard depth < 12, input.contains("{{") else { return input }
        var out = ""
        var cursor = input.startIndex

        while cursor < input.endIndex {
            guard let open = input.range(of: "{{", range: cursor..<input.endIndex) else {
                out += input[cursor...]
                break
            }
            out += input[cursor..<open.lowerBound]
            let tagStart = open.upperBound
            guard tagStart < input.endIndex else {
                out += "{{"
                break
            }
            let prefixChar = input[tagStart]
            guard prefixChar == "#" || prefixChar == "^" else {
                // Not a conditional block; keep `{{` for variable substitution, but skip `{{cN::` cloze tokens intact.
                if let close = input.range(of: "}}", range: tagStart..<input.endIndex) {
                    out += input[open.lowerBound..<close.upperBound]
                    cursor = close.upperBound
                } else {
                    out += "{{"
                    cursor = tagStart
                }
                continue
            }

            let nameStart = input.index(after: tagStart)
            guard let closeOpenTag = input.range(of: "}}", range: nameStart..<input.endIndex) else {
                out += input[open.lowerBound...]
                break
            }
            let rawName = input[nameStart..<closeOpenTag.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let closingToken = "{{/\(rawName)}}}" // fallback guard
            _ = closingToken
            if let closeRange = findClosingConditional(named: rawName, in: input, from: closeOpenTag.upperBound) {
                let inner = String(input[closeOpenTag.upperBound..<closeRange.lowerBound])
                let nonEmpty = isFieldNonEmpty(named: rawName, fields: fields, specials: specials)
                let shouldInclude = (prefixChar == "#") ? nonEmpty : !nonEmpty
                if shouldInclude {
                    out += evaluateConditionals(in: inner, fields: fields, specials: specials, depth: depth + 1)
                }
                cursor = closeRange.upperBound
            } else {
                // Unclosed conditional tag — strip the opening marker gracefully rather than leaking raw Mustache syntax.
                cursor = closeOpenTag.upperBound
            }
        }
        return out
    }

    private static func findClosingConditional(
        named targetName: String,
        in s: String,
        from start: String.Index
    ) -> Range<String.Index>? {
        var search = start
        var nesting = 1
        let normalizedTarget = targetName.lowercased()
        while let open = s.range(of: "{{", range: search..<s.endIndex) {
            let afterOpen = open.upperBound
            guard afterOpen < s.endIndex,
                  let close = s.range(of: "}}", range: afterOpen..<s.endIndex) else {
                return nil
            }
            let token = s[afterOpen..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = token.first, (first == "#" || first == "^" || first == "/") {
                let name = token.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if name == normalizedTarget {
                    if first == "/" {
                        nesting -= 1
                        if nesting == 0 {
                            return open.lowerBound..<close.upperBound
                        }
                    } else {
                        nesting += 1
                    }
                }
            }
            search = close.upperBound
        }
        return nil
    }

    private static func substituteVariables(
        in input: String,
        fields: [String: String],
        specials: [String: String],
        frontSide: String?,
        isBack: Bool
    ) -> String {
        guard input.contains("{{") else { return input }
        var out = ""
        var cursor = input.startIndex

        while cursor < input.endIndex {
            guard let open = input.range(of: "{{", range: cursor..<input.endIndex) else {
                out += input[cursor...]
                break
            }
            out += input[cursor..<open.lowerBound]

            // Preserve Anki cloze markers `{{c1::…}}` inside template/field text!
            if input[open.lowerBound...].hasPrefix("{{c"),
               let afterC = input.index(open.lowerBound, offsetBy: 3, limitedBy: input.endIndex),
               afterC < input.endIndex,
               input[afterC].isNumber {
                // Find matching `}}` of this cloze token.
                if let close = input.range(of: "}}", range: afterC..<input.endIndex) {
                    out += input[open.lowerBound..<close.upperBound]
                    cursor = close.upperBound
                    continue
                }
            }

            let exprStart = open.upperBound
            guard let close = input.range(of: "}}", range: exprStart..<input.endIndex) else {
                out += input[open.lowerBound...]
                break
            }

            let expr = input[exprStart..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            out += resolveExpression(expr, fields: fields, specials: specials, frontSide: frontSide, isBack: isBack)
            cursor = close.upperBound
        }
        return out
    }

    private static func resolveExpression(
        _ expr: String,
        fields: [String: String],
        specials: [String: String],
        frontSide: String?,
        isBack: Bool
    ) -> String {
        if expr.isEmpty || expr.hasPrefix("/") { return "" }
        if expr.caseInsensitiveCompare("FrontSide") == .orderedSame {
            return frontSide ?? ""
        }

        // Anki filter chain: `filter1:filter2:FieldName` (evaluated right-to-left).
        let parts = expr.split(separator: ":", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let fieldName = parts.last else { return "" }
        let filters = parts.dropLast().map { $0.lowercased() }

        let rawValue: String
        if let exact = lookupField(named: fieldName, in: fields) {
            rawValue = exact
        } else if let spec = lookupField(named: fieldName, in: specials) {
            rawValue = spec
        } else {
            return ""
        }

        if filters.isEmpty {
            return rawValue
        }

        var value = rawValue
        for filter in filters.reversed() {
            switch filter {
            case "cloze", "cloze-only":
                // Keep `{{cN::answer::hint}}` intact so CardProjection expands each active cloze slot dynamically.
                value = "<span class=\"anki-cloze-field\">\(value)</span>"
            case "hint":
                if isEffectivelyEmptyHTML(value) {
                    value = ""
                } else {
                    let safeLabel = AnkiHTML.escape(fieldName)
                    value = """
                    <details class="anki-hint"><summary class="anki-hint-summary">\(safeLabel)</summary><div class="anki-hint-body">\(value)</div></details>
                    """
                }
            case "text", "kanji", "kana", "furigana":
                value = AnkiHTML.escape(AnkiHTML.stripForSortField(value))
            case "type":
                if isBack {
                    value = "<div class=\"anki-type-answer\">\(value)</div>"
                } else {
                    value = ""
                }
            default:
                // Custom Anki addon filters (e.g. `tts`, `edit`, `markdown`) degrade gracefully to the field content.
                if filter.hasPrefix("tts") {
                    value = ""
                }
            }
        }
        return value
    }

    private static func lookupField(named key: String, in dict: [String: String]) -> String? {
        if let exact = dict[key] { return exact }
        return dict.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }

    private static func isFieldNonEmpty(
        named rawName: String,
        fields: [String: String],
        specials: [String: String]
    ) -> Bool {
        let cleanName = rawName.split(separator: ":").last.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? rawName
        if let val = lookupField(named: cleanName, in: fields) {
            return !isEffectivelyEmptyHTML(val)
        }
        if let spec = lookupField(named: cleanName, in: specials) {
            return !isEffectivelyEmptyHTML(spec)
        }
        return false
    }

    public static func isEffectivelyEmptyHTML(_ html: String) -> Bool {
        let stripped = AnkiHTML.stripForSortField(html)
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stripped.isEmpty { return false }
        let lower = html.lowercased()
        if lower.contains("<img") || lower.contains("<svg") || lower.contains("<audio") || lower.contains("<video") || lower.contains("[sound:") {
            return false
        }
        return true
    }
}
