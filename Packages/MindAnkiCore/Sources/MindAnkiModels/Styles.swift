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

/// Heading level of a node: 0 = body text (`T`), 1…4 = `H1`…`H4`.
public enum NodeHeading {
    public static let range = 0...4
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

/// XMind-style icon / color dot / priority / progress / sticker attached to a node (schema v5 / v8).
public enum NodeMarker: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    // 7-colour hue dots matching reference palette (exclusive group: 7)
    case dotRed, dotOrange, dotYellow, dotGreen, dotBlue, dotPurple, dotGray
    // Priority 1–7 in matching 7-colour palette (exclusive group: 7)
    case p1, p2, p3, p4, p5, p6, p7
    // Task progress & status (exclusive group: 7)
    case prog0, prog25, prog50, prog75, prog100, progPause, progCancel
    // 7-colour flags & 20 rich study/logic symbols (combinable: 27)
    case flagRed, flagOrange, flagYellow, flagGreen, flagBlue, flagPurple, flagGray
    case star, fire, heart, idea, question, warning, pin, book
    case bolt, tag, bell, clock, target, crown, key, link, thumbsUp, brain, bookmark, formula
    // Illustrated colorful stickers (combinable: 16)
    case stickerTrophy, stickerRocket, stickerTarget, stickerBulb
    case stickerMedal, stickerFire, stickerSparkles, stickerBook
    case stickerPencil, stickerMagnifier, stickerPuzzle, stickerCompass
    case stickerAlarm, stickerClover, stickerGem, stickerCheck

    public var id: String { rawValue }

    public enum Category: String, Sendable, CaseIterable {
        case colorDot
        case priority
        case progress
        case symbol
        case sticker
    }

    public var category: Category {
        switch self {
        case .dotRed, .dotOrange, .dotYellow, .dotGreen, .dotBlue, .dotPurple, .dotGray:
            .colorDot
        case .p1, .p2, .p3, .p4, .p5, .p6, .p7:
            .priority
        case .prog0, .prog25, .prog50, .prog75, .prog100, .progPause, .progCancel:
            .progress
        case .stickerTrophy, .stickerRocket, .stickerTarget, .stickerBulb,
             .stickerMedal, .stickerFire, .stickerSparkles, .stickerBook,
             .stickerPencil, .stickerMagnifier, .stickerPuzzle, .stickerCompass,
             .stickerAlarm, .stickerClover, .stickerGem, .stickerCheck:
            .sticker
        default:
            .symbol
        }
    }

    public static func markers(in category: Category) -> [NodeMarker] {
        allCases.filter { $0.category == category }
    }

    /// Colour-dot, priority, and progress markers replace other markers in the same category.
    public var isExclusiveInCategory: Bool {
        category == .colorDot || category == .priority || category == .progress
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
        result.append(marker)
        return result.sorted { a, b in
            let rank: (Category) -> Int = {
                switch $0 {
                case .colorDot: 0
                case .priority: 1
                case .progress: 2
                case .symbol: 3
                case .sticker: 4
                }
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

/// Structural category in the `[ 结构 | 配色 ]` appearance inspector.
public enum MapStructureCategory: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case mindMap
    case logicChart
    case orgChart
    case timeline
    case treeChart

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mindMap: "思维导图"
        case .logicChart: "逻辑图"
        case .orgChart: "组织结构图"
        case .timeline: "时间轴"
        case .treeChart: "树形图"
        }
    }

    public var structures: [MapStructure] {
        switch self {
        case .mindMap: [.balanced]
        case .logicChart: [.right, .left]
        case .orgChart: [.down, .up]
        case .timeline: [.timelineHorizontal, .timelineVertical]
        case .treeChart: [.tree, .treeLeft]
        }
    }
}

/// Overall layout geometry of the mind map (9 layout directions across 5 categories).
public enum MapStructure: String, Codable, Sendable, CaseIterable, Hashable {
    /// Root in the centre, branches split to both sides.
    case balanced
    /// Root on the left, branches grow to the right (logic chart).
    case right
    /// Root on the right, branches grow to the left (logic chart).
    case left
    /// Root on top, branches grow downwards (organisation chart).
    case down
    /// Root at bottom, branches grow upwards (upward organisation chart).
    case up
    /// Root on left, milestones along horizontal axis with alternating top/bottom sub-branches.
    case timelineHorizontal
    /// Root on top, milestones along vertical axis with right-hand sub-branches.
    case timelineVertical
    /// Root on top-left, descendants indented downwards to the right (`tree` kept for DB compatibility).
    case tree
    /// Root on top-right, descendants indented downwards to the left.
    case treeLeft

    public var category: MapStructureCategory {
        switch self {
        case .balanced: .mindMap
        case .right, .left: .logicChart
        case .down, .up: .orgChart
        case .timelineHorizontal, .timelineVertical: .timeline
        case .tree, .treeLeft: .treeChart
        }
    }

    public static func compatible(rawValue: String) -> MapStructure {
        if let exact = MapStructure(rawValue: rawValue) { return exact }
        switch rawValue {
        case "treeRight": return .tree
        default: return .balanced
        }
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// Node container silhouette paired with every `MapStructure` & `MapEdgeStyle`.
public enum MapNodeShape: String, Codable, Sendable, CaseIterable, Hashable {
    /// Subtle rounded rectangle box (`圆角矩形`).
    case roundedRect
    /// Full stadium capsule pill (`胶囊圆框`).
    case capsule

    public static func compatible(rawValue: String) -> MapNodeShape {
        MapNodeShape(rawValue: rawValue) ?? .roundedRect
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// How parent → child connectors are drawn (3 columns in structure gallery).
public enum MapEdgeStyle: String, Codable, Sendable, CaseIterable, Hashable {
    /// Column 1: crisp 90° right-angle bracket (`直角折线`).
    case orthogonal
    /// Column 2: rounded-corner bracket (`圆角折线`, keeps `"elbow"` raw value).
    case elbow
    /// Column 3: smooth S-curve branching from junction (`柔和曲线`, keeps `"curve"` raw value).
    case curve

    public static func compatible(rawValue: String) -> MapEdgeStyle {
        if let exact = MapEdgeStyle(rawValue: rawValue) { return exact }
        switch rawValue {
        case "straight": return .orthogonal
        case "tapered": return .curve
        default: return .elbow
        }
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// One visual structure card in the 54-item `[ 结构 ]` gallery (`9 structures × 2 node shapes × 3 edge styles`).
public struct MapStructurePreset: Sendable, Hashable, Identifiable {
    public var structure: MapStructure
    public var nodeShape: MapNodeShape
    public var edgeStyle: MapEdgeStyle

    public init(structure: MapStructure, nodeShape: MapNodeShape, edgeStyle: MapEdgeStyle) {
        self.structure = structure
        self.nodeShape = nodeShape
        self.edgeStyle = edgeStyle
    }

    public var id: String { "\(structure.rawValue)-\(nodeShape.rawValue)-\(edgeStyle.rawValue)" }

    /// Ordered connector columns: Col 1 = 直角折线, Col 2 = 圆角折线, Col 3 = 柔和曲线.
    public static let columnEdges: [MapEdgeStyle] = [.orthogonal, .elbow, .curve]

    public static func presets(in category: MapStructureCategory) -> [MapStructurePreset] {
        var result: [MapStructurePreset] = []
        for s in category.structures {
            for shape in MapNodeShape.allCases {
                for edge in columnEdges {
                    result.append(MapStructurePreset(structure: s, nodeShape: shape, edgeStyle: edge))
                }
            }
        }
        return result
    }

    public static var allPresets: [MapStructurePreset] {
        MapStructureCategory.allCases.flatMap { presets(in: $0) }
    }
}

/// Rebuilt Light / Dark colour theme system for mind maps (with legacy raw-value migration).
public enum MapTheme: String, Codable, Sendable, CaseIterable, Hashable {
    // Minimalist Light (`简约` — pure white canvas, clean underline hierarchy)
    case pureLine
    case clearFrame
    case plainPage
    // Tinted Light (`浅色` — 6 soft paper & pastel hierarchy themes)
    case inkDraft
    case warmPaper
    case mistSlate
    case breezeGreen
    case pulseCoral
    case voyageBlue
    // Dark (`深色` — 6 high-contrast nocturnal hierarchy themes)
    case focusNight
    case deepDive
    case nightChart
    case secretForest
    case volcano
    case dreamLake

    public enum Tier: String, Sendable, CaseIterable, Hashable {
        case minimal
        case light
        case dark

        public var title: String {
            switch self {
            case .minimal: "简约"
            case .light: "浅色"
            case .dark: "深色"
            }
        }
    }

    public static let defaultTheme: MapTheme = .mistSlate

    public var tier: Tier {
        switch self {
        case .pureLine, .clearFrame, .plainPage:
            .minimal
        case .inkDraft, .warmPaper, .mistSlate, .breezeGreen, .pulseCoral, .voyageBlue:
            .light
        case .focusNight, .deepDive, .nightChart, .secretForest, .volcano, .dreamLake:
            .dark
        }
    }

    public var isDarkTheme: Bool { tier == .dark }

    public static func themes(in tier: Tier) -> [MapTheme] {
        allCases.filter { $0.tier == tier }
    }

    /// Maps both current raw values and any pre-v0.12 legacy theme identifiers without data loss.
    public static func compatible(rawValue: String) -> MapTheme {
        if let exact = MapTheme(rawValue: rawValue) { return exact }
        switch rawValue {
        case "underline": return .pureLine
        case "capsule", "ink": return .plainPage
        case "ocean": return .voyageBlue
        case "mint", "meadow": return .breezeGreen
        case "mist": return .mistSlate
        case "lemon", "amber", "sakura": return .pulseCoral
        case "lavender": return .warmPaper
        case "dusk", "midnight": return .deepDive
        default: return .mistSlate
        }
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// Validates and inspects `#RRGGBB` custom canvas background hex strings.
public enum HexColorValidator {
    /// Normalises `hex` to uppercase `#RRGGBB`, or returns `nil` when empty/invalid.
    public static func normalize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.hasPrefix("0X") { cleaned.removeFirst(2) }
        guard cleaned.count == 6,
              cleaned.allSatisfy({ $0.isHexDigit }) else { return nil }
        return "#\(cleaned)"
    }

    public static func rgb(_ raw: String) -> (r: Double, g: Double, b: Double)? {
        guard let norm = normalize(raw) else { return nil }
        let hex = String(norm.dropFirst())
        guard let val = UInt32(hex, radix: 16) else { return nil }
        return (
            Double((val >> 16) & 0xFF) / 255.0,
            Double((val >> 8) & 0xFF) / 255.0,
            Double(val & 0xFF) / 255.0
        )
    }

    /// Relative luminance dark check (`true` when background requires light glass & light foreground).
    public static func isDark(_ raw: String) -> Bool? {
        guard let c = rgb(raw) else { return nil }
        let lum = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        return lum < 0.46
    }
}

/// Cross-branch cubic Bézier arrow reference between any two nodes with draggable control points & text description.
public struct MindMapRelation: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var fromNodeID: RowID
    public var toNodeID: RowID
    public var label: String
    public var color: NodeColor
    /// Default perpendicular arc factor when custom 2D control offsets are unset (`0.26`).
    public var curvature: Double
    /// Optional 2D cubic Bézier control point 1 offset relative to the source node centre.
    public var control1DX: Double?
    public var control1DY: Double?
    /// Optional 2D cubic Bézier control point 2 offset relative to the target node centre.
    public var control2DX: Double?
    public var control2DY: Double?

    public init(
        id: String = UUID().uuidString,
        fromNodeID: RowID,
        toNodeID: RowID,
        label: String = "",
        color: NodeColor = .orange,
        curvature: Double = 0.26,
        control1DX: Double? = nil,
        control1DY: Double? = nil,
        control2DX: Double? = nil,
        control2DY: Double? = nil
    ) {
        self.id = id
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.label = label
        self.color = color
        self.curvature = curvature
        self.control1DX = control1DX
        self.control1DY = control1DY
        self.control2DX = control2DX
        self.control2DY = control2DY
    }

    public var hasCustomControl1: Bool {
        control1DX != nil && control1DY != nil
    }

    public var hasCustomControl2: Bool {
        control2DX != nil && control2DY != nil
    }

    public var hasCustomControlPoints: Bool {
        hasCustomControl1 || hasCustomControl2
    }

    public mutating func resetControlPoints() {
        control1DX = nil
        control1DY = nil
        control2DX = nil
        control2DY = nil
    }
}

/// Rounded boundary callout OR XMind-style curly summary brace grouping one or more nodes/subtrees.
public struct MindMapGroup: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable, Hashable {
        /// Dashed rounded boundary rectangle around nodes/subtrees.
        case boundary
        /// XMind-style outer curly summary brace `}` with conclusion badge.
        case summary
    }

    public var id: String
    public var nodeIDs: [RowID]
    public var includeSubtrees: Bool
    public var title: String
    public var color: NodeColor
    public var kind: Kind

    public init(
        id: String = UUID().uuidString,
        nodeIDs: [RowID],
        includeSubtrees: Bool = true,
        title: String = "",
        color: NodeColor = .blue,
        kind: Kind = .boundary
    ) {
        self.id = id
        self.nodeIDs = nodeIDs
        self.includeSubtrees = includeSubtrees
        self.title = title
        self.color = color
        self.kind = kind
    }

    private enum CodingKeys: String, CodingKey {
        case id, nodeIDs, includeSubtrees, title, color, kind
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        nodeIDs = try c.decode([RowID].self, forKey: .nodeIDs)
        includeSubtrees = try c.decodeIfPresent(Bool.self, forKey: .includeSubtrees) ?? true
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        color = try c.decodeIfPresent(NodeColor.self, forKey: .color) ?? .blue
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .boundary
    }
}

// MARK: - Inline Math, Node Image Media & Recall Diff Utilities

public struct RecallDiffSegment: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case matched
        case missing
        case extra
    }

    public var id = UUID()
    public var kind: Kind
    public var text: String

    public init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }

    public static func == (lhs: RecallDiffSegment, rhs: RecallDiffSegment) -> Bool {
        lhs.kind == rhs.kind && lhs.text == rhs.text
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(text)
    }
}

/// Pure-Swift utilities for extracting local node media (`![](filename.png)`),
/// typesetting inline LaTeX formulas (`$...$` / `\(...\)`) into legible Unicode math,
/// and computing character-level diff feedback for type-in flashcard recall.
public enum MathAndMediaFormatter {
    private static let imagePattern = #"!\[[^\]]*\]\(([^)\r\n]+)\)"#

    /// Extracts safe single-component media filenames referenced by `![alt](filename)` in `text`.
    public static func extractImageFilenames(_ text: String) -> [String] {
        guard text.contains("!["),
              let regex = try? NSRegularExpression(pattern: imagePattern) else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var out: [String] = []
        for match in regex.matches(in: text, range: nsRange) {
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: text) else { continue }
            let raw = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = raw.removingPercentEncoding ?? raw
            guard !decoded.isEmpty,
                  !decoded.contains("/"),
                  !decoded.contains("\\"),
                  !decoded.contains("..") else { continue }
            if seen.insert(decoded).inserted {
                out.append(decoded)
            }
        }
        return out
    }

    /// Removes `![alt](filename)` tokens so plain-text labels and TTS speech don't read raw filenames.
    public static func stripImageMarkdown(_ text: String) -> String {
        guard text.contains("![") else { return text }
        return text
            .replacingOccurrences(of: imagePattern, with: "", options: .regularExpression)
            .replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Converts inline LaTeX (`$$...$$`, `$...$`, `\(...\)`, `\[...\]`) into crisp Unicode math symbols.
    public static func formatInlineMath(_ text: String) -> String {
        guard text.contains("$") || text.contains("\\(") || text.contains("\\[") else { return text }
        var result = text
        let delimiters = [
            #"\$\$([^$\r\n]+)\$\$"#,
            #"\\\(([^\r\n]+?)\\\)"#,
            #"\\\[([^\r\n]+?)\\\]"#,
            #"(?<!\$)\$([^$\s][^$\r\n]*?)\$(?!\$)"#,
        ]
        for pattern in delimiters {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for match in matches.reversed() {
                guard match.numberOfRanges > 1,
                      let full = Range(match.range(at: 0), in: result),
                      let inner = Range(match.range(at: 1), in: result) else { continue }
                let converted = convertLatexBody(String(result[inner]))
                result.replaceSubrange(full, with: converted)
            }
        }
        return result
    }

    private static func convertLatexBody(_ raw: String) -> String {
        var s = raw
        // `\frac{a}{b}` -> `(a)/(b)` or `a/b`
        if let fracRegex = try? NSRegularExpression(pattern: #"\\frac\{([^{}]+)\}\{([^{}]+)\}"#) {
            let matches = fracRegex.matches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s))
            for m in matches.reversed() {
                if let full = Range(m.range(at: 0), in: s),
                   let num = Range(m.range(at: 1), in: s),
                   let den = Range(m.range(at: 2), in: s) {
                    let a = String(s[num]), b = String(s[den])
                    let lhs = a.count > 1 ? "(\(a))" : a
                    let rhs = b.count > 1 ? "(\(b))" : b
                    s.replaceSubrange(full, with: "\(lhs)⁄\(rhs)")
                }
            }
        }
        if let sqrtRegex = try? NSRegularExpression(pattern: #"\\sqrt\{([^{}]+)\}"#) {
            let matches = sqrtRegex.matches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s))
            for m in matches.reversed() {
                if let full = Range(m.range(at: 0), in: s),
                   let arg = Range(m.range(at: 1), in: s) {
                    let inner = String(s[arg])
                    s.replaceSubrange(full, with: inner.count > 1 ? "√(\(inner))" : "√\(inner)")
                }
            }
        }

        let symbolTable: [(String, String)] = [
            ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"), ("\\Leftrightarrow", "⇔"),
            ("\\rightarrow", "→"), ("\\leftarrow", "←"), ("\\leftrightarrow", "↔"), ("\\to", "→"),
            ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
            ("\\neq", "≠"), ("\\ne", "≠"), ("\\approx", "≈"), ("\\equiv", "≡"),
            ("\\pm", "±"), ("\\mp", "∓"), ("\\times", "×"), ("\\cdot", "·"), ("\\div", "÷"),
            ("\\infty", "∞"), ("\\partial", "∂"), ("\\nabla", "∇"), ("\\forall", "∀"), ("\\exists", "∃"),
            ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"), ("\\subseteq", "⊆"),
            ("\\cup", "∪"), ("\\cap", "∩"), ("\\emptyset", "∅"),
            ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"),
            ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"), ("\\Delta", "Δ"),
            ("\\epsilon", "ε"), ("\\theta", "θ"), ("\\Theta", "Θ"), ("\\lambda", "λ"), ("\\Lambda", "Λ"),
            ("\\mu", "μ"), ("\\pi", "π"), ("\\Pi", "Π"), ("\\rho", "ρ"),
            ("\\sigma", "σ"), ("\\Sigma", "Σ"), ("\\tau", "τ"), ("\\phi", "φ"), ("\\Phi", "Φ"),
            ("\\omega", "ω"), ("\\Omega", "Ω"),
        ]
        for (cmd, glyph) in symbolTable {
            s = s.replacingOccurrences(of: cmd, with: glyph)
        }

        let superscripts: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
            "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
            "n": "ⁿ", "i": "ⁱ", "x": "ˣ",
        ]
        let subscripts: [Character: Character] = [
            "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
            "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
            "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
            "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ",
            "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ",
            "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ",
        ]
        s = applyScriptMap(s, trigger: "^", table: superscripts)
        s = applyScriptMap(s, trigger: "_", table: subscripts)
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func applyScriptMap(_ input: String, trigger: Character, table: [Character: Character]) -> String {
        let chars = Array(input)
        var out: [Character] = []
        var i = 0
        while i < chars.count {
            if chars[i] == trigger, i + 1 < chars.count {
                if chars[i + 1] == "{", let close = chars[(i + 2)...].firstIndex(of: "}") {
                    let slice = chars[(i + 2)..<close]
                    if !slice.isEmpty, slice.allSatisfy({ table[$0] != nil }) {
                        out.append(contentsOf: slice.compactMap { table[$0] })
                        i = close + 1
                        continue
                    }
                } else if let mapped = table[chars[i + 1]] {
                    out.append(mapped)
                    i += 2
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return String(out)
    }

    /// Character-level LCS comparison between user's typed recall and the card's target answer.
    public static func diffRecall(typed: String, expected: String) -> (segments: [RecallDiffSegment], accuracy: Double) {
        let a = Array(typed.trimmingCharacters(in: .whitespacesAndNewlines))
        let b = Array(expected.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !b.isEmpty else { return ([], a.isEmpty ? 1 : 0) }
        if a.count > 240 || b.count > 240 {
            let exact = String(a).caseInsensitiveCompare(String(b)) == .orderedSame
            return ([RecallDiffSegment(kind: exact ? .matched : .missing, text: String(b))], exact ? 1 : 0)
        }
        let m = a.count, n = b.count
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                if String(a[i]).lowercased() == String(b[j]).lowercased() {
                    dp[i][j] = 1 + dp[i + 1][j + 1]
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        var raw: [(RecallDiffSegment.Kind, Character)] = []
        var i = 0, j = 0
        var matchedCount = 0
        while i < m && j < n {
            if String(a[i]).lowercased() == String(b[j]).lowercased() {
                raw.append((.matched, b[j]))
                matchedCount += 1
                i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                raw.append((.extra, a[i]))
                i += 1
            } else {
                raw.append((.missing, b[j]))
                j += 1
            }
        }
        while i < m { raw.append((.extra, a[i])); i += 1 }
        while j < n { raw.append((.missing, b[j])); j += 1 }

        var coalesced: [RecallDiffSegment] = []
        for (kind, ch) in raw {
            if let last = coalesced.last, last.kind == kind {
                coalesced[coalesced.count - 1].text.append(ch)
            } else {
                coalesced.append(RecallDiffSegment(kind: kind, text: String(ch)))
            }
        }
        let denom = Double(max(b.count, a.count))
        return (coalesced, denom == 0 ? 1 : Double(matchedCount) / denom)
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

// MARK: - Home Page Todo & Countdown Models

/// A daily checkable task item displayed on the Files home page `待办` card.
public struct HomeTodoItem: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var title: String
    public var isCompleted: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        createdAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.createdAt = createdAt
    }
}

/// Customizable target event countdown displayed on the Files home page `待办` card.
public struct HomeCountdownGoal: Sendable, Hashable, Codable {
    public var title: String
    public var targetDate: Date
    public var isEnabled: Bool

    public init(title: String, targetDate: Date, isEnabled: Bool = true) {
        self.title = title
        self.targetDate = targetDate
        self.isEnabled = isEnabled
    }

    /// Remaining calendar days from `now` to `targetDate` (0 when today, negative when past).
    public func remainingDays(from now: Date = .now, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: now)
        let end = calendar.startOfDay(for: targetDate)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}

// MARK: - Standalone Preset Flashcard Templates (No Mind Map Coupling)

/// Built-in preset card types available in「新建卡片」(stored strictly in standalone `isCardDeck == true` card decks).
public enum StandaloneCardKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case qa
    case cloze
    case multipleChoice
    case singleSided
    case vocabulary

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .qa: "问答题"
        case .cloze: "填空题"
        case .multipleChoice: "选择题"
        case .singleSided: "单面卡"
        case .vocabulary: "单词卡"
        }
    }

    public var subtitle: String {
        switch self {
        case .qa: "正面提问，翻面查看答案与解析"
        case .cloze: "在句子中挖空关键词进行回忆"
        case .multipleChoice: "支持单选与多选，复习时直接点选判分"
        case .singleSided: "知识要点速记，正面直读无需翻面"
        case .vocabulary: "单词、音标发音、词性释义、例句与助记"
        }
    }

    public var systemImage: String {
        switch self {
        case .qa: "questionmark.bubble"
        case .cloze: "rectangle.and.pencil.and.ellipsis"
        case .multipleChoice: "checklist"
        case .singleSided: "doc.richtext"
        case .vocabulary: "character.book.closed"
        }
    }
}

public struct StandaloneChoiceOption: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var text: String
    public var isCorrect: Bool

    public init(id: String = UUID().uuidString, text: String = "", isCorrect: Bool = false) {
        self.id = id
        self.text = text
        self.isCorrect = isCorrect
    }
}

/// Structured payload stored in `outline_nodes.card_template_json` for standalone preset flashcards.
public struct StandaloneCardPayload: Codable, Sendable, Hashable {
    public var kind: StandaloneCardKind
    // 1. QA / MultipleChoice / Cloze / SingleSided primary prompt
    public var prompt: String
    // 2. QA answer / SingleSided body / Vocabulary meaning
    public var answer: String
    // 3. Optional explanation / footnote / mnemonic
    public var explanation: String
    // 4. Multiple-choice options
    public var options: [StandaloneChoiceOption]
    public var allowsMultipleSelection: Bool
    // 5. Vocabulary fields
    public var phonetic: String
    public var exampleSentence: String
    public var exampleTranslation: String
    // 6. Optional `#tag` list (without leading `#`)
    public var tags: [String]

    public init(
        kind: StandaloneCardKind,
        prompt: String = "",
        answer: String = "",
        explanation: String = "",
        options: [StandaloneChoiceOption] = [],
        allowsMultipleSelection: Bool = false,
        phonetic: String = "",
        exampleSentence: String = "",
        exampleTranslation: String = "",
        tags: [String] = []
    ) {
        self.kind = kind
        self.prompt = prompt
        self.answer = answer
        self.explanation = explanation
        self.options = options
        self.allowsMultipleSelection = allowsMultipleSelection
        self.phonetic = phonetic
        self.exampleSentence = exampleSentence
        self.exampleTranslation = exampleTranslation
        self.tags = tags
    }

    public static func defaultOptions() -> [StandaloneChoiceOption] {
        [
            StandaloneChoiceOption(text: "", isCorrect: true),
            StandaloneChoiceOption(text: "", isCorrect: false),
            StandaloneChoiceOption(text: "", isCorrect: false),
            StandaloneChoiceOption(text: "", isCorrect: false),
        ]
    }

    public static func optionLetter(_ index: Int) -> String {
        let code = 65 + max(0, index % 26)
        return String(UnicodeScalar(code)!)
    }

    public var isValid: Bool {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .qa:
            return !p.isEmpty && !a.isEmpty
        case .cloze:
            return !p.isEmpty
        case .multipleChoice:
            let nonEmpty = options.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return !p.isEmpty && nonEmpty.count >= 2 && nonEmpty.contains(where: \.isCorrect)
        case .singleSided:
            return !p.isEmpty || !a.isEmpty
        case .vocabulary:
            return !p.isEmpty && !a.isEmpty
        }
    }

    /// Projects this structured card payload into `(content, note, qaMode)` for `OutlineNode`
    /// so FSRS scheduling, `#tag` indexing, browser search, and `.apkg` export work out of the box.
    public func projectedNodeFields() -> (content: String, note: String?, qaMode: QACardMode) {
        let cleanTags = tags
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# \t\r\n")) }
            .filter { !$0.isEmpty }
        let tagSuffix = cleanTags.isEmpty ? "" : " " + cleanTags.map { "#\($0)" }.joined(separator: " ")

        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let exp = explanation.trimmingCharacters(in: .whitespacesAndNewlines)

        switch kind {
        case .qa:
            var back = a
            if !exp.isEmpty {
                back += "\n\n解析：\(exp)"
            }
            return (p + tagSuffix, back.isEmpty ? nil : back, .note)

        case .cloze:
            var finalCloze = p
            if !finalCloze.contains("{{c") {
                if !a.isEmpty, let range = finalCloze.range(of: a) {
                    finalCloze.replaceSubrange(range, with: "{{c1::\(a)}}")
                } else if !a.isEmpty {
                    finalCloze += " {{c1::\(a)}}"
                } else {
                    finalCloze = "{{c1::\(finalCloze)}}"
                }
            }
            let noteText = exp.isEmpty ? nil : exp
            return (finalCloze + tagSuffix, noteText, .none)

        case .multipleChoice:
            let validOptions = options.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let optionLines = validOptions.enumerated().map { idx, opt in
                "\(Self.optionLetter(idx)). \(opt.text.trimmingCharacters(in: .whitespacesAndNewlines))"
            }
            let correctLetters = validOptions.enumerated().compactMap { idx, opt in
                opt.isCorrect ? Self.optionLetter(idx) : nil
            }.joined(separator: "、")
            let modeLabel = (allowsMultipleSelection || validOptions.filter(\.isCorrect).count > 1) ? "【多选】" : "【单选】"
            let front = "\(modeLabel)\(p)\n" + optionLines.joined(separator: "\n") + tagSuffix
            var back = "正确答案：\(correctLetters)"
            if !exp.isEmpty {
                back += "\n\n解析：\(exp)"
            }
            return (front, back, .note)

        case .singleSided:
            let heading = p.isEmpty ? String(a.prefix(40)) : p
            var bodyParts: [String] = []
            if !a.isEmpty { bodyParts.append(a) }
            if !exp.isEmpty { bodyParts.append(exp) }
            let back = bodyParts.isEmpty ? heading : bodyParts.joined(separator: "\n\n")
            return (heading + tagSuffix, back, .note)

        case .vocabulary:
            let phon = phonetic.trimmingCharacters(in: .whitespacesAndNewlines)
            let frontWord = phon.isEmpty ? p : "\(p)  /\(phon.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/"
            var backLines: [String] = [a]
            let ex = exampleSentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let exTr = exampleTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ex.isEmpty {
                backLines.append(exTr.isEmpty ? "例句：\(ex)" : "例句：\(ex)\n\(exTr)")
            }
            if !exp.isEmpty {
                backLines.append("助记：\(exp)")
            }
            return (frontWord + tagSuffix, backLines.joined(separator: "\n\n"), .note)
        }
    }

    public func encodedJSON() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decode(_ json: String?) -> StandaloneCardPayload? {
        guard let json, !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(StandaloneCardPayload.self, from: data)
    }
}
