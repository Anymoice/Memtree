import Foundation

// MARK: - Node formatting

/// Node-level character style (applies to the whole node text in the outline
/// and the mind map). Stored as an integer bit mask in `outline_nodes.text_style`.
public struct NodeTextStyle: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let bold = NodeTextStyle(rawValue: 1 << 0)
    public static let italic = NodeTextStyle(rawValue: 1 << 1)
    public static let underline = NodeTextStyle(rawValue: 1 << 2)
    public static let strikethrough = NodeTextStyle(rawValue: 1 << 3)

    public static let all: [NodeTextStyle] = [.bold, .italic, .underline, .strikethrough]
}

/// Named palette slot for node text colour / highlight / group / relation.
public enum NodeColor: String, Codable, Sendable, CaseIterable, Hashable {
    case red, orange, yellow, green, teal, blue, purple, gray
}

/// Heading level of a node: 0 = body text, 1…3 = H1…H3.
public enum NodeHeading {
    public static let range = 0...3
    public static func clamp(_ level: Int) -> Int { min(max(level, range.lowerBound), range.upperBound) }
}

/// Automatic sequence numbering applied by a parent node to its children (schema v5).
public enum NodeNumbering: String, Codable, Sendable, CaseIterable, Hashable {
    case none
    /// `1. 2. 3.`
    case numeric
    /// `1.1 / 1.2 / 1.2.1`
    case hierarchical
    /// `① ② ③`
    case circled
    /// `A. B. C.`
    case alpha
    /// `Ⅰ. Ⅱ. Ⅲ.`
    case roman

    /// Formats a 0-based sibling index according to this numbering style.
    public func format(index: Int) -> String {
        let n = max(1, index + 1)
        switch self {
        case .none:
            return ""
        case .numeric:
            return "\(n)."
        case .hierarchical:
            return "\(n)"
        case .circled:
            let circledGlyphs = ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩",
                                 "⑪", "⑫", "⑬", "⑭", "⑮", "⑯", "⑰", "⑱", "⑲", "⑳"]
            return n <= circledGlyphs.count ? circledGlyphs[n - 1] : "(\(n))"
        case .alpha:
            var value = n
            var chars: [Character] = []
            while value > 0 {
                let rem = (value - 1) % 26
                chars.insert(Character(UnicodeScalar(65 + rem)!), at: 0)
                value = (value - 1) / 26
            }
            return String(chars) + "."
        case .roman:
            return Self.romanNumeral(n) + "."
        }
    }

    private static func romanNumeral(_ number: Int) -> String {
        let pairs: [(Int, String)] = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"),
            (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
            (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"),
        ]
        var rem = min(max(number, 1), 3999)
        var out = ""
        for (v, sym) in pairs {
            while rem >= v {
                out += sym
                rem -= v
            }
        }
        return out
    }
}

/// XMind-style icon / marker attached to a node (schema v5).
public enum NodeMarker: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    // Priority (exclusive group)
    case p1, p2, p3, p4, p5
    // Task progress (exclusive group)
    case prog0, prog25, prog50, prog75, prog100
    // Symbols & flags (combinable)
    case star, fire, heart, idea, question, warning, flagRed, flagBlue, pin, book

    public var id: String { rawValue }

    public enum Category: String, Sendable, CaseIterable {
        case priority
        case progress
        case symbol
    }

    public var category: Category {
        switch self {
        case .p1, .p2, .p3, .p4, .p5: .priority
        case .prog0, .prog25, .prog50, .prog75, .prog100: .progress
        default: .symbol
        }
    }

    /// Priority and progress markers replace other markers in the same category.
    public var isExclusiveInCategory: Bool {
        category == .priority || category == .progress
    }

    public static func parse(_ csv: String) -> [NodeMarker] {
        guard !csv.isEmpty else { return [] }
        var seen = Set<NodeMarker>()
        return csv.split(separator: ",")
            .compactMap { NodeMarker(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
    }

    public static func encode(_ markers: [NodeMarker]) -> String {
        markers.map(\.rawValue).joined(separator: ",")
    }

    public static func toggled(_ marker: NodeMarker, in current: [NodeMarker]) -> [NodeMarker] {
        var result = current
        if let idx = result.firstIndex(of: marker) {
            result.remove(at: idx)
            return result
        }
        if marker.isExclusiveInCategory {
            result.removeAll { $0.category == marker.category }
        }
        // Keep priority & progress ahead of general symbols for clean visual order.
        result.append(marker)
        return result.sorted { a, b in
            let rank: (Category) -> Int = {
                switch $0 { case .priority: 0; case .progress: 1; case .symbol: 2 }
            }
            if rank(a.category) != rank(b.category) { return rank(a.category) < rank(b.category) }
            return false
        }
    }
}

/// Permitted custom width clamp for resizable mind-map nodes.
public enum NodeWidth {
    public static let min = 80
    public static let max = 640
    public static func clamp(_ width: Int) -> Int { Swift.min(Swift.max(width, min), max) }
}

// MARK: - Mind map presentation & XMind annotations (per document)

/// Overall shape of the mind map.
public enum MapStructure: String, Codable, Sendable, CaseIterable, Hashable {
    /// Root in the centre, branches split to both sides.
    case balanced
    /// Root on the left, branches grow to the right (logic chart).
    case right
    /// Root on the right, branches grow to the left.
    case left
    /// Root on top, branches grow downwards (organisation chart).
    case down
    /// Root on top-left, descendants listed in indented columns below (directory tree).
    case tree
}

/// How parent → child connectors are drawn.
public enum MapEdgeStyle: String, Codable, Sendable, CaseIterable, Hashable {
    case curve
    case elbow
    case straight
    case tapered
}

/// Built-in colour themes for the mind map (fresh light & coordinated dark palettes).
public enum MapTheme: String, Codable, Sendable, CaseIterable, Hashable {
    case ocean, mint, mist, meadow, lemon, lavender, sakura, amber, ink, dusk
}

/// Cross-branch curved arrow reference between any two nodes (XMind Relationship).
public struct MindMapRelation: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var fromNodeID: RowID
    public var toNodeID: RowID
    public var label: String
    public var color: NodeColor
    /// Perpendicular arc factor (default `0.26`).
    public var curvature: Double

    public init(
        id: String = UUID().uuidString,
        fromNodeID: RowID,
        toNodeID: RowID,
        label: String = "",
        color: NodeColor = .orange,
        curvature: Double = 0.26
    ) {
        self.id = id
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.label = label
        self.color = color
        self.curvature = curvature
    }
}

/// Rounded boundary callout grouping one or more nodes/subtrees (XMind Boundary).
public struct MindMapGroup: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var nodeIDs: [RowID]
    public var includeSubtrees: Bool
    public var title: String
    public var color: NodeColor

    public init(
        id: String = UUID().uuidString,
        nodeIDs: [RowID],
        includeSubtrees: Bool = true,
        title: String = "",
        color: NodeColor = .blue
    ) {
        self.id = id
        self.nodeIDs = nodeIDs
        self.includeSubtrees = includeSubtrees
        self.title = title
        self.color = color
    }
}

// MARK: - Paste-Filtered Typing Character Counter

/// Estimates genuinely typed characters between two snapshots of a text field,
/// distinguishing human typing (including CJK IME commits) from large pasted blocks.
public enum EditCharacterCounter {
    /// Maximum instantaneous non-whitespace character delta counted when no IME composition was active.
    public static let maxSingleTypingBurst = 10
    /// Maximum single IME phrase commit counted as genuine typing.
    public static let maxSingleIMECommit = 18

    /// Returns the number of newly typed non-whitespace characters from `old` to `new`,
    /// or `0` for deletions, formatting, explicit pastes, or large pasted text blocks.
    public static func typedDelta(
        from old: String,
        to new: String,
        isExplicitPaste: Bool = false,
        hadMarkedIME: Bool = false
    ) -> Int {
        guard !isExplicitPaste, old != new else { return 0 }
        let a = Array(old)
        let b = Array(new)

        var prefix = 0
        let minCount = min(a.count, b.count)
        while prefix < minCount && a[prefix] == b[prefix] {
            prefix += 1
        }

        var suffix = 0
        let maxSuffix = min(a.count - prefix, b.count - prefix)
        while suffix < maxSuffix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }

        let inserted = b[prefix..<(b.count - suffix)]
        let removedCount = a.count - prefix - suffix
        guard !inserted.isEmpty else { return 0 }

        let meaningful = inserted.filter { !$0.isWhitespace && !$0.isNewline }.count
        guard meaningful > 0 else { return 0 }

        // Multi-line atomic insertions with text are pasted blocks.
        if inserted.contains(where: \.isNewline) && meaningful > 2 {
            return 0
        }

        // Replacing a large selection at once without IME is a paste-over.
        if removedCount > 16 && meaningful > 6 && !hadMarkedIME {
            return 0
        }

        let cap = hadMarkedIME ? maxSingleIMECommit : maxSingleTypingBurst
        if meaningful > cap {
            return 0
        }
        return meaningful
    }
}
