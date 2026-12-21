import Foundation

/// A parsed piece of node text.
public enum ClozeSegment: Sendable, Hashable {
    case text(String)
    case cloze(Cloze)
}

/// One `{{cN::answer}}` / `{{cN::answer::hint}}` occurrence.
public struct Cloze: Sendable, Hashable {
    public var index: Int
    public var answer: String
    public var hint: String?
    /// Range of the full `{{…}}` markup inside the source string.
    public var range: Range<String.Index>

    public init(index: Int, answer: String, hint: String?, range: Range<String.Index>) {
        self.index = index
        self.answer = answer
        self.hint = hint
        self.range = range
    }
}

/// Hand-written, allocation-light scanner for Anki-compatible cloze markup.
///
/// Grammar (identical to Anki's): `{{c` DIGITS `::` ANSWER [ `::` HINT ] `}}`
/// - `DIGITS` is a positive integer (`c0` is rejected, like Anki).
/// - `ANSWER` ends at the first `::` (start of hint) or `}}` (end of cloze).
/// - Malformed markup is kept verbatim as plain text.
public enum ClozeParser {
    public static func parse(_ source: String) -> [ClozeSegment] {
        var segments: [ClozeSegment] = []
        var textStart = source.startIndex
        var cursor = source.startIndex

        while let open = source.range(of: "{{c", range: cursor..<source.endIndex) {
            guard let cloze = parseCloze(in: source, at: open.lowerBound) else {
                cursor = source.index(after: open.lowerBound)
                continue
            }
            if textStart < cloze.range.lowerBound {
                segments.append(.text(String(source[textStart..<cloze.range.lowerBound])))
            }
            segments.append(.cloze(cloze))
            textStart = cloze.range.upperBound
            cursor = cloze.range.upperBound
        }
        if textStart < source.endIndex {
            segments.append(.text(String(source[textStart..<source.endIndex])))
        }
        return segments
    }

    /// All clozes in source order.
    public static func clozes(in source: String) -> [Cloze] {
        parse(source).compactMap {
            if case let .cloze(c) = $0 { return c }
            return nil
        }
    }

    /// Distinct cloze ordinals, ascending (`{{c2}}…{{c1}}…{{c2}}` → `[1, 2]`).
    public static func indices(in source: String) -> [Int] {
        Array(Set(clozes(in: source).map(\.index))).sorted()
    }

    /// Fast check without building segments.
    public static func containsCloze(_ source: String) -> Bool {
        var cursor = source.startIndex
        while let open = source.range(of: "{{c", range: cursor..<source.endIndex) {
            if parseCloze(in: source, at: open.lowerBound) != nil { return true }
            cursor = source.index(after: open.lowerBound)
        }
        return false
    }

    // MARK: Private

    private static func parseCloze(in s: String, at start: String.Index) -> Cloze? {
        // Skip "{{c"
        var i = s.index(start, offsetBy: 3)
        let digitsStart = i
        while i < s.endIndex, let d = s[i].asciiDigit, d >= 0 {
            i = s.index(after: i)
        }
        guard i > digitsStart, let index = Int(s[digitsStart..<i]), index > 0 else { return nil }
        guard s[i...].hasPrefix("::") else { return nil }
        let bodyStart = s.index(i, offsetBy: 2)
        guard let close = s.range(of: "}}", range: bodyStart..<s.endIndex) else { return nil }

        let body = s[bodyStart..<close.lowerBound]
        let answer: Substring
        let hint: Substring?
        if let sep = body.range(of: "::") {
            answer = body[body.startIndex..<sep.lowerBound]
            hint = body[sep.upperBound..<body.endIndex]
        } else {
            answer = body
            hint = nil
        }
        return Cloze(
            index: index,
            answer: String(answer),
            hint: hint.map(String.init),
            range: start..<close.upperBound
        )
    }
}

private extension Character {
    var asciiDigit: Int? {
        guard let v = asciiValue, v >= 48, v <= 57 else { return nil }
        return Int(v - 48)
    }
}
