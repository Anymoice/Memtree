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
    // 9-colour fresh hue dots (exclusive group: 9)
    case dotRed, dotOrange, dotYellow, dotGreen, dotTeal, dotBlue, dotIndigo, dotPurple, dotGray
    // Priority 1–9 in matching fresh 9-colour palette (exclusive group: 9)
    case p1, p2, p3, p4, p5, p6, p7, p8, p9
    // Task progress & status (exclusive group: 9)
    case prog0, prog25, prog50, prog75, prog100, progPause, progReview, progBlocked, progCancel
    // 9-colour flags & 20 rich study/logic symbols (combinable: 29)
    case flagRed, flagOrange, flagYellow, flagGreen, flagTeal, flagBlue, flagIndigo, flagPurple, flagGray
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
        case .dotRed, .dotOrange, .dotYellow, .dotGreen, .dotTeal, .dotBlue, .dotIndigo, .dotPurple, .dotGray:
            .colorDot
        case .p1, .p2, .p3, .p4, .p5, .p6, .p7, .p8, .p9:
            .priority
        case .prog0, .prog25, .prog50, .prog75, .prog100, .progPause, .progReview, .progBlocked, .progCancel:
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

    /// Compact Unicode/emoji glyph representing this marker/sticker/symbol in plain text cards.
    public var displayGlyph: String {
        switch self {
        case .dotRed: "🔴"
        case .dotOrange: "🟠"
        case .dotYellow: "🟡"
        case .dotGreen: "🟢"
        case .dotTeal: "🩵"
        case .dotBlue: "🔵"
        case .dotIndigo: "🟣"
        case .dotPurple: "💜"
        case .dotGray: "⚪️"
        case .p1: "1️⃣"
        case .p2: "2️⃣"
        case .p3: "3️⃣"
        case .p4: "4️⃣"
        case .p5: "5️⃣"
        case .p6: "6️⃣"
        case .p7: "7️⃣"
        case .p8: "8️⃣"
        case .p9: "9️⃣"
        case .prog0: "○"
        case .prog25: "◔"
        case .prog50: "◑"
        case .prog75: "◕"
        case .prog100: "●"
        case .progPause: "⏸"
        case .progReview: "🔍"
        case .progBlocked: "🚧"
        case .progCancel: "❌"
        case .flagRed, .flagOrange, .flagYellow, .flagGreen, .flagTeal, .flagBlue, .flagIndigo, .flagPurple, .flagGray: "🚩"
        case .star: "⭐"
        case .fire: "🔥"
        case .heart: "❤️"
        case .idea: "💡"
        case .question: "❓"
        case .warning: "⚠️"
        case .pin: "📌"
        case .book: "📖"
        case .bolt: "⚡"
        case .tag: "🏷️"
        case .bell: "🔔"
        case .clock: "⏰"
        case .target: "🎯"
        case .crown: "👑"
        case .key: "🔑"
        case .link: "🔗"
        case .thumbsUp: "👍"
        case .brain: "🧠"
        case .bookmark: "🔖"
        case .formula: "∑"
        case .stickerTrophy: "🏆"
        case .stickerRocket: "🚀"
        case .stickerTarget: "🎯"
        case .stickerBulb: "💡"
        case .stickerMedal: "🏅"
        case .stickerFire: "🔥"
        case .stickerSparkles: "✨"
        case .stickerBook: "📚"
        case .stickerPencil: "✏️"
        case .stickerMagnifier: "🔍"
        case .stickerPuzzle: "🧩"
        case .stickerCompass: "🧭"
        case .stickerAlarm: "⏰"
        case .stickerClover: "🍀"
        case .stickerGem: "💎"
        case .stickerCheck: "✅"
        }
    }

    public static func prefixString(for markers: [NodeMarker]) -> String {
        guard !markers.isEmpty else { return "" }
        return markers.map(\.displayGlyph).joined(separator: " ") + " "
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

/// How parent → child connectors are drawn (3 core gallery columns + petal radial & 3-segment geometric oblique).
public enum MapEdgeStyle: String, Codable, Sendable, CaseIterable, Hashable {
    /// Column 1: crisp 90° right-angle bracket (`直角折线`).
    case orthogonal
    /// Column 2: rounded-corner trunk & branch (`圆角树脉`, keeps `"elbow"` raw value).
    case elbow
    /// Column 3: smooth S-curve branching from junction (`经典曲线`, keeps `"curve"` raw value).
    case curve
    /// Organic radial petal arc emanating smoothly from topic center (`弧形花瓣`).
    case flower
    /// Clean 3-segment geometric diagonal polyline (`几何斜折`).
    case oblique

    public static func compatible(rawValue: String) -> MapEdgeStyle {
        if let exact = MapEdgeStyle(rawValue: rawValue) { return exact }
        switch rawValue {
        case "straight": return .orthogonal
        case "tapered": return .curve
        case "petal": return .flower
        default: return .elbow
        }
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// Optional endpoint marker drawn where a parent → child connector meets the child node.
public enum MapLineFinishStyle: String, Codable, Sendable, CaseIterable, Hashable {
    case none
    case arrow
    case triangle

    public var title: String {
        switch self {
        case .none: "无终点"
        case .arrow: "流向箭头"
        case .triangle: "实心三角"
        }
    }

    public static func compatible(rawValue: String) -> MapLineFinishStyle {
        MapLineFinishStyle(rawValue: rawValue) ?? .none
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// Dual layout kernel mode for subtree stacking (`tidy` non-layered contour vs `boundingBox` outer box).
public enum MapLayoutMode: String, Codable, Sendable, CaseIterable, Hashable {
    /// Van der Ploeg / Reingold-Tilford O(N) non-layered compact contour nesting (`紧凑轮廓`).
    case tidy
    /// Classic outer-bounding-box stacking (`宽松框排`).
    case boundingBox

    public var title: String {
        switch self {
        case .tidy: "紧凑轮廓"
        case .boundingBox: "标准框排"
        }
    }

    public static func compatible(rawValue: String) -> MapLayoutMode {
        MapLayoutMode(rawValue: rawValue) ?? .tidy
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// Curated named connector & structure presets pairing topology, connector geometry, and endpoint finish.
public struct MapNamedStructureSetting: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var edgeStyle: MapEdgeStyle
    public var lineFinish: MapLineFinishStyle

    public init(
        id: String,
        title: String,
        subtitle: String,
        edgeStyle: MapEdgeStyle,
        lineFinish: MapLineFinishStyle
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.edgeStyle = edgeStyle
        self.lineFinish = lineFinish
    }

    public static let builtins: [MapNamedStructureSetting] = [
        MapNamedStructureSetting(id: "classic_curve", title: "经典曲线", subtitle: "柔和三次曲线", edgeStyle: .curve, lineFinish: .none),
        MapNamedStructureSetting(id: "petal_flower", title: "弧形花瓣", subtitle: "中心花瓣发散", edgeStyle: .flower, lineFinish: .none),
        MapNamedStructureSetting(id: "rounded_trunk", title: "圆角树脉", subtitle: "主干圆角折线", edgeStyle: .elbow, lineFinish: .none),
        MapNamedStructureSetting(id: "clean_ortho", title: "简洁直角", subtitle: "标准直角折线", edgeStyle: .orthogonal, lineFinish: .none),
        MapNamedStructureSetting(id: "ortho_arrow", title: "直角箭头", subtitle: "带指向箭头", edgeStyle: .orthogonal, lineFinish: .arrow),
        MapNamedStructureSetting(id: "flow_triangle", title: "流程三角", subtitle: "实心三角终点", edgeStyle: .elbow, lineFinish: .triangle),
        MapNamedStructureSetting(id: "geo_oblique", title: "几何斜折", subtitle: "三段几何斜线", edgeStyle: .oblique, lineFinish: .none),
    ]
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

    public static func hexValue(_ raw: String) -> UInt32? {
        guard let norm = normalize(raw) else { return nil }
        return UInt32(norm.dropFirst(), radix: 16)
    }

    public static func formatHex(_ value: UInt32) -> String {
        String(format: "#%06X", value & 0xFFFFFF)
    }
}

// MARK: - 5-Layer Style Cascade & 7-Color Rainbow Branch Palettes + WCAG Auto-Contrast

/// Controls whether branch colours tint node card backgrounds by depth (`tinted`) or colour lines only (`line`).
public enum MapBranchColorMode: String, Codable, Sendable, CaseIterable, Hashable {
    /// Depth-1 solid saturated fill + high-contrast text; Depth-2 soft tinted card + subtle border (`分层润色`).
    case tinted
    /// Rainbow colours applied strictly to branch lines & underlines while node boxes keep theme surface (`仅线条着色`).
    case line

    public var title: String {
        switch self {
        case .tinted: "分层润色"
        case .line: "仅线条"
        }
    }

    public static func compatible(rawValue: String) -> MapBranchColorMode {
        MapBranchColorMode(rawValue: rawValue) ?? .tinted
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// Five semantic colour tokens for one primary branch (`i % 7`) in a rainbow scheme.
public struct RainbowBranchToken: Sendable, Hashable {
    public var solidBg: UInt32
    public var line: UInt32
    public var lightBg: UInt32
    public var lightBorder: UInt32
    public var lightText: UInt32

    public init(solidBg: UInt32, line: UInt32, lightBg: UInt32, lightBorder: UInt32, lightText: UInt32) {
        self.solidBg = solidBg
        self.line = line
        self.lightBg = lightBg
        self.lightBorder = lightBorder
        self.lightText = lightText
    }
}

/// Six curated 7-colour rainbow branch schemes (`Layer 3` in the 5-layer style cascade), or `.none` to follow `MapTheme` natively.
public enum MapRainbowScheme: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case none
    case sunnyRainbow
    case frostSlate
    case softCloud
    case mineralCinnabar
    case celadonGlaze
    case mistyRain

    public var id: String { rawValue }

    public static var activePalettes: [MapRainbowScheme] {
        [.sunnyRainbow, .frostSlate, .softCloud, .mineralCinnabar, .celadonGlaze, .mistyRain]
    }

    public var title: String {
        switch self {
        case .none: "单色主题"
        case .sunnyRainbow: "极光"
        case .frostSlate: "峡湾"
        case .softCloud: "植境"
        case .mineralCinnabar: "陶韵"
        case .celadonGlaze: "珊瑚"
        case .mistyRain: "暮绸"
        }
    }

    public var subtitle: String {
        switch self {
        case .none: "跟随单色梯度层级"
        case .sunnyRainbow: "明快棱镜 · 清晰区分"
        case .frostSlate: "北欧矿石 · 沉静理性"
        case .softCloud: "草木花园 · 自然柔和"
        case .mineralCinnabar: "复古陶彩 · 温润质感"
        case .celadonGlaze: "海岛碧波 · 清透活力"
        case .mistyRain: "紫雾柔光 · 舒缓低饱和"
        }
    }

    /// Suggested default canvas hex when applying this colour scheme.
    public var recommendedCanvasHex: UInt32 {
        switch self {
        case .none, .sunnyRainbow: 0xFCFDFF
        case .frostSlate: 0xF4F6F9
        case .softCloud: 0xF7FAF7
        case .mineralCinnabar: 0xFAF6F0
        case .celadonGlaze: 0xF3FAFA
        case .mistyRain: 0xF7F5FA
        }
    }

    /// Central root topic fill & text hex when a colour palette is active.
    public var centralRootHex: (bg: UInt32, text: UInt32) {
        switch self {
        case .none, .sunnyRainbow: (0x1E2430, 0xFFFFFF)
        case .frostSlate: (0x243447, 0xFFFFFF)
        case .softCloud: (0x264134, 0xF5FBF7)
        case .mineralCinnabar: (0x442B22, 0xFDF8F2)
        case .celadonGlaze: (0x17444F, 0xF2FAFA)
        case .mistyRain: (0x362C4A, 0xF8F6FC)
        }
    }

    /// Seven original semantic branch tokens assigned cyclically to top-level branch `index % 7`.
    public var branches: [RainbowBranchToken] {
        switch self {
        case .none:
            return []
        case .sunnyRainbow: // 极光
            return [
                RainbowBranchToken(solidBg: 0xE5485C, line: 0xD63B4F, lightBg: 0xFDE8EB, lightBorder: 0xF7B8C1, lightText: 0x6B1422),
                RainbowBranchToken(solidBg: 0xED7B2F, line: 0xDA6B20, lightBg: 0xFEF0E5, lightBorder: 0xF8CCA8, lightText: 0x662C06),
                RainbowBranchToken(solidBg: 0xD99B0E, line: 0xBC8406, lightBg: 0xFDF5DE, lightBorder: 0xEFD595, lightText: 0x543900),
                RainbowBranchToken(solidBg: 0x1FA67A, line: 0x169168, lightBg: 0xE2F7F0, lightBorder: 0xA6E0CC, lightText: 0x074833),
                RainbowBranchToken(solidBg: 0x1B98D6, line: 0x1384BD, lightBg: 0xE3F4FC, lightBorder: 0xA7D8F2, lightText: 0x073E5C),
                RainbowBranchToken(solidBg: 0x4F6CF0, line: 0x3F5BD9, lightBg: 0xE9EDFE, lightBorder: 0xBCC7FA, lightText: 0x16256E),
                RainbowBranchToken(solidBg: 0x9B54E8, line: 0x8743D4, lightBg: 0xF2EAFC, lightBorder: 0xD4B9F7, lightText: 0x3E166E),
            ]
        case .frostSlate: // 峡湾
            return [
                RainbowBranchToken(solidBg: 0x375A7F, line: 0x2E4D6E, lightBg: 0xE4ECF4, lightBorder: 0xB5C9DE, lightText: 0x142A42),
                RainbowBranchToken(solidBg: 0x2E7D87, line: 0x256B74, lightBg: 0xE2F1F3, lightBorder: 0xADD5DA, lightText: 0x0F3A40),
                RainbowBranchToken(solidBg: 0x4B7F6E, line: 0x3E6D5E, lightBg: 0xE5F0EC, lightBorder: 0xB6D4CA, lightText: 0x18382E),
                RainbowBranchToken(solidBg: 0x586A82, line: 0x4A5B70, lightBg: 0xE8ECF1, lightBorder: 0xC0CAD6, lightText: 0x1F2B3A),
                RainbowBranchToken(solidBg: 0x625F96, line: 0x535082, lightBg: 0xEAEAF5, lightBorder: 0xC5C3E0, lightText: 0x25234A),
                RainbowBranchToken(solidBg: 0x82637C, line: 0x70536B, lightBg: 0xF1EBF0, lightBorder: 0xD6C1D2, lightText: 0x3D2338),
                RainbowBranchToken(solidBg: 0x8F6D58, line: 0x7D5D49, lightBg: 0xF3ECE8, lightBorder: 0xDBC6B8, lightText: 0x422B1D),
            ]
        case .softCloud: // 植境
            return [
                RainbowBranchToken(solidBg: 0x4E9A6F, line: 0x40865E, lightBg: 0xE5F4EB, lightBorder: 0xB5DEC6, lightText: 0x144027),
                RainbowBranchToken(solidBg: 0x6CA856, line: 0x5C9447, lightBg: 0xEAF5E6, lightBorder: 0xC2E0B6, lightText: 0x224514),
                RainbowBranchToken(solidBg: 0x99A64C, line: 0x85913D, lightBg: 0xF2F5E3, lightBorder: 0xD6DEA8, lightText: 0x3A420E),
                RainbowBranchToken(solidBg: 0xC99642, line: 0xB38334, lightBg: 0xF9F2E4, lightBorder: 0xE9D2A8, lightText: 0x4F360A),
                RainbowBranchToken(solidBg: 0xD47A6A, line: 0xBF6858, lightBg: 0xFAECE9, lightBorder: 0xEDC2BA, lightText: 0x592218),
                RainbowBranchToken(solidBg: 0x5299A3, line: 0x43858F, lightBg: 0xE5F3F5, lightBorder: 0xB5DBE0, lightText: 0x133E45),
                RainbowBranchToken(solidBg: 0x6B82B8, line: 0x5B71A3, lightBg: 0xE9EEF7, lightBorder: 0xC1CDE6, lightText: 0x1D2C4F),
            ]
        case .mineralCinnabar: // 陶韵
            return [
                RainbowBranchToken(solidBg: 0xC4563F, line: 0xB04832, lightBg: 0xF8E8E4, lightBorder: 0xE8BDB4, lightText: 0x571B0E),
                RainbowBranchToken(solidBg: 0xCC7B3B, line: 0xB86A2D, lightBg: 0xF9EFE6, lightBorder: 0xEBCBB0, lightText: 0x592E0B),
                RainbowBranchToken(solidBg: 0xB89335, line: 0xA38028, lightBg: 0xF7F1E2, lightBorder: 0xE3D1A3, lightText: 0x4D3908),
                RainbowBranchToken(solidBg: 0x5D8259, line: 0x4E704A, lightBg: 0xE9F0E8, lightBorder: 0xBFD4BC, lightText: 0x1E361B),
                RainbowBranchToken(solidBg: 0x467985, line: 0x3A6873, lightBg: 0xE5EFF2, lightBorder: 0xB6D0D6, lightText: 0x14333B),
                RainbowBranchToken(solidBg: 0x52648C, line: 0x44557A, lightBg: 0xE8ECF4, lightBorder: 0xBDC7DC, lightText: 0x1B2742),
                RainbowBranchToken(solidBg: 0x8F5A6E, line: 0x7D4C5E, lightBg: 0xF3E9ED, lightBorder: 0xDABDC8, lightText: 0x421E2C),
            ]
        case .celadonGlaze: // 珊瑚
            return [
                RainbowBranchToken(solidBg: 0xE66465, line: 0xD45354, lightBg: 0xFDEAEA, lightBorder: 0xF6BEBE, lightText: 0x631919),
                RainbowBranchToken(solidBg: 0xEE8A5B, line: 0xDB784A, lightBg: 0xFEF0E9, lightBorder: 0xF7CDB9, lightText: 0x632A10),
                RainbowBranchToken(solidBg: 0x2AB0A6, line: 0x209B92, lightBg: 0xE2F6F5, lightBorder: 0xA8E0DC, lightText: 0x0A4742),
                RainbowBranchToken(solidBg: 0x2B95C9, line: 0x2182B3, lightBg: 0xE3F2FA, lightBorder: 0xABD6EC, lightText: 0x0B3B54),
                RainbowBranchToken(solidBg: 0x4E7BD4, line: 0x3F6BC0, lightBg: 0xE8EFFB, lightBorder: 0xBACDF0, lightText: 0x162E61),
                RainbowBranchToken(solidBg: 0x7E6BC4, line: 0x6D5AB0, lightBg: 0xEFEBF9, lightBorder: 0xCEC4EB, lightText: 0x2D2059),
                RainbowBranchToken(solidBg: 0xD46B9A, line: 0xC05A88, lightBg: 0xFBEBF2, lightBorder: 0xEDC0D5, lightText: 0x591B38),
            ]
        case .mistyRain: // 暮绸
            return [
                RainbowBranchToken(solidBg: 0x7A6C9D, line: 0x6A5C8B, lightBg: 0xEFEBF5, lightBorder: 0xCFC6E0, lightText: 0x2D2345),
                RainbowBranchToken(solidBg: 0x9C6E8C, line: 0x8A5E7A, lightBg: 0xF4EBF1, lightBorder: 0xDDC5D5, lightText: 0x452239),
                RainbowBranchToken(solidBg: 0xA87C75, line: 0x946A63, lightBg: 0xF5EEEC, lightBorder: 0xE0C9C5, lightText: 0x4A2B26),
                RainbowBranchToken(solidBg: 0x8F8A67, line: 0x7D7857, lightBg: 0xF2F1E9, lightBorder: 0xD6D4BE, lightText: 0x3B381F),
                RainbowBranchToken(solidBg: 0x678C7E, line: 0x587A6D, lightBg: 0xEBF2EF, lightBorder: 0xC2D9D0, lightText: 0x1E3B30),
                RainbowBranchToken(solidBg: 0x608299, line: 0x517187, lightBg: 0xE9F0F4, lightBorder: 0xBFCFDA, lightText: 0x1B3242),
                RainbowBranchToken(solidBg: 0x727896, line: 0x626885, lightBg: 0xECEEF4, lightBorder: 0xC8CCDC, lightText: 0x252A40),
            ]
        }
    }

    public func token(for branchIndex: Int?) -> RainbowBranchToken? {
        let list = branches
        guard let branchIndex, !list.isEmpty else { return nil }
        let idx = ((branchIndex % list.count) + list.count) % list.count
        return list[idx]
    }

    public static func compatible(rawValue: String) -> MapRainbowScheme {
        if let exact = MapRainbowScheme(rawValue: rawValue) { return exact }
        switch rawValue {
        case "classic_ref": return .sunnyRainbow
        case "shuangyan": return .frostSlate
        case "qingyun": return .softCloud
        case "danqing": return .mineralCinnabar
        case "qingci": return .celadonGlaze
        case "yanyu": return .mistyRain
        default: return .none
        }
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.compatible(rawValue: raw)
    }
}

/// WCAG 2.1 luminance, colour mixing, and automatic contrast resolver for the 5-layer mind-map theme cascade.
public enum ColorContrastEngine {
    public static let darkTintMixRatio: Double = 0.24
    public static let lightTintMixRatio: Double = 0.14
    public static let darkFallbackText: UInt32 = 0x1D2026
    public static let lightFallbackText: UInt32 = 0xF3F5F9
    public static let darkFallbackNote: UInt32 = 0x4A5260
    public static let lightFallbackNote: UInt32 = 0xC6CEDB

    public static func components(_ hex: UInt32) -> (r: Double, g: Double, b: Double) {
        (
            Double((hex >> 16) & 0xFF) / 255.0,
            Double((hex >> 8) & 0xFF) / 255.0,
            Double(hex & 0xFF) / 255.0
        )
    }

    /// True WCAG 2.1 linearized sRGB relative luminance in `[0, 1]`.
    public static func relativeLuminance(_ hex: UInt32) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = components(hex)
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    public static func isDark(_ hex: UInt32) -> Bool {
        relativeLuminance(hex) < 0.22
    }

    /// WCAG 2.1 contrast ratio in `[1, 21]`.
    public static func contrastRatio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Linearly mixes `accent` into `base` by `ratio` in `[0, 1]`.
    public static func mix(_ base: UInt32, with accent: UInt32, ratio: Double) -> UInt32 {
        let t = min(max(ratio, 0), 1)
        let (br, bg, bb) = components(base)
        let (ar, ag, ab) = components(accent)
        let r = UInt32(round((br * (1 - t) + ar * t) * 255)) & 0xFF
        let g = UInt32(round((bg * (1 - t) + ag * t) * 255)) & 0xFF
        let b = UInt32(round((bb * (1 - t) + ab * t) * 255)) & 0xFF
        return (r << 16) | (g << 8) | b
    }

    /// Blends a branch colour onto any light or dark canvas background (`computeRainbowTintedBgColor`).
    public static func computeRainbowTintedBg(branchHex: UInt32, canvasHex: UInt32) -> UInt32 {
        let ratio = isDark(canvasHex) ? darkTintMixRatio : lightTintMixRatio
        return mix(canvasHex, with: branchHex, ratio: ratio)
    }

    /// Guarantees `preferred` meets `minContrast` against `background`, falling back to soft dark/light ink and pure WCAG extremes if needed.
    public static func ensureContrast(
        on background: UInt32,
        preferred: UInt32,
        minContrast: Double = 4.5,
        darkFallback: UInt32 = darkFallbackText,
        lightFallback: UInt32 = lightFallbackText
    ) -> UInt32 {
        if contrastRatio(background, preferred) >= minContrast {
            return preferred
        }
        let darkRatio = contrastRatio(background, darkFallback)
        let lightRatio = contrastRatio(background, lightFallback)
        let bestSoft = lightRatio >= darkRatio ? lightFallback : darkFallback
        if max(lightRatio, darkRatio) >= minContrast {
            return bestSoft
        }
        let pureWhiteRatio = contrastRatio(background, 0xFFFFFF)
        let pureBlackRatio = contrastRatio(background, 0x000000)
        return pureWhiteRatio >= pureBlackRatio ? 0xFFFFFF : 0x000000
    }

    /// Resolves depth-aware node fill, border, text, and note colours for a rainbow scheme on any light or dark canvas.
    public struct ResolvedTopicColors: Sendable, Hashable {
        public var fillHex: UInt32
        public var borderHex: UInt32
        public var textHex: UInt32
        public var noteTextHex: UInt32
        public var lineHex: UInt32
    }

    public static func resolveRainbowTopicColors(
        scheme: MapRainbowScheme,
        branchIndex: Int?,
        mode: MapBranchColorMode,
        depth: Int,
        isUnderline: Bool,
        canvasHex: UInt32
    ) -> ResolvedTopicColors? {
        guard scheme != .none else { return nil }
        let canvasIsDark = isDark(canvasHex)

        if depth == 0 {
            let root = scheme.centralRootHex
            let bg = canvasIsDark ? ensureContrast(on: canvasHex, preferred: root.bg, minContrast: 2.2, darkFallback: 0x2B303B, lightFallback: 0xE6EAF2) : root.bg
            let fg = ensureContrast(on: bg, preferred: root.text, minContrast: 4.5)
            let noteFg = ensureContrast(on: bg, preferred: fg, minContrast: 2.4, darkFallback: darkFallbackNote, lightFallback: lightFallbackNote)
            return ResolvedTopicColors(fillHex: bg, borderHex: bg, textHex: fg, noteTextHex: noteFg, lineHex: bg)
        }

        guard let token = scheme.token(for: branchIndex) else { return nil }

        if mode == .line || isUnderline {
            let fg = ensureContrast(on: canvasHex, preferred: canvasIsDark ? lightFallbackText : darkFallbackText, minContrast: 4.5)
            let noteFg = ensureContrast(on: canvasHex, preferred: canvasIsDark ? lightFallbackNote : darkFallbackNote, minContrast: 2.2, darkFallback: darkFallbackNote, lightFallback: lightFallbackNote)
            return ResolvedTopicColors(
                fillHex: canvasHex,
                borderHex: token.line,
                textHex: fg,
                noteTextHex: noteFg,
                lineHex: token.line
            )
        }

        if depth == 1 {
            let bg = token.solidBg
            let fg = ensureContrast(on: bg, preferred: 0xFFFFFF, minContrast: 4.5)
            let noteFg = ensureContrast(on: bg, preferred: fg, minContrast: 3.0, darkFallback: darkFallbackNote, lightFallback: 0xF3F5F9)
            return ResolvedTopicColors(fillHex: bg, borderHex: bg, textHex: fg, noteTextHex: noteFg, lineHex: token.line)
        }

        if depth == 2 {
            let bg = canvasIsDark ? computeRainbowTintedBg(branchHex: token.solidBg, canvasHex: canvasHex) : token.lightBg
            let border = canvasIsDark ? mix(canvasHex, with: token.line, ratio: 0.52) : token.lightBorder
            let fg = ensureContrast(on: bg, preferred: token.lightText, minContrast: 4.5)
            let noteFg = ensureContrast(on: bg, preferred: darkFallbackNote, minContrast: 2.4, darkFallback: darkFallbackNote, lightFallback: lightFallbackNote)
            return ResolvedTopicColors(fillHex: bg, borderHex: border, textHex: fg, noteTextHex: noteFg, lineHex: token.line)
        }

        let deepBg = computeRainbowTintedBg(branchHex: token.solidBg, canvasHex: canvasHex)
        let deepBorder = mix(canvasHex, with: token.line, ratio: canvasIsDark ? 0.40 : 0.32)
        let deepFg = ensureContrast(on: deepBg, preferred: canvasIsDark ? lightFallbackText : token.lightText, minContrast: 4.5)
        let deepNote = ensureContrast(on: deepBg, preferred: canvasIsDark ? lightFallbackNote : darkFallbackNote, minContrast: 2.4, darkFallback: darkFallbackNote, lightFallback: lightFallbackNote)
        return ResolvedTopicColors(fillHex: deepBg, borderHex: deepBorder, textHex: deepFg, noteTextHex: deepNote, lineHex: token.line)
    }
}

/// Snapshot of all 5 style cascade layers for a document; determines whether switching styles requires relayout or pure `repaintTheme()`.
public struct MindMapStyleCascadeConfig: Sendable, Hashable {
    /// Layer 1: Base theme (`MapTheme`).
    public var theme: MapTheme
    /// Layer 2: Structural geometry & connector preset.
    public var structure: MapStructure
    public var nodeShape: MapNodeShape
    public var edgeStyle: MapEdgeStyle
    public var lineFinish: MapLineFinishStyle
    public var layoutMode: MapLayoutMode
    /// Layer 3: Optional 7-colour rainbow branch scheme + `tinted` / `line` mode.
    public var rainbowScheme: MapRainbowScheme
    public var branchColorMode: MapBranchColorMode
    /// Layer 4: Document custom overrides.
    public var customBackgroundHex: String?
    public var showNotes: Bool
    public var uniformWidth: Bool
    public var compact: Bool

    public init(
        theme: MapTheme = .mistSlate,
        structure: MapStructure = .balanced,
        nodeShape: MapNodeShape = .roundedRect,
        edgeStyle: MapEdgeStyle = .elbow,
        lineFinish: MapLineFinishStyle = .none,
        layoutMode: MapLayoutMode = .tidy,
        rainbowScheme: MapRainbowScheme = .none,
        branchColorMode: MapBranchColorMode = .tinted,
        customBackgroundHex: String? = nil,
        showNotes: Bool = true,
        uniformWidth: Bool = false,
        compact: Bool = false
    ) {
        self.theme = theme
        self.structure = structure
        self.nodeShape = nodeShape
        self.edgeStyle = edgeStyle
        self.lineFinish = lineFinish
        self.layoutMode = layoutMode
        self.rainbowScheme = rainbowScheme
        self.branchColorMode = branchColorMode
        self.customBackgroundHex = HexColorValidator.normalize(customBackgroundHex)
        self.showNotes = showNotes
        self.uniformWidth = uniformWidth
        self.compact = compact
    }

    /// Whether nodes use unboxed underline geometry (which changes node padding & measured height).
    public var usesUnderlineTopicMetrics: Bool {
        guard nodeShape != .capsule else { return false }
        if rainbowScheme != .none {
            return branchColorMode == .line
        }
        return theme == .pureLine || theme == .clearFrame || theme == .plainPage
    }

    public var usesSubtopicCardMetrics: Bool {
        if rainbowScheme != .none {
            return branchColorMode == .tinted
        }
        switch theme {
        case .breezeGreen, .pulseCoral, .voyageBlue, .secretForest, .volcano, .dreamLake:
            return true
        default:
            return false
        }
    }

    /// Returns `false` when only colours, edge curves, line finishes, or canvas background changed,
    /// allowing instant zero-relayout `repaintTheme()` without recomputing node measurements or tree coordinates!
    public func needsLayoutRebuild(comparedTo previous: MindMapStyleCascadeConfig) -> Bool {
        structure != previous.structure
            || nodeShape != previous.nodeShape
            || layoutMode != previous.layoutMode
            || showNotes != previous.showNotes
            || uniformWidth != previous.uniformWidth
            || compact != previous.compact
            || usesUnderlineTopicMetrics != previous.usesUnderlineTopicMetrics
            || usesSubtopicCardMetrics != previous.usesSubtopicCardMetrics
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
    public var ekReminderID: String?
    public var updatedAt: TimeInterval
    /// Optional back-reference to a Mind Map node when this todo was created from a mind map node.
    public var linkedDocumentID: RowID?
    public var linkedNodeID: RowID?
    /// Tombstone flag preventing deleted todos from resurrecting across multi-device or Reminders sync.
    public var isDeleted: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        createdAt: Date = .now,
        ekReminderID: String? = nil,
        updatedAt: TimeInterval? = nil,
        linkedDocumentID: RowID? = nil,
        linkedNodeID: RowID? = nil,
        isDeleted: Bool = false
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.createdAt = createdAt
        self.ekReminderID = ekReminderID
        self.updatedAt = updatedAt ?? createdAt.timeIntervalSince1970
        self.linkedDocumentID = linkedDocumentID
        self.linkedNodeID = linkedNodeID
        self.isDeleted = isDeleted
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, isCompleted, createdAt, ekReminderID, updatedAt, linkedDocumentID, linkedNodeID, isDeleted
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        isCompleted = try c.decode(Bool.self, forKey: .isCompleted)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        ekReminderID = try c.decodeIfPresent(String.self, forKey: .ekReminderID)
        updatedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt) ?? createdAt.timeIntervalSince1970
        linkedDocumentID = try c.decodeIfPresent(RowID.self, forKey: .linkedDocumentID)
        linkedNodeID = try c.decodeIfPresent(RowID.self, forKey: .linkedNodeID)
        isDeleted = try c.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
    }
}

/// Lightweight inline grid table attached to a mind map / outline node (`outline_nodes.table_json`).
public struct MindMapNodeTable: Codable, Sendable, Hashable {
    public var rows: [[String]]

    public init(rows: [[String]] = [["项目", "说明"], ["", ""]]) {
        self.rows = rows
    }

    public var rowCount: Int { rows.count }
    public var columnCount: Int { rows.map(\.count).max() ?? 0 }
    public var isEmpty: Bool { rows.isEmpty || columnCount == 0 }

    public mutating func addRow() {
        let cols = max(columnCount, 2)
        rows.append(Array(repeating: "", count: cols))
    }

    public mutating func removeLastRow() {
        guard rows.count > 1 else { return }
        rows.removeLast()
    }

    public mutating func addColumn() {
        if rows.isEmpty {
            rows = [["列 1", "列 2"]]
            return
        }
        for i in rows.indices {
            rows[i].append(i == 0 ? "列 \(rows[i].count + 1)" : "")
        }
    }

    public mutating func removeLastColumn() {
        guard columnCount > 1 else { return }
        for i in rows.indices where rows[i].count > 1 {
            rows[i].removeLast()
        }
    }

    public func encodedJSON() -> String? {
        guard !isEmpty, let data = try? JSONEncoder().encode(self) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ json: String?) -> MindMapNodeTable? {
        guard let json, !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MindMapNodeTable.self, from: data)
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

// MARK: - Image Occlusion Card Payload

/// A single normalized rectangular mask (`0...1` relative to image bounds) for an image occlusion card.
public struct OcclusionRect: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// Normalized left edge (`0...1`).
    public var x: Double
    /// Normalized top edge (`0...1`).
    public var y: Double
    /// Normalized width (`0...1`).
    public var width: Double
    /// Normalized height (`0...1`).
    public var height: Double
    /// Optional human-readable hint/label for the masked region.
    public var label: String
    /// 1-based cloze group index (masks sharing the same group are revealed together as one flashcard).
    public var groupIndex: Int

    public init(
        id: String = UUID().uuidString,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        label: String = "",
        groupIndex: Int = 1
    ) {
        self.id = id
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
        self.width = min(max(width, 0.01), 1 - min(max(x, 0), 0.99))
        self.height = min(max(height, 0.01), 1 - min(max(y, 0), 0.99))
        self.label = label
        self.groupIndex = max(1, groupIndex)
    }
}

public enum ImageOcclusionMode: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    /// Hide every mask; highlight and test one group at a time.
    case hideAllGuessOne
    /// Show the rest of the image; hide only the tested group.
    case hideOneGuessOne

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hideAllGuessOne: "遮全猜一"
        case .hideOneGuessOne: "遮一猜一"
        }
    }
}

public struct ImageOcclusionPayload: Codable, Sendable, Hashable {
    public var imageFilename: String
    public var masks: [OcclusionRect]
    public var mode: ImageOcclusionMode

    public init(
        imageFilename: String = "",
        masks: [OcclusionRect] = [],
        mode: ImageOcclusionMode = .hideAllGuessOne
    ) {
        self.imageFilename = imageFilename
        self.masks = masks
        self.mode = mode
    }

    public var isValid: Bool {
        !imageFilename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !masks.isEmpty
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
    case imageOcclusion

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .qa: "问答题"
        case .cloze: "填空题"
        case .multipleChoice: "选择题"
        case .singleSided: "单面卡"
        case .vocabulary: "单词卡"
        case .imageOcclusion: "图片遮挡"
        }
    }

    public var subtitle: String {
        switch self {
        case .qa: "正面提问，翻面查看答案与解析"
        case .cloze: "在句子中挖空关键词进行回忆"
        case .multipleChoice: "支持单选与多选，复习时直接点选判分"
        case .singleSided: "知识要点速记，正面直读无需翻面"
        case .vocabulary: "单词、音标发音、词性释义、例句与助记"
        case .imageOcclusion: "在图片上框选遮挡区域，自动逐个生成复习卡"
        }
    }

    public var systemImage: String {
        switch self {
        case .qa: "questionmark.bubble"
        case .cloze: "rectangle.and.pencil.and.ellipsis"
        case .multipleChoice: "checklist"
        case .singleSided: "doc.richtext"
        case .vocabulary: "character.book.closed"
        case .imageOcclusion: "photo.badge.checkmark"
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
    // 1. QA / MultipleChoice / Cloze / SingleSided / ImageOcclusion primary prompt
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
    // 7. Image occlusion payload (used when `kind == .imageOcclusion`)
    public var occlusion: ImageOcclusionPayload?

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
        tags: [String] = [],
        occlusion: ImageOcclusionPayload? = nil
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
        self.occlusion = occlusion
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
        case .imageOcclusion:
            return occlusion?.isValid ?? false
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

        case .imageOcclusion:
            let occ = occlusion ?? ImageOcclusionPayload()
            let title = p.isEmpty ? "图片遮挡卡" : p
            let groupIndices = Array(Set(occ.masks.map(\.groupIndex))).sorted()
            let clozes = (groupIndices.isEmpty ? [1] : groupIndices).map { idx -> String in
                let label = occ.masks.first(where: { $0.groupIndex == idx })?.label.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let display = label.isEmpty ? "遮挡 \(idx)" : label
                return "{{c\(idx)::\(display)}}"
            }.joined(separator: " ")
            let imgToken = occ.imageFilename.isEmpty ? "" : "\n![](\(occ.imageFilename))"
            let content = "\(title) \(clozes)\(tagSuffix)\(imgToken)"
            let noteText = exp.isEmpty ? nil : exp
            return (content, noteText, .none)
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
