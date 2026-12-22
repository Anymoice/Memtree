import Foundation

/// Produces cloze markup from a user selection (`Cmd+Shift+C` / toolbar "划词挖空").
public enum ClozeEditor {
    public enum IndexStrategy: Sendable, Hashable {
        /// Use `max(existing) + 1` — each selection becomes its own card (Anki `Cmd+Shift+C`).
        case next
        /// Reuse the highest existing ordinal — selections share one card (Anki `Cmd+Shift+Alt+C`).
        case reuseLast
        /// Force a specific ordinal.
        case explicit(Int)
    }

    public struct Result: Sendable, Hashable {
        public var text: String
        public var clozeIndex: Int
        /// Range of the inserted `{{…}}` markup in `text`.
        public var insertedRange: Range<String.Index>
    }

    /// Wraps `selection` of `text` as `{{cN::selection}}` (or `{{cN::selection::hint}}`).
    ///
    /// Returns `nil` when the selection is empty/whitespace or overlaps an existing cloze,
    /// because nested clozes are not supported by Anki's renderer either.
    public static func wrap(
        _ text: String,
        selection: Range<String.Index>,
        strategy: IndexStrategy = .next,
        hint: String? = nil
    ) -> Result? {
        let selected = text[selection]
        guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let existing = ClozeParser.clozes(in: text)
        if existing.contains(where: { $0.range.overlaps(selection) }) { return nil }

        let maxIndex = existing.map(\.index).max() ?? 0
        let index: Int
        switch strategy {
        case .next: index = maxIndex + 1
        case .reuseLast: index = max(maxIndex, 1)
        case let .explicit(n): index = max(n, 1)
        }

        var markup = "{{c\(index)::\(selected)"
        if let hint, !hint.isEmpty { markup += "::\(hint)" }
        markup += "}}"

        let prefix = text[text.startIndex..<selection.lowerBound]
        let suffix = text[selection.upperBound..<text.endIndex]
        let newText = String(prefix) + markup + String(suffix)
        let lower = newText.index(newText.startIndex, offsetBy: prefix.count)
        let upper = newText.index(lower, offsetBy: markup.count)
        return Result(text: newText, clozeIndex: index, insertedRange: lower..<upper)
    }

    /// Removes the markup of every cloze (or only those with `index`), keeping the answers.
    public static func unwrap(_ text: String, index: Int? = nil) -> String {
        var output = ""
        for segment in ClozeParser.parse(text) {
            switch segment {
            case let .text(t):
                output += t
            case let .cloze(c):
                if index == nil || c.index == index {
                    output += c.answer
                } else {
                    output += String(text[c.range])
                }
            }
        }
        return output
    }
}

/// How a cloze card is rendered for a given side.
public enum ClozeRenderer {
    public enum Side: Sendable { case front, back }

    public struct Run: Sendable, Hashable {
        public enum Style: Sendable, Hashable {
            case plain
            /// The active blank on the front (`[ … ]` or `[ hint ]`).
            case blank
            /// The active answer revealed on the back.
            case revealed
        }
        public var text: String
        public var style: Style
    }

    /// Splits text into styled runs; non-active clozes render as their plain answer.
    public static func runs(for source: String, activeIndex: Int, side: Side) -> [Run] {
        ClozeParser.parse(source).map { segment in
            switch segment {
            case let .text(t):
                return Run(text: t, style: .plain)
            case let .cloze(c) where c.index == activeIndex:
                switch side {
                case .front:
                    let label = c.hint.map { "[ \($0) ]" } ?? "[ ... ]"
                    return Run(text: label, style: .blank)
                case .back:
                    return Run(text: c.answer, style: .revealed)
                }
            case let .cloze(c):
                return Run(text: c.answer, style: .plain)
            }
        }
    }

    /// Plain-text projection (used for search snippets, breadcrumbs, exports).
    public static func plainText(_ source: String, activeIndex: Int? = nil, side: Side = .back) -> String {
        runs(for: source, activeIndex: activeIndex ?? -1, side: side).map(\.text).joined()
    }

    /// Expands `{{cN::answer::hint}}` markers inside rich Anki HTML while preserving surrounding and inner HTML tags.
    public static func renderHTML(in html: String, activeIndex: Int, side: Side) -> String {
        guard html.contains("{{c") else { return html }
        var out = ""
        for segment in ClozeParser.parse(html) {
            switch segment {
            case let .text(t):
                out += t
            case let .cloze(c) where c.index == activeIndex:
                switch side {
                case .front:
                    let hintText = (c.hint?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                    let label = hintText.map { "[\(escapeHTML($0))]" } ?? "[...]"
                    out += "<span class=\"cloze cloze-blank\">\(label)</span>"
                case .back:
                    out += "<span class=\"cloze cloze-revealed\">\(c.answer)</span>"
                }
            case let .cloze(c):
                out += c.answer
            }
        }
        return out
    }

    private static func escapeHTML(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(ch)
            }
        }
        return out
    }
}
