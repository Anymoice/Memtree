import Foundation

// MARK: - Inline Rich Text & Bidirectional Wiki-Links (`v0.18.0`)

/// A single styled run inside a node's text (partial bold, highlighter, custom color, wiki-link, or cloze).
public struct InlineRichSpan: Sendable, Hashable {
    public var text: String
    public var isBold: Bool
    public var isHighlight: Bool
    public var hexColor: UInt32?
    public var wikiLinkTargetNodeID: RowID?
    public var wikiLinkTitle: String?
    public var clozeOrdinal: Int?

    public init(
        text: String,
        isBold: Bool = false,
        isHighlight: Bool = false,
        hexColor: UInt32? = nil,
        wikiLinkTargetNodeID: RowID? = nil,
        wikiLinkTitle: String? = nil,
        clozeOrdinal: Int? = nil
    ) {
        self.text = text
        self.isBold = isBold
        self.isHighlight = isHighlight
        self.hexColor = hexColor
        self.wikiLinkTargetNodeID = wikiLinkTargetNodeID
        self.wikiLinkTitle = wikiLinkTitle
        self.clozeOrdinal = clozeOrdinal
    }
}

/// Supported inline partial formatting operations for selected substrings in a node.
public enum InlineRichStyleKind: Sendable, Hashable {
    case bold
    case highlight
    case color(UInt32)
    case cloze
}

/// Lightweight, zero-overhead parser and formatter for inline node rich text, clozes, and `[[...]]` wiki-links.
public enum InlineRichText {

    /// Fast check whether a string contains any inline markup tokens.
    public static func containsInlineMarkup(_ raw: String) -> Bool {
        raw.contains("**") || raw.contains("==") || raw.contains("<c:#") || raw.contains("[[") || raw.contains("{{c")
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

            // 2. Partial highlight: ==text==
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

            // 3. Partial foreground color: <c:#RRGGBB>text</c>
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

            // 4. Bidirectional wiki-link: [[Title|nodeID]] or [[Title]]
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

            // 5. Cloze deletion: {{c1::answer}} or {{c1::answer::hint}}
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
        case .highlight:
            if selected.hasPrefix("=="), selected.hasSuffix("=="), selected.count > 4 {
                wrapped = String(selected.dropFirst(2).dropLast(2))
            } else {
                wrapped = "==\(selected)=="
            }
        case .color(let hex):
            let hexCode = String(format: "%06X", hex & 0xFFFFFF)
            wrapped = "<c:#\(hexCode)>\(selected)</c>"
        case .cloze:
            let nextOrdinal = nextClozeOrdinal(in: text)
            wrapped = "{{c\(nextOrdinal)::\(selected)}}"
        }

        let replaced = ns.replacingCharacters(in: targetRange, with: wrapped)
        let newCursor = targetRange.location + (wrapped as NSString).length
        return (replaced, newCursor)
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
        levelTitle: String = "厦大蓝",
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
