import Foundation

// MARK: - Inline Rich Text & Bidirectional Wiki-Links (`v0.18.0`)

/// A single styled run inside a node's text (partial bold/italic/underline/strike, highlighter, custom color, wiki-link, or cloze).
public struct InlineRichSpan: Sendable, Hashable {
    public var text: String
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderline: Bool
    public var isStrike: Bool
    public var isHighlight: Bool
    public var highlightHexColor: UInt32?
    public var hexColor: UInt32?
    public var wikiLinkTargetNodeID: RowID?
    public var wikiLinkTitle: String?
    public var clozeOrdinal: Int?

    public init(
        text: String,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrike: Bool = false,
        isHighlight: Bool = false,
        highlightHexColor: UInt32? = nil,
        hexColor: UInt32? = nil,
        wikiLinkTargetNodeID: RowID? = nil,
        wikiLinkTitle: String? = nil,
        clozeOrdinal: Int? = nil
    ) {
        self.text = text
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrike = isStrike
        self.isHighlight = isHighlight
        self.highlightHexColor = highlightHexColor
        self.hexColor = hexColor
        self.wikiLinkTargetNodeID = wikiLinkTargetNodeID
        self.wikiLinkTitle = wikiLinkTitle
        self.clozeOrdinal = clozeOrdinal
    }
}

/// Supported inline partial formatting operations for selected substrings in a node or note.
public enum InlineRichStyleKind: Sendable, Hashable {
    case bold
    case italic
    case underline
    case strikethrough
    case highlight
    case highlightColor(UInt32)
    case color(UInt32)
    case cloze
    case formula
    case clearFormatting
}

/// Lightweight, zero-overhead parser and formatter for inline node rich text, clozes, and `[[...]]` wiki-links.
public enum InlineRichText {

    /// Fast check whether a string contains any inline markup tokens.
    public static func containsInlineMarkup(_ raw: String) -> Bool {
        raw.contains("**")
            || raw.contains("==")
            || raw.contains("~~")
            || raw.contains("<i>")
            || raw.contains("<u>")
            || raw.contains("<c:#")
            || raw.contains("<bg:#")
            || raw.contains("[[")
            || raw.contains("{{c")
    }

    /// Parses inline markup into an ordered list of styled spans.
    /// Plain strings without markup hit an O(1) fast path with zero regex overhead.
    public static func parse(_ raw: String) -> [InlineRichSpan] {
        guard !raw.isEmpty else { return [] }
        guard containsInlineMarkup(raw) else {
            return [InlineRichSpan(text: raw)]
        }

        var spans: [InlineRichSpan] = []
        var plainBuffer = ""
        var idx = raw.startIndex

        func flushPlain() {
            if !plainBuffer.isEmpty {
                spans.append(InlineRichSpan(text: plainBuffer))
                plainBuffer.removeAll(keepingCapacity: true)
            }
        }

        while idx < raw.endIndex {
            let remaining = raw[idx...]

            // 1. Partial bold: **text**
            if remaining.hasPrefix("**"),
               let contentStart = raw.index(idx, offsetBy: 2, limitedBy: raw.endIndex),
               let closeRange = raw[contentStart...].range(of: "**"),
               closeRange.lowerBound > contentStart {
                flushPlain()
                let inner = String(raw[contentStart..<closeRange.lowerBound])
                spans.append(InlineRichSpan(text: inner, isBold: true))
                idx = closeRange.upperBound
                continue
            }

            // 2. Partial italic: <i>text</i>
            if remaining.hasPrefix("<i>"),
               let contentStart = raw.index(idx, offsetBy: 3, limitedBy: raw.endIndex),
               let closeRange = raw[contentStart...].range(of: "</i>"),
               closeRange.lowerBound > contentStart {
                flushPlain()
                let inner = String(raw[contentStart..<closeRange.lowerBound])
                spans.append(InlineRichSpan(text: inner, isItalic: true))
                idx = closeRange.upperBound
                continue
            }

            // 3. Partial underline: <u>text</u>
            if remaining.hasPrefix("<u>"),
               let contentStart = raw.index(idx, offsetBy: 3, limitedBy: raw.endIndex),
               let closeRange = raw[contentStart...].range(of: "</u>"),
               closeRange.lowerBound > contentStart {
                flushPlain()
                let inner = String(raw[contentStart..<closeRange.lowerBound])
                spans.append(InlineRichSpan(text: inner, isUnderline: true))
                idx = closeRange.upperBound
                continue
            }

            // 4. Partial strikethrough: ~~text~~
            if remaining.hasPrefix("~~"),
               let contentStart = raw.index(idx, offsetBy: 2, limitedBy: raw.endIndex),
               let closeRange = raw[contentStart...].range(of: "~~"),
               closeRange.lowerBound > contentStart {
                flushPlain()
                let inner = String(raw[contentStart..<closeRange.lowerBound])
                spans.append(InlineRichSpan(text: inner, isStrike: true))
                idx = closeRange.upperBound
                continue
            }

            // 5. Partial highlight: ==text==
            if remaining.hasPrefix("=="),
               let contentStart = raw.index(idx, offsetBy: 2, limitedBy: raw.endIndex),
               let closeRange = raw[contentStart...].range(of: "=="),
               closeRange.lowerBound > contentStart {
                flushPlain()
                let inner = String(raw[contentStart..<closeRange.lowerBound])
                spans.append(InlineRichSpan(text: inner, isHighlight: true))
                idx = closeRange.upperBound
                continue
            }

            // 6. Custom highlight background color: <bg:#RRGGBB>text</bg>
            if remaining.hasPrefix("<bg:#"),
               let tagEnd = remaining.firstIndex(of: ">"),
               let closeRange = raw[raw.index(after: tagEnd)...].range(of: "</bg>") {
                let hexStart = raw.index(idx, offsetBy: 5)
                let hexStr = String(raw[hexStart..<tagEnd])
                if hexStr.count == 6, let hexVal = UInt32(hexStr, radix: 16) {
                    flushPlain()
                    let inner = String(raw[raw.index(after: tagEnd)..<closeRange.lowerBound])
                    spans.append(InlineRichSpan(text: inner, isHighlight: true, highlightHexColor: hexVal))
                    idx = closeRange.upperBound
                    continue
                }
            }

            // 7. Partial foreground color: <c:#RRGGBB>text</c>
            if remaining.hasPrefix("<c:#"),
               let tagEnd = remaining.firstIndex(of: ">"),
               let closeRange = raw[raw.index(after: tagEnd)...].range(of: "</c>") {
                let hexStart = raw.index(idx, offsetBy: 4)
                let hexStr = String(raw[hexStart..<tagEnd])
                if hexStr.count == 6, let hexVal = UInt32(hexStr, radix: 16) {
                    flushPlain()
                    let inner = String(raw[raw.index(after: tagEnd)..<closeRange.lowerBound])
                    spans.append(InlineRichSpan(text: inner, hexColor: hexVal))
                    idx = closeRange.upperBound
                    continue
                }
            }

            // 8. Bidirectional wiki-link: [[Title|nodeID]] or [[Title]]
            if remaining.hasPrefix("[["),
               let contentStart = raw.index(idx, offsetBy: 2, limitedBy: raw.endIndex),
               let closeRange = raw[contentStart...].range(of: "]]"),
               closeRange.lowerBound > contentStart {
                flushPlain()
                let inner = String(raw[contentStart..<closeRange.lowerBound])
                if let pipeIdx = inner.lastIndex(of: "|") {
                    let title = String(inner[..<pipeIdx]).trimmingCharacters(in: .whitespaces)
                    let idStr = String(inner[inner.index(after: pipeIdx)...]).trimmingCharacters(in: .whitespaces)
                    let targetID = RowID(idStr)
                    let display = title.isEmpty ? inner : title
                    spans.append(InlineRichSpan(
                        text: display,
                        wikiLinkTargetNodeID: targetID,
                        wikiLinkTitle: display
                    ))
                } else {
                    let display = inner.trimmingCharacters(in: .whitespaces)
                    spans.append(InlineRichSpan(
                        text: display,
                        wikiLinkTargetNodeID: nil,
                        wikiLinkTitle: display
                    ))
                }
                idx = closeRange.upperBound
                continue
            }

            // 9. Cloze deletion: {{c1::answer}} or {{c1::answer::hint}}
            if remaining.hasPrefix("{{c"),
               let sepRange = remaining.range(of: "::"),
               let closeRange = raw[sepRange.upperBound...].range(of: "}}") {
                let ordStart = raw.index(idx, offsetBy: 3)
                let ordStr = String(raw[ordStart..<sepRange.lowerBound])
                if let ord = Int(ordStr), ord > 0 {
                    flushPlain()
                    let payload = String(raw[sepRange.upperBound..<closeRange.lowerBound])
                    let answer = payload.components(separatedBy: "::").first ?? payload
                    spans.append(InlineRichSpan(text: answer, isHighlight: true, clozeOrdinal: ord))
                    idx = closeRange.upperBound
                    continue
                }
            }

            plainBuffer.append(raw[idx])
            idx = raw.index(after: idx)
        }

        flushPlain()
        return spans
    }

    /// Returns the human-readable visible text with inline markup tokens stripped.
    public static func plainDisplayText(_ raw: String) -> String {
        guard containsInlineMarkup(raw) else { return raw }
        return parse(raw).map(\.text).joined()
    }

    /// Extracts all `[[Title|nodeID]]` / `[[Title]]` references inside a string.
    public static func extractWikiLinks(_ raw: String) -> [(title: String, targetNodeID: RowID?)] {
        guard raw.contains("[[") else { return [] }
        return parse(raw).compactMap { span in
            guard let title = span.wikiLinkTitle else { return nil }
            return (title: title, targetNodeID: span.wikiLinkTargetNodeID)
        }
    }

    /// Wraps the selected UTF-16 NSRange (or the full string if nil/empty) with the requested inline style.
    public static func applyStyle(
        _ style: InlineRichStyleKind,
        to text: String,
        utf16Range: NSRange?
    ) -> (newText: String, newCursorUTF16: Int) {
        let ns = text as NSString
        let targetRange: NSRange
        if let r = utf16Range, r.length > 0, r.location >= 0, r.location + r.length <= ns.length {
            targetRange = r
        } else if ns.length > 0 {
            targetRange = NSRange(location: 0, length: ns.length)
        } else {
            return (text, 0)
        }

        let selected = ns.substring(with: targetRange)
        let wrapped: String
        switch style {
        case .bold:
            if selected.hasPrefix("**"), selected.hasSuffix("**"), selected.count > 4 {
                wrapped = String(selected.dropFirst(2).dropLast(2))
            } else {
                wrapped = "**\(selected)**"
            }
        case .italic:
            if selected.hasPrefix("<i>"), selected.hasSuffix("</i>"), selected.count > 7 {
                wrapped = String(selected.dropFirst(3).dropLast(4))
            } else {
                wrapped = "<i>\(selected)</i>"
            }
        case .underline:
            if selected.hasPrefix("<u>"), selected.hasSuffix("</u>"), selected.count > 7 {
                wrapped = String(selected.dropFirst(3).dropLast(4))
            } else {
                wrapped = "<u>\(selected)</u>"
            }
        case .strikethrough:
            if selected.hasPrefix("~~"), selected.hasSuffix("~~"), selected.count > 4 {
                wrapped = String(selected.dropFirst(2).dropLast(2))
            } else {
                wrapped = "~~\(selected)~~"
            }
        case .highlight:
            if selected.hasPrefix("=="), selected.hasSuffix("=="), selected.count > 4 {
                wrapped = String(selected.dropFirst(2).dropLast(2))
            } else {
                wrapped = "==\(selected)=="
            }
        case .highlightColor(let hex):
            let hexCode = String(format: "%06X", hex & 0xFFFFFF)
            let inner = stripOuterTag(selected, prefix: "<bg:#", suffix: "</bg>")
            wrapped = "<bg:#\(hexCode)>\(inner)</bg>"
        case .color(let hex):
            let hexCode = String(format: "%06X", hex & 0xFFFFFF)
            let inner = stripOuterTag(selected, prefix: "<c:#", suffix: "</c>")
            wrapped = "<c:#\(hexCode)>\(inner)</c>"
        case .cloze:
            let nextOrdinal = nextClozeOrdinal(in: text)
            wrapped = "{{c\(nextOrdinal)::\(selected)}}"
        case .formula:
            if selected.hasPrefix("$"), selected.hasSuffix("$"), selected.count > 2 {
                wrapped = String(selected.dropFirst().dropLast())
            } else {
                wrapped = "$\(selected)$"
            }
        case .clearFormatting:
            wrapped = plainDisplayText(selected)
        }

        let replaced = ns.replacingCharacters(in: targetRange, with: wrapped)
        let newCursor = targetRange.location + (wrapped as NSString).length
        return (replaced, newCursor)
    }

    private static func stripOuterTag(_ raw: String, prefix: String, suffix: String) -> String {
        guard raw.hasPrefix(prefix), raw.hasSuffix(suffix),
              let gt = raw.firstIndex(of: ">") else {
            return raw
        }
        let bodyStart = raw.index(after: gt)
        let bodyEnd = raw.index(raw.endIndex, offsetBy: -suffix.count)
        guard bodyStart <= bodyEnd else { return raw }
        return String(raw[bodyStart..<bodyEnd])
    }

    /// Replaces all occurrences of `find` in `text` with `replaceWith` and returns the new string + replacement count.
    public static func replaceAll(
        in text: String,
        find: String,
        replaceWith: String,
        caseSensitive: Bool = false
    ) -> (result: String, replacements: Int) {
        guard !find.isEmpty else { return (text, 0) }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var output = ""
        var count = 0
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: find, options: options, range: searchStart..<text.endIndex) {
            output += text[searchStart..<range.lowerBound]
            output += replaceWith
            count += 1
            searchStart = range.upperBound
        }
        output += text[searchStart..<text.endIndex]
        return (output, count)
    }

    /// Finds the next available cloze ordinal (`c1`, `c2`, ...) in a string.
    public static func nextClozeOrdinal(in text: String) -> Int {
        var maxOrd = 0
        for span in parse(text) {
            if let o = span.clozeOrdinal, o > maxOrd { maxOrd = o }
        }
        return maxOrd + 1
    }

    /// Formats a canonical bidirectional wiki-link token.
    public static func makeWikiLink(title: String, targetNodeID: RowID) -> String {
        let cleanTitle = plainDisplayText(title)
            .replacingOccurrences(of: "|", with: " ")
            .replacingOccurrences(of: "]]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let label = cleanTitle.isEmpty ? "节点 #\(targetNodeID)" : String(cleanTitle.prefix(36))
        return "[[\(label)|\(targetNodeID)]]"
    }
}

// MARK: - Exam Countdown × Daily Study Quota (`v0.18.0`)

public struct ExamStudyQuotaPlan: Sendable, Hashable {
    public enum Pace: String, Sendable, Hashable {
        case relaxed
        case onTrack
        case accelerate
        case dueToday

        public var label: String {
            switch self {
            case .relaxed: "进度充裕"
            case .onTrack: "稳步推进"
            case .accelerate: "建议加速"
            case .dueToday: "今日冲刺"
            }
        }
    }

    public var goalTitle: String
    public var daysLeft: Int
    public var remainingNewCards: Int
    public var dueReviewCards: Int
    public var recommendedDailyNew: Int
    public var recommendedDailyTotal: Int
    public var pace: Pace

    public static func compute(
        goalTitle: String,
        targetDate: Date,
        remainingNewCards: Int,
        dueReviewCards: Int,
        currentDailyNewLimit: Int = 20,
        now: Date = .now
    ) -> ExamStudyQuotaPlan {
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: now)
        let startTarget = cal.startOfDay(for: targetDate)
        let rawDays = cal.dateComponents([.day], from: startToday, to: startTarget).day ?? 0
        let daysLeft = max(0, rawDays)

        let cleanNew = max(0, remainingNewCards)
        let cleanDue = max(0, dueReviewCards)
        let recNew: Int
        if daysLeft == 0 {
            recNew = cleanNew
        } else {
            // Reserve ~15% buffer days before exam for pure review consolidation when > 7 days remain.
            let studyDays = daysLeft > 7 ? max(1, Int(Double(daysLeft) * 0.85)) : daysLeft
            recNew = cleanNew == 0 ? 0 : max(1, Int(ceil(Double(cleanNew) / Double(studyDays))))
        }
        let recTotal = recNew + cleanDue
        let pace: Pace
        if daysLeft == 0 {
            pace = .dueToday
        } else if recNew <= max(5, currentDailyNewLimit / 2) {
            pace = .relaxed
        } else if recNew <= currentDailyNewLimit {
            pace = .onTrack
        } else {
            pace = .accelerate
        }

        return ExamStudyQuotaPlan(
            goalTitle: goalTitle,
            daysLeft: daysLeft,
            remainingNewCards: cleanNew,
            dueReviewCards: cleanDue,
            recommendedDailyNew: recNew,
            recommendedDailyTotal: recTotal,
            pace: pace
        )
    }
}

// MARK: - Shared Ecosystem Snapshot (WidgetKit & Share Extension) (`v0.18.0`)

public struct SharedWidgetTodo: Sendable, Codable, Hashable, Identifiable {
    public var id: UUID
    public var title: String
    public var isCompleted: Bool

    public init(id: UUID, title: String, isCompleted: Bool) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
    }
}

public struct SharedWidgetSnapshot: Sendable, Codable, Hashable {
    public var dueCardCount: Int
    public var newCardCount: Int
    public var streakDays: Int
    public var totalCheckInDays: Int
    public var levelNumber: Int
    public var levelTitle: String
    public var levelHexColor: UInt32
    public var countdownTitle: String?
    public var countdownDaysLeft: Int?
    public var todos: [SharedWidgetTodo]
    public var updatedAt: Date

    public init(
        dueCardCount: Int = 0,
        newCardCount: Int = 0,
        streakDays: Int = 0,
        totalCheckInDays: Int = 0,
        levelNumber: Int = 1,
        levelTitle: String = "Lv.1",
        levelHexColor: UInt32 = 0x1E6FB8,
        countdownTitle: String? = nil,
        countdownDaysLeft: Int? = nil,
        todos: [SharedWidgetTodo] = [],
        updatedAt: Date = .now
    ) {
        self.dueCardCount = dueCardCount
        self.newCardCount = newCardCount
        self.streakDays = streakDays
        self.totalCheckInDays = totalCheckInDays
        self.levelNumber = levelNumber
        self.levelTitle = levelTitle
        self.levelHexColor = levelHexColor
        self.countdownTitle = countdownTitle
        self.countdownDaysLeft = countdownDaysLeft
        self.todos = todos
        self.updatedAt = updatedAt
    }
}

public struct SharedInboxItem: Sendable, Codable, Hashable, Identifiable {
    public enum Destination: String, Sendable, Codable, Hashable {
        case inboxMindMap
        case standaloneCard
    }

    public var id: UUID
    public var title: String
    public var body: String
    public var sourceURL: String?
    public var destination: Destination
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        body: String = "",
        sourceURL: String? = nil,
        destination: Destination = .inboxMindMap,
        createdAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.sourceURL = sourceURL
        self.destination = destination
        self.createdAt = createdAt
    }
}

// MARK: - Hashtag Extraction for Mind Map Filter View (`v0.21.0`)

extension InlineRichText {
    /// Extracts unique `#tag` labels (CJK/alphanumeric/underscore/hyphen) from node content or notes.
    public static func extractHashtags(_ raw: String) -> [String] {
        guard raw.contains("#") else { return [] }
        let pattern = #"(?:^|\s)#([\p{L}\p{N}_\-]{1,24})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = raw as NSString
        var seen = Set<String>()
        var ordered: [String] = []
        for m in regex.matches(in: raw, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
            let tag = ns.substring(with: m.range(at: 1))
            if !tag.isEmpty, seen.insert(tag).inserted {
                ordered.append(tag)
            }
        }
        return ordered
    }
}

// MARK: - Free-Floating Canvas Topics (`v0.21.0`)

public struct MindMapFloatingTopic: Sendable, Codable, Hashable, Identifiable {
    public var id: String
    public var documentID: RowID
    public var title: String
    public var note: String
    public var stageX: Double
    public var stageY: Double
    public var colorHex: UInt32
    public var updatedAt: TimeInterval

    public init(
        id: String = UUID().uuidString,
        documentID: RowID,
        title: String = "悬浮主题",
        note: String = "",
        stageX: Double,
        stageY: Double,
        colorHex: UInt32 = 0x4F46E5,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.documentID = documentID
        self.title = title
        self.note = note
        self.stageX = stageX
        self.stageY = stageY
        self.colorHex = colorHex
        self.updatedAt = updatedAt
    }
}

// MARK: - Active Recall Type-in Answer Character-Level Diff Engine (`v0.21.0`)

public struct AnswerDiffSegment: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case matched
        case extra   // typed by user but not in expected answer (red strikethrough)
        case missing // expected in answer but missed by user (amber/green hint)
    }

    public var id: Int
    public var kind: Kind
    public var text: String

    public init(id: Int, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

public struct AnswerDiffResult: Sendable, Hashable {
    public var segments: [AnswerDiffSegment]
    public var accuracy: Double // 0.0 ... 1.0
    public var isExactMatch: Bool

    public init(segments: [AnswerDiffSegment], accuracy: Double, isExactMatch: Bool) {
        self.segments = segments
        self.accuracy = accuracy
        self.isExactMatch = isExactMatch
    }
}

public enum AnswerDiffEngine {
    /// Computes a character-level LCS diff between the user's typed answer and the expected answer,
    /// ignoring leading/trailing whitespace and case differences for Latin letters.
    public static func compare(typed rawTyped: String, expected rawExpected: String) -> AnswerDiffResult {
        let typedNorm = rawTyped.trimmingCharacters(in: .whitespacesAndNewlines)
        let expNorm = rawExpected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expNorm.isEmpty else {
            return AnswerDiffResult(segments: [], accuracy: typedNorm.isEmpty ? 1.0 : 0.0, isExactMatch: typedNorm.isEmpty)
        }
        if typedNorm.lowercased() == expNorm.lowercased() {
            return AnswerDiffResult(
                segments: [AnswerDiffSegment(id: 0, kind: .matched, text: expNorm)],
                accuracy: 1.0,
                isExactMatch: true
            )
        }

        // Cap character arrays at 220 chars so O(N*M) LCS stays sub-millisecond even on long essays.
        let a = Array(typedNorm.prefix(220))
        let b = Array(expNorm.prefix(220))
        let n = a.count
        let m = b.count

        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            let ca = String(a[i]).lowercased()
            for j in stride(from: m - 1, through: 0, by: -1) {
                if ca == String(b[j]).lowercased() {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }

        var rawRuns: [(AnswerDiffSegment.Kind, Character)] = []
        var i = 0
        var j = 0
        var matchedCount = 0
        while i < n && j < m {
            if String(a[i]).lowercased() == String(b[j]).lowercased() {
                rawRuns.append((.matched, b[j]))
                matchedCount += 1
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                rawRuns.append((.extra, a[i]))
                i += 1
            } else {
                rawRuns.append((.missing, b[j]))
                j += 1
            }
        }
        while i < n { rawRuns.append((.extra, a[i])); i += 1 }
        while j < m { rawRuns.append((.missing, b[j])); j += 1 }

        // Coalesce adjacent runs of the same kind
        var segments: [AnswerDiffSegment] = []
        for (kind, ch) in rawRuns {
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1].text.append(ch)
            } else {
                segments.append(AnswerDiffSegment(id: segments.count, kind: kind, text: String(ch)))
            }
        }
        let denom = max(1, max(n, m))
        let accuracy = Double(matchedCount) / Double(denom)
        return AnswerDiffResult(segments: segments, accuracy: accuracy, isExactMatch: false)
    }
}

