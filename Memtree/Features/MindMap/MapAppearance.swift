import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Colour helpers

extension Color {
    /// `0xRRGGBB` literal.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension NodeColor {
    var color: Color {
        switch self {
        case .red: Color(hex: 0xE5484D)
        case .orange: Color(hex: 0xF0883E)
        case .yellow: Color(hex: 0xE2B713)
        case .green: Color(hex: 0x3FA56B)
        case .teal: Color(hex: 0x1FA5A5)
        case .blue: Color(hex: 0x3B82F6)
        case .purple: Color(hex: 0x8B5CF6)
        case .gray: Color(hex: 0x8A8F98)
        }
    }

    /// Softer tone for highlighter backgrounds.
    var highlightColor: Color {
        switch self {
        case .yellow: Color(hex: 0xFFE066, opacity: 0.55)
        default: color.opacity(0.24)
        }
    }

    var title: String {
        switch self {
        case .red: "珊瑚红"
        case .orange: "暖阳橙"
        case .yellow: "明柠黄"
        case .green: "森翠绿"
        case .teal: "薄荷青"
        case .blue: "晴空蓝"
        case .purple: "鸢尾紫"
        case .gray: "岩石灰"
        }
    }
}

extension NodeHeading {
    static func title(_ level: Int) -> String {
        switch level {
        case 1: "一级标题 H1"
        case 2: "二级标题 H2"
        case 3: "三级标题 H3"
        case 4: "四级标题 H4"
        default: "正文 T"
        }
    }

    static func shortLabel(_ level: Int) -> String {
        switch level {
        case 1: "H1"
        case 2: "H2"
        case 3: "H3"
        case 4: "H4"
        default: "T"
        }
    }

    /// Extra point size added to the base font.
    static func sizeBoost(_ level: Int) -> CGFloat {
        switch level {
        case 1: 7
        case 2: 4.5
        case 3: 2.5
        case 4: 1.0
        default: 0
        }
    }
}

extension Color {
    init?(hexString: String?) {
        guard let hexString, let rgb = HexColorValidator.rgb(hexString) else { return nil }
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
    }

    func toHexString() -> String? {
        #if os(macOS)
        guard let srgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(min(max(srgb.redComponent, 0), 1) * 255))
        let g = Int(round(min(max(srgb.greenComponent, 0), 1) * 255))
        let b = Int(round(min(max(srgb.blueComponent, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
        #else
        var rF: CGFloat = 0, gF: CGFloat = 0, bF: CGFloat = 0, aF: CGFloat = 0
        guard UIColor(self).getRed(&rF, green: &gF, blue: &bF, alpha: &aF) else { return nil }
        let r = Int(round(min(max(rF, 0), 1) * 255))
        let g = Int(round(min(max(gF, 0), 1) * 255))
        let b = Int(round(min(max(bF, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
        #endif
    }
}

extension MapStructure {
    var title: String {
        switch self {
        case .balanced: "双向导图"
        case .right: "向右逻辑图"
        case .left: "向左逻辑图"
        case .down: "向下组织结构图"
        case .up: "向上组织结构图"
        case .timelineHorizontal: "横向时间轴"
        case .timelineVertical: "纵向时间轴"
        case .tree: "向右树形图"
        case .treeLeft: "向左树形图"
        }
    }

    var shortTitle: String {
        switch self {
        case .balanced: "双向"
        case .right: "向右"
        case .left: "向左"
        case .down: "向下"
        case .up: "向上"
        case .timelineHorizontal: "横轴"
        case .timelineVertical: "纵轴"
        case .tree: "右树"
        case .treeLeft: "左树"
        }
    }

    var systemImage: String {
        switch self {
        case .balanced: "arrow.left.and.right"
        case .right: "arrow.right.to.line"
        case .left: "arrow.left.to.line"
        case .down: "arrow.down.to.line"
        case .up: "arrow.up.to.line"
        case .timelineHorizontal: "point.3.connected.trianglepath.dotted"
        case .timelineVertical: "arrow.down.right.and.arrow.up.left"
        case .tree: "list.bullet"
        case .treeLeft: "list.bullet"
        }
    }

    /// Deeper nodes are drawn as text on a branch line when the theme uses underline sub-topics.
    var usesUnderlineTopics: Bool {
        switch self {
        case .balanced, .right, .left: true
        case .down, .up, .timelineHorizontal, .timelineVertical, .tree, .treeLeft: false
        }
    }
}

extension MapNodeShape {
    var title: String {
        switch self {
        case .roundedRect: "圆角矩形"
        case .capsule: "胶囊圆框"
        }
    }
}

extension MapEdgeStyle {
    var title: String {
        switch self {
        case .orthogonal: "直角折线"
        case .elbow: "圆角树脉"
        case .curve: "经典曲线"
        case .flower: "弧形花瓣"
        case .oblique: "几何斜折"
        }
    }

    var shortTitle: String {
        switch self {
        case .orthogonal: "直角"
        case .elbow: "圆角"
        case .curve: "曲线"
        case .flower: "花瓣"
        case .oblique: "斜折"
        }
    }

    var systemImage: String {
        switch self {
        case .orthogonal: "squareshape.split.2x2"
        case .elbow: "arrow.turn.down.right"
        case .curve: "point.topleft.down.to.point.bottomright.curvepath"
        case .flower: "camera.macro"
        case .oblique: "scribble"
        }
    }
}

extension MapNodeShape {
    var systemImage: String {
        switch self {
        case .roundedRect: "rectangle"
        case .capsule: "capsule"
        }
    }
}

// MARK: - XMind Numbering & Markers UI

extension NodeNumbering {
    var title: String {
        switch self {
        case .none: "无序号"
        case .numeric: "1. 2. 3. 数字序号"
        case .hierarchical: "1.1 / 1.2 多级序号"
        case .circled: "① ② ③ 圆圈序号"
        case .alpha: "A. B. C. 字母序号"
        case .roman: "Ⅰ. Ⅱ. Ⅲ. 罗马序号"
        }
    }

    var systemImage: String {
        switch self {
        case .none: "slash.circle"
        case .numeric: "list.number"
        case .hierarchical: "list.bullet.indent"
        case .circled: "1.circle"
        case .alpha: "a.square"
        case .roman: "textformat.123"
        }
    }
}

extension NodeMarker {
    // Harmonized vivid 7-color marker palette (Red, Orange, Yellow, Green, Blue, Purple, Gray)
    static let vividRed = Color(hex: 0xFF5652)
    static let vividOrange = Color(hex: 0xFFB300)
    static let vividYellow = Color(hex: 0xF5D000)
    static let vividGreen = Color(hex: 0x00D948)
    static let vividBlue = Color(hex: 0x00A2FF)
    static let vividPurple = Color(hex: 0xE066FF)
    static let vividGray = Color(hex: 0x9AA1AC)

    var title: String {
        switch self {
        case .dotRed: "红色圆标"
        case .dotOrange: "橙色圆标"
        case .dotYellow: "黄色圆标"
        case .dotGreen: "绿色圆标"
        case .dotBlue: "蓝色圆标"
        case .dotPurple: "紫色圆标"
        case .dotGray: "灰色圆标"
        case .p1: "优先级 1"
        case .p2: "优先级 2"
        case .p3: "优先级 3"
        case .p4: "优先级 4"
        case .p5: "优先级 5"
        case .p6: "优先级 6"
        case .p7: "优先级 7"
        case .prog0: "未开始 0%"
        case .prog25: "进度 25%"
        case .prog50: "进度 50%"
        case .prog75: "进度 75%"
        case .prog100: "已完成 100%"
        case .progPause: "已暂停"
        case .progCancel: "已取消"
        case .flagRed: "红旗"
        case .flagOrange: "橙旗"
        case .flagYellow: "黄旗"
        case .flagGreen: "绿旗"
        case .flagBlue: "蓝旗"
        case .flagPurple: "紫旗"
        case .flagGray: "灰旗"
        case .star: "星标重点"
        case .fire: "高频考点"
        case .heart: "喜爱收藏"
        case .idea: "核心灵感"
        case .question: "疑问待查"
        case .warning: "易错注意"
        case .pin: "置顶图钉"
        case .book: "阅读参考"
        case .bolt: "速记突破"
        case .tag: "关键标签"
        case .bell: "重要提醒"
        case .clock: "限时记忆"
        case .target: "核心目标"
        case .crown: "必考王牌"
        case .key: "解题关键"
        case .link: "关联知识"
        case .thumbsUp: "掌握扎实"
        case .brain: "深度理解"
        case .bookmark: "书签收藏"
        case .formula: "公式定理"
        case .stickerTrophy: "贴纸：奖杯"
        case .stickerRocket: "贴纸：冲刺火箭"
        case .stickerTarget: "贴纸：正中靶心"
        case .stickerBulb: "贴纸：灵光一闪"
        case .stickerMedal: "贴纸：金牌必过"
        case .stickerFire: "贴纸：火力全开"
        case .stickerSparkles: "贴纸：高光闪耀"
        case .stickerBook: "贴纸：教材精读"
        case .stickerPencil: "贴纸：动笔演算"
        case .stickerMagnifier: "贴纸：刨根问底"
        case .stickerPuzzle: "贴纸：思维拼图"
        case .stickerCompass: "贴纸：方向指引"
        case .stickerAlarm: "贴纸：倒计时"
        case .stickerClover: "贴纸：好运锦鲤"
        case .stickerGem: "贴纸：宝藏考点"
        case .stickerCheck: "贴纸：满分达成"
        }
    }

    var color: Color {
        switch self {
        case .dotRed, .p1, .progCancel, .flagRed, .heart, .fire, .target, .stickerTarget, .stickerFire, .stickerAlarm:
            Self.vividRed
        case .dotOrange, .p2, .progPause, .flagOrange, .warning, .bolt, .bell, .stickerRocket, .stickerPencil:
            Self.vividOrange
        case .dotYellow, .p3, .flagYellow, .star, .idea, .crown, .key, .stickerTrophy, .stickerBulb, .stickerMedal, .stickerSparkles:
            Self.vividYellow
        case .dotGreen, .p4, .prog100, .flagGreen, .book, .thumbsUp, .stickerBook, .stickerClover, .stickerCheck:
            Self.vividGreen
        case .dotBlue, .p5, .prog25, .prog50, .prog75, .flagBlue, .pin, .tag, .clock, .link, .bookmark, .stickerMagnifier, .stickerCompass, .stickerGem:
            Self.vividBlue
        case .dotPurple, .p6, .flagPurple, .question, .brain, .formula, .stickerPuzzle:
            Self.vividPurple
        case .dotGray, .p7, .prog0, .flagGray:
            Self.vividGray
        }
    }

    var isColorDot: Bool {
        category == .colorDot
    }

    var priorityNumber: Int? {
        switch self {
        case .p1: 1
        case .p2: 2
        case .p3: 3
        case .p4: 4
        case .p5: 5
        case .p6: 6
        case .p7: 7
        default: nil
        }
    }

    var progressFraction: Double? {
        switch self {
        case .prog0: 0
        case .prog25: 0.25
        case .prog50: 0.50
        case .prog75: 0.75
        case .prog100: 1.0
        default: nil
        }
    }

    /// Vivid full-color sticker glyph for `.sticker` markers.
    var stickerEmoji: String? {
        switch self {
        case .stickerTrophy: "🏆"
        case .stickerRocket: "🚀"
        case .stickerTarget: "🎯"
        case .stickerBulb: "💡"
        case .stickerMedal: "🥇"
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
        case .stickerCheck: "💯"
        default: nil
        }
    }

    var systemImage: String {
        switch self {
        case .dotRed, .dotOrange, .dotYellow, .dotGreen, .dotBlue, .dotPurple, .dotGray:
            "circle.fill"
        case .p1: "1.square.fill"
        case .p2: "2.square.fill"
        case .p3: "3.square.fill"
        case .p4: "4.square.fill"
        case .p5: "5.square.fill"
        case .p6: "6.square.fill"
        case .p7: "7.square.fill"
        case .prog0: "circle"
        case .prog25: "chart.pie.fill"
        case .prog50: "circle.lefthalf.filled"
        case .prog75: "chart.pie.fill"
        case .prog100: "checkmark.circle.fill"
        case .progPause: "pause.circle.fill"
        case .progCancel: "xmark.circle.fill"
        case .flagRed, .flagOrange, .flagYellow, .flagGreen, .flagBlue, .flagPurple, .flagGray:
            "flag.fill"
        case .star: "star.fill"
        case .fire: "flame.fill"
        case .heart: "heart.fill"
        case .idea: "lightbulb.fill"
        case .question: "questionmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .pin: "pin.fill"
        case .book: "book.closed.fill"
        case .bolt: "bolt.fill"
        case .tag: "tag.fill"
        case .bell: "bell.fill"
        case .clock: "clock.fill"
        case .target: "scope"
        case .crown: "crown.fill"
        case .key: "key.fill"
        case .link: "link"
        case .thumbsUp: "hand.thumbsup.fill"
        case .brain: "brain.head.profile"
        case .bookmark: "bookmark.fill"
        case .formula: "function"
        case .stickerTrophy: "trophy.fill"
        case .stickerRocket: "paperplane.fill"
        case .stickerTarget: "target"
        case .stickerBulb: "lightbulb.max.fill"
        case .stickerMedal: "medal.fill"
        case .stickerFire: "flame.circle.fill"
        case .stickerSparkles: "sparkles"
        case .stickerBook: "books.vertical.fill"
        case .stickerPencil: "pencil.and.outline"
        case .stickerMagnifier: "magnifyingglass.circle.fill"
        case .stickerPuzzle: "puzzlepiece.extension.fill"
        case .stickerCompass: "safari.fill"
        case .stickerAlarm: "alarm.fill"
        case .stickerClover: "leaf.fill"
        case .stickerGem: "diamond.fill"
        case .stickerCheck: "checkmark.seal.fill"
        }
    }

    static let colorDots: [NodeMarker] = [.dotRed, .dotOrange, .dotYellow, .dotGreen, .dotBlue, .dotPurple, .dotGray]
    static let priorities: [NodeMarker] = [.p1, .p2, .p3, .p4, .p5, .p6, .p7]
    static let progresses: [NodeMarker] = [.prog0, .prog25, .prog50, .prog75, .prog100, .progPause, .progCancel]
    static let flags: [NodeMarker] = [.flagRed, .flagOrange, .flagYellow, .flagGreen, .flagBlue, .flagPurple, .flagGray]
    static let symbols: [NodeMarker] = [
        .star, .fire, .heart, .idea, .question, .warning,
        .pin, .book, .bolt, .tag, .bell, .clock,
        .target, .crown, .key, .link, .thumbsUp, .brain,
        .bookmark, .formula,
    ]
    static let stickers: [NodeMarker] = [
        .stickerTrophy, .stickerRocket, .stickerTarget, .stickerBulb,
        .stickerMedal, .stickerFire, .stickerSparkles, .stickerBook,
        .stickerPencil, .stickerMagnifier, .stickerPuzzle, .stickerCompass,
        .stickerAlarm, .stickerClover, .stickerGem, .stickerCheck,
    ]
}

/// Crisp vector / sticker badge rendered inside Mind Map nodes, Outliner rows, and Marker/Sticker pickers.
struct NodeMarkerBadgeView: View {
    let marker: NodeMarker
    var size: CGFloat = 16

    var body: some View {
        if let emoji = marker.stickerEmoji {
            Text(emoji)
                .font(.system(size: size * 0.88))
                .frame(width: size + 2, height: size + 2)
        } else if marker.isColorDot {
            Circle()
                .fill(marker.color)
                .frame(width: size * 0.78, height: size * 0.78)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 1))
                .frame(width: size, height: size)
        } else if let p = marker.priorityNumber {
            Text("\(p)")
                .font(.system(size: size * 0.68, weight: .heavy, design: .rounded))
                .foregroundStyle(p == 3 ? Color.black.opacity(0.86) : Color.white)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.30, style: .continuous).fill(marker.color))
        } else if let frac = marker.progressFraction {
            ZStack {
                Circle()
                    .strokeBorder(marker.color, lineWidth: 1.5)
                if frac >= 0.99 {
                    Circle().fill(marker.color)
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.52, weight: .bold))
                        .foregroundStyle(.white)
                } else if frac > 0 {
                    PieSliceShape(fraction: frac)
                        .fill(marker.color)
                        .padding(1.5)
                }
            }
            .frame(width: size, height: size)
        } else if marker == .progPause || marker == .progCancel {
            ZStack {
                Circle().fill(marker.color)
                Image(systemName: marker == .progPause ? "pause.fill" : "xmark")
                    .font(.system(size: size * 0.48, weight: .heavy))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        } else {
            Image(systemName: marker.systemImage)
                .font(.system(size: size * 0.84, weight: .semibold))
                .foregroundStyle(marker.color)
                .frame(width: size, height: size)
        }
    }
}

private struct PieSliceShape: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        p.move(to: center)
        p.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * fraction),
            clockwise: false
        )
        p.closeSubpath()
        return p
    }
}

// MARK: - Warm Yellow Sticky-Note Indicator Badge (Mind Map & Outline)

/// Rounded warm-yellow note badge icon indicating that a node has a note even when note text is hidden.
struct MapNoteIndicatorIcon: View {
    var size: CGFloat = 15

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(hex: 0xF5C63C))
            VStack(alignment: .leading, spacing: size * 0.13) {
                Capsule().fill(Color.white).frame(width: size * 0.54, height: max(1.3, size * 0.10))
                Capsule().fill(Color.white).frame(width: size * 0.54, height: max(1.3, size * 0.10))
                Capsule().fill(Color.white).frame(width: size * 0.36, height: max(1.3, size * 0.10))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("包含备注")
    }
}

// MARK: - Rebuilt Light & Dark Mind-Map Theme System (15 Curated Palettes)

/// Bounded colour object pool avoiding repeated SwiftUI Color conversions during zero-layout theme repaints.
@MainActor
private enum PaletteColorPool {
    private static var table: [UInt32: Color] = [:]
    static func color(_ hex: UInt32) -> Color {
        if let hit = table[hex] { return hit }
        if table.count > 1024 { table.removeAll(keepingCapacity: true) }
        let c = Color(hex: hex)
        table[hex] = c
        return c
    }
}

struct MapPalette {
    var canvas: Color
    var dotGrid: Color
    var rootFill: Color
    var rootText: Color
    var rootBorder: Color? = nil
    var rootIsUnderline: Bool = false
    /// Filled card colour for depth-1 primary topics (`nil` = unboxed underline primary topic).
    var primaryCardFill: Color? = nil
    /// Filled card colour for depth-2+ topics (`nil` = underline topic on horizontal maps, `boxFill` on vertical/tree maps).
    var subtopicCardFill: Color? = nil
    var text: Color
    var secondaryText: Color
    var topicFillOpacity: Double
    var boxFill: Color
    var branches: [Color]
    var isDark: Bool
    var previewHexes: [UInt32]
    var rainbowScheme: MapRainbowScheme = .none
    var branchColorMode: MapBranchColorMode = .tinted
    var effectiveCanvasHex: UInt32? = nil

    var canvasHexValue: UInt32 {
        effectiveCanvasHex ?? previewHexes.first ?? (isDark ? 0x1D1E22 : 0xFFFFFF)
    }

    func branchColor(_ index: Int?) -> Color {
        if rainbowScheme != .none, let token = rainbowScheme.token(for: index) {
            return Color(hex: token.line)
        }
        guard let index, !branches.isEmpty else { return secondaryText }
        return branches[((index % branches.count) + branches.count) % branches.count]
    }

    /// Resolves effective canvas background colour accounting for per-document custom hex override.
    func effectiveCanvas(customHex: String?) -> Color {
        Color(hexString: customHex) ?? canvas
    }

    /// Resolves effective dark/light luminance accounting for per-document custom hex override.
    func effectiveIsDark(customHex: String?) -> Bool {
        if let customHex, let dark = HexColorValidator.isDark(customHex) {
            return dark
        }
        return isDark
    }

    /// 5-layer theme + rainbow scheme + custom canvas background cascade resolver.
    func resolved(
        customBackgroundHex: String?,
        rainbowScheme: MapRainbowScheme = .none,
        branchColorMode: MapBranchColorMode = .tinted
    ) -> MapPalette {
        var copy = self
        copy.rainbowScheme = rainbowScheme
        copy.branchColorMode = branchColorMode

        // Layer 3: Rainbow scheme branches & recommended light paper tint when no custom background is set
        if rainbowScheme != .none {
            copy.branches = rainbowScheme.branches.map { Color(hex: $0.line) }
            if customBackgroundHex == nil && !copy.isDark {
                let recHex = rainbowScheme.recommendedCanvasHex
                copy.canvas = Color(hex: recHex)
                copy.effectiveCanvasHex = recHex
            }
            if branchColorMode == .tinted {
                let rootPair = rainbowScheme.centralRootHex
                if !copy.rootIsUnderline {
                    copy.rootFill = Color(hex: rootPair.bg)
                    copy.rootText = Color(hex: rootPair.text)
                    copy.rootBorder = nil
                }
                if let firstToken = rainbowScheme.branches.first {
                    copy.primaryCardFill = Color(hex: firstToken.solidBg)
                    copy.subtopicCardFill = Color(hex: firstToken.lightBg)
                }
            }
        }

        // Layer 4: Document custom canvas background override + WCAG dark/light foreground adaptation
        if let customBackgroundHex, let customColor = Color(hexString: customBackgroundHex) {
            copy.canvas = customColor
            copy.effectiveCanvasHex = HexColorValidator.hexValue(customBackgroundHex)
            if let customDark = HexColorValidator.isDark(customBackgroundHex), customDark != copy.isDark {
                copy.isDark = customDark
                copy.dotGrid = customDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10)
                copy.text = customDark ? Color(hex: 0xECEFF4) : Color(hex: 0x1D2026)
                copy.secondaryText = customDark ? Color(hex: 0x9CA6B5) : Color(hex: 0x667080)
                copy.boxFill = customDark ? Color(hex: 0x242830) : Color(hex: 0xFFFFFF)
                if copy.rootIsUnderline || copy.rootBorder != nil {
                    copy.rootText = copy.text
                    if copy.rootBorder != nil {
                        copy.rootFill = copy.boxFill
                        copy.rootBorder = copy.text
                    }
                }
            } else {
                copy.dotGrid = copy.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
            }
        }

        return copy
    }

    /// Resolves depth-cascaded fill, border, title text, note text, and connector line colours for a rainbow-enabled node.
    @MainActor
    func rainbowNodeColors(depth: Int, branchIndex: Int?, isUnderline: Bool) -> (
        fill: Color,
        border: Color,
        text: Color,
        noteText: Color,
        line: Color
    )? {
        guard rainbowScheme != .none,
              let resolved = ColorContrastEngine.resolveRainbowTopicColors(
                  scheme: rainbowScheme,
                  branchIndex: branchIndex,
                  mode: branchColorMode,
                  depth: depth,
                  isUnderline: isUnderline,
                  canvasHex: canvasHexValue
              ) else {
            return nil
        }
        return (
            fill: PaletteColorPool.color(resolved.fillHex),
            border: PaletteColorPool.color(resolved.borderHex),
            text: PaletteColorPool.color(resolved.textHex),
            noteText: PaletteColorPool.color(resolved.noteTextHex),
            line: PaletteColorPool.color(resolved.lineHex)
        )
    }
}

extension MapTheme {
    var title: String {
        switch self {
        case .pureLine: "纯境"
        case .clearFrame: "明线"
        case .plainPage: "素页"
        case .inkDraft: "墨稿"
        case .warmPaper: "雁皮"
        case .mistSlate: "薄雾"
        case .breezeGreen: "清风"
        case .pulseCoral: "脉搏"
        case .voyageBlue: "远航"
        case .focusNight: "焦点"
        case .deepDive: "深潜"
        case .nightChart: "夜图"
        case .secretForest: "秘林"
        case .volcano: "火山"
        case .dreamLake: "梦湖"
        }
    }

    /// Minimalist templates draw depth-1 topics as clean underlines instead of filled cards.
    var isUnderlineTemplate: Bool {
        self == .pureLine || self == .clearFrame || self == .plainPage
    }

    /// Deeper subtopics (`depth >= 2`) use filled cards in 6 lush themes and clean underlines in the other 9.
    var usesSubtopicCards: Bool {
        palette.subtopicCardFill != nil
    }

    /// High-contrast UI accent colour for file rows (`LibraryView`) and outline markers (`OutlinerView`)
    /// so dark-root themes remain crystal-clear on dark mode list cells (`#1C1C1E`).
    func uiIconTint(for colorScheme: ColorScheme) -> Color {
        let isDarkUI = (colorScheme == .dark)
        switch self {
        case .pureLine:
            return isDarkUI ? Color(hex: 0xD8DCE4) : Color(hex: 0x3A3F47)
        case .clearFrame:
            return isDarkUI ? Color(hex: 0xE2E6EE) : Color(hex: 0x26292E)
        case .plainPage:
            return isDarkUI ? Color(hex: 0xE5E8EF) : Color(hex: 0x24262B)
        case .inkDraft:
            return isDarkUI ? Color(hex: 0xC8D0DC) : Color(hex: 0x3A3D42)
        case .warmPaper:
            return isDarkUI ? Color(hex: 0xD4BEAA) : Color(hex: 0x847362)
        case .mistSlate:
            return isDarkUI ? Color(hex: 0x9BB4DC) : Color(hex: 0x5D7290)
        case .breezeGreen:
            return isDarkUI ? Color(hex: 0x72CE66) : Color(hex: 0x4EA643)
        case .pulseCoral:
            return isDarkUI ? Color(hex: 0xF09B67) : Color(hex: 0xD97D45)
        case .voyageBlue:
            return isDarkUI ? Color(hex: 0x66ABFA) : Color(hex: 0x3582DC)
        case .focusNight:
            return isDarkUI ? Color(hex: 0xE0E2E7) : Color(hex: 0x3C3E44)
        case .deepDive:
            return isDarkUI ? Color(hex: 0x96AAE0) : Color(hex: 0x4B5F96)
        case .nightChart:
            return isDarkUI ? Color(hex: 0xB49AE0) : Color(hex: 0x785CA8)
        case .secretForest:
            return isDarkUI ? Color(hex: 0x9CB34B) : Color(hex: 0x687A28)
        case .volcano:
            return isDarkUI ? Color(hex: 0xCC7B58) : Color(hex: 0x9A5436)
        case .dreamLake:
            return isDarkUI ? Color(hex: 0x6AB3B2) : Color(hex: 0x417E7D)
        }
    }

    /// Title accent colour displayed inside `ThemeSwatchCard` matching reference design.
    var cardTitleColor: Color {
        switch self {
        case .pureLine, .clearFrame, .plainPage, .inkDraft:
            Color(hex: 0x26282C)
        case .warmPaper:
            Color(hex: 0x7E6B58)
        case .mistSlate:
            Color(hex: 0x5C708E)
        case .breezeGreen:
            Color(hex: 0x52A847)
        case .pulseCoral:
            Color(hex: 0xD97D46)
        case .voyageBlue:
            Color(hex: 0x3684DF)
        case .focusNight:
            Color(hex: 0xECEDF0)
        case .deepDive:
            Color(hex: 0xB8C6EA)
        case .nightChart:
            Color(hex: 0xCDBCEE)
        case .secretForest:
            Color(hex: 0xB7C86C)
        case .volcano:
            Color(hex: 0xDFA287)
        case .dreamLake:
            Color(hex: 0x8ECACA)
        }
    }

    var palette: MapPalette {
        switch self {
        // MARK: Minimalist Light (3)
        case .pureLine:
            MapPalette(
                canvas: Color(hex: 0xFFFFFF), dotGrid: Color(hex: 0xE7E9EE),
                rootFill: .clear, rootText: Color(hex: 0x1F2227), rootBorder: nil, rootIsUnderline: true,
                primaryCardFill: nil, subtopicCardFill: nil,
                text: Color(hex: 0x1F2227), secondaryText: Color(hex: 0x68707C),
                topicFillOpacity: 0.0, boxFill: Color(hex: 0xF7F8FA),
                branches: [Color(hex: 0x9FA5B0)],
                isDark: false,
                previewHexes: [0xFFFFFF, 0xB8BDC7, 0xB8BDC7, 0xB8BDC7]
            )
        case .clearFrame:
            MapPalette(
                canvas: Color(hex: 0xFFFFFF), dotGrid: Color(hex: 0xE7E9EE),
                rootFill: Color(hex: 0xFFFFFF), rootText: Color(hex: 0x1E2024), rootBorder: Color(hex: 0x26292E),
                primaryCardFill: nil, subtopicCardFill: nil,
                text: Color(hex: 0x1F2227), secondaryText: Color(hex: 0x68707C),
                topicFillOpacity: 0.0, boxFill: Color(hex: 0xF8F9FB),
                branches: [Color(hex: 0x8E95A2)],
                isDark: false,
                previewHexes: [0xFFFFFF, 0x26292E, 0xB8BDC7, 0xB8BDC7]
            )
        case .plainPage:
            MapPalette(
                canvas: Color(hex: 0xFFFFFF), dotGrid: Color(hex: 0xE7E9EE),
                rootFill: Color(hex: 0x2C2E33), rootText: .white,
                primaryCardFill: nil, subtopicCardFill: nil,
                text: Color(hex: 0x1F2227), secondaryText: Color(hex: 0x68707C),
                topicFillOpacity: 0.0, boxFill: Color(hex: 0xF4F5F7),
                branches: [Color(hex: 0x8C93A0)],
                isDark: false,
                previewHexes: [0xFFFFFF, 0x2C2E33, 0xC2C6CE, 0xC2C6CE]
            )

        // MARK: Tinted Light (6)
        case .inkDraft:
            MapPalette(
                canvas: Color(hex: 0xF6F7F9), dotGrid: Color(hex: 0xDFE2E8),
                rootFill: Color(hex: 0x3A3D42), rootText: .white,
                primaryCardFill: Color(hex: 0xDCDEE4), subtopicCardFill: nil,
                text: Color(hex: 0x202328), secondaryText: Color(hex: 0x68707C),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xECEEF2),
                branches: [Color(hex: 0x7A808C)],
                isDark: false,
                previewHexes: [0xF6F7F9, 0x3A3D42, 0xDCDEE4, 0xC8CCD4]
            )
        case .warmPaper:
            MapPalette(
                canvas: Color(hex: 0xFAF8F5), dotGrid: Color(hex: 0xE5DFD6),
                rootFill: Color(hex: 0x857462), rootText: .white,
                primaryCardFill: Color(hex: 0xE0DBD3), subtopicCardFill: nil,
                text: Color(hex: 0x342C24), secondaryText: Color(hex: 0x7C7063),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xEFECE6),
                branches: [Color(hex: 0x9C8D7C)],
                isDark: false,
                previewHexes: [0xFAF8F5, 0x857462, 0xE0DBD3, 0xCCC4B8]
            )
        case .mistSlate:
            MapPalette(
                canvas: Color(hex: 0xF4F7FB), dotGrid: Color(hex: 0xDCE3EE),
                rootFill: Color(hex: 0x687A96), rootText: .white,
                primaryCardFill: Color(hex: 0xD5DDE9), subtopicCardFill: nil,
                text: Color(hex: 0x222C3A), secondaryText: Color(hex: 0x66768C),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xE7ECF4),
                branches: [Color(hex: 0x7B8FA8)],
                isDark: false,
                previewHexes: [0xF4F7FB, 0x687A96, 0xD5DDE9, 0xBCC8DA]
            )
        case .breezeGreen:
            MapPalette(
                canvas: Color(hex: 0xF6FBF5), dotGrid: Color(hex: 0xDAE9D8),
                rootFill: Color(hex: 0x5FB353), rootText: .white,
                primaryCardFill: Color(hex: 0xD2ECCF), subtopicCardFill: Color(hex: 0xE7F5E5),
                text: Color(hex: 0x1E331B), secondaryText: Color(hex: 0x5C7A58),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xE7F5E5),
                branches: [Color(hex: 0x6BBD5F)],
                isDark: false,
                previewHexes: [0xF6FBF5, 0x5FB353, 0xD2ECCF, 0xE7F5E5]
            )
        case .pulseCoral:
            MapPalette(
                canvas: Color(hex: 0xFDF8F5), dotGrid: Color(hex: 0xEFE0D7),
                rootFill: Color(hex: 0xDF8751), rootText: .white,
                primaryCardFill: Color(hex: 0xF7DDD0), subtopicCardFill: Color(hex: 0xFCEEE6),
                text: Color(hex: 0x382419), secondaryText: Color(hex: 0x886856),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xFCEEE6),
                branches: [Color(hex: 0xE39362)],
                isDark: false,
                previewHexes: [0xFDF8F5, 0xDF8751, 0xF7DDD0, 0xFCEEE6]
            )
        case .voyageBlue:
            MapPalette(
                canvas: Color(hex: 0xF4F8FD), dotGrid: Color(hex: 0xDAE5F3),
                rootFill: Color(hex: 0x3E8CE4), rootText: .white,
                primaryCardFill: Color(hex: 0xCBE0F8), subtopicCardFill: Color(hex: 0xE3EFFC),
                text: Color(hex: 0x1A2B40), secondaryText: Color(hex: 0x5E7693),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xE3EFFC),
                branches: [Color(hex: 0x4E96E8)],
                isDark: false,
                previewHexes: [0xF4F8FD, 0x3E8CE4, 0xCBE0F8, 0xE3EFFC]
            )

        // MARK: Dark (6)
        case .focusNight:
            MapPalette(
                canvas: Color(hex: 0x1D1E22), dotGrid: Color(hex: 0x31333A),
                rootFill: Color(hex: 0xD4D6DA), rootText: Color(hex: 0x18191C),
                primaryCardFill: Color(hex: 0x4E5057), subtopicCardFill: nil,
                text: Color(hex: 0xECEDF0), secondaryText: Color(hex: 0x9CA0AA),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x2F3137),
                branches: [Color(hex: 0x7A7E88)],
                isDark: true,
                previewHexes: [0x1D1E22, 0xD4D6DA, 0x55575E, 0x55575E]
            )
        case .deepDive:
            MapPalette(
                canvas: Color(hex: 0x0F1424), dotGrid: Color(hex: 0x232B44),
                rootFill: Color(hex: 0x8496C6), rootText: Color(hex: 0x0D1220),
                primaryCardFill: Color(hex: 0x2B3554), subtopicCardFill: nil,
                text: Color(hex: 0xE6ECFA), secondaryText: Color(hex: 0x8E9CC2),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x1D253C),
                branches: [Color(hex: 0x5B6E9E)],
                isDark: true,
                previewHexes: [0x0F1424, 0x8496C6, 0x2B3554, 0x3E4D76]
            )
        case .nightChart:
            MapPalette(
                canvas: Color(hex: 0x161020), dotGrid: Color(hex: 0x2C223D),
                rootFill: Color(hex: 0x9F84C6), rootText: Color(hex: 0x160F22),
                primaryCardFill: Color(hex: 0x3E3054), subtopicCardFill: nil,
                text: Color(hex: 0xEFEAF8), secondaryText: Color(hex: 0xA292BE),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x281F38),
                branches: [Color(hex: 0x735B98)],
                isDark: true,
                previewHexes: [0x161020, 0x9F84C6, 0x3E3054, 0x544172]
            )
        case .secretForest:
            MapPalette(
                canvas: Color(hex: 0x131610), dotGrid: Color(hex: 0x272D20),
                rootFill: Color(hex: 0x768732), rootText: Color(hex: 0xF7F9EE),
                primaryCardFill: Color(hex: 0x31391B), subtopicCardFill: Color(hex: 0x232915),
                text: Color(hex: 0xE8EEDE), secondaryText: Color(hex: 0x95A182),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x232915),
                branches: [Color(hex: 0x62712B)],
                isDark: true,
                previewHexes: [0x131610, 0x768732, 0x31391B, 0x232915]
            )
        case .volcano:
            MapPalette(
                canvas: Color(hex: 0x1A120F), dotGrid: Color(hex: 0x33241E),
                rootFill: Color(hex: 0x9E5A3C), rootText: Color(hex: 0xFDF5F0),
                primaryCardFill: Color(hex: 0x482A1E), subtopicCardFill: Color(hex: 0x321E16),
                text: Color(hex: 0xF4E8E2), secondaryText: Color(hex: 0xAF9285),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x321E16),
                branches: [Color(hex: 0x824B33)],
                isDark: true,
                previewHexes: [0x1A120F, 0x9E5A3C, 0x482A1E, 0x321E16]
            )
        case .dreamLake:
            MapPalette(
                canvas: Color(hex: 0x0E1819), dotGrid: Color(hex: 0x1F3234),
                rootFill: Color(hex: 0x4E8A89), rootText: Color(hex: 0xF2FAFA),
                primaryCardFill: Color(hex: 0x203C3E), subtopicCardFill: Color(hex: 0x172B2D),
                text: Color(hex: 0xE4F2F2), secondaryText: Color(hex: 0x86A8A8),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x172B2D),
                branches: [Color(hex: 0x3E7171)],
                isDark: true,
                previewHexes: [0x0E1819, 0x4E8A89, 0x203C3E, 0x172B2D]
            )
        }
    }

    @MainActor
    var swatchImage: Image {
        if let cached = ThemeSwatchCache.images[self] { return cached }
        let hexes = palette.previewHexes
        #if os(macOS)
        let size = NSSize(width: 28, height: 14)
        let nsImage = NSImage(size: size, flipped: false) { rect in
            Self.nsColor(hexes[0]).setFill()
            let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            pill.fill()
            NSColor.gray.withAlphaComponent(0.35).setStroke()
            pill.lineWidth = 0.7
            pill.stroke()
            for (idx, h) in hexes.dropFirst().prefix(3).enumerated() {
                Self.nsColor(h).setFill()
                NSBezierPath(ovalIn: NSRect(x: 3.5 + CGFloat(idx) * 7.5, y: 3.5, width: 7, height: 7)).fill()
            }
            return true
        }
        nsImage.isTemplate = false
        let img = Image(nsImage: nsImage)
        #else
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 14))
        let uiImage = renderer.image { ctx in
            let pill = UIBezierPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: 27, height: 13), cornerRadius: 4)
            Self.uiColor(hexes[0]).setFill()
            pill.fill()
            UIColor.gray.withAlphaComponent(0.35).setStroke()
            pill.lineWidth = 0.7
            pill.stroke()
            for (idx, h) in hexes.dropFirst().prefix(3).enumerated() {
                Self.uiColor(h).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 3.5 + CGFloat(idx) * 7.5, y: 3.5, width: 7, height: 7))
            }
        }.withRenderingMode(.alwaysOriginal)
        let img = Image(uiImage: uiImage)
        #endif
        ThemeSwatchCache.images[self] = img
        return img
    }

    #if os(macOS)
    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
    #else
    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
    #endif
}

@MainActor
private enum ThemeSwatchCache {
    static var images: [MapTheme: Image] = [:]
}

// MARK: - Unified Two-Tab `[ 结构 | 配色 ]` Inspector Panel

struct MapAppearanceInspector: View {
    private enum InspectorTab: String, CaseIterable, Identifiable {
        case structure = "结构"
        case palette = "配色"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let store: DocumentStore
    @State private var activeTab: InspectorTab = .structure

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private static let quickBackgroundPresets: [(title: String, hex: String)] = [
        ("纯白", "#FFFFFF"),
        ("冷灰纸", "#F2F4F7"),
        ("暖羊皮", "#FAF6EE"),
        ("护眼绿", "#EEF6EC"),
        ("浅雾灰", "#E6E8EC"),
        ("极夜黑", "#16171A"),
        ("深海夜", "#101624"),
    ]

    private var customBgColorBinding: Binding<Color> {
        Binding(
            get: {
                store.mapTheme.palette
                    .resolved(
                        customBackgroundHex: store.mapBackgroundHex,
                        rainbowScheme: store.mapRainbowScheme,
                        branchColorMode: store.mapBranchColorMode
                    )
                    .canvas
            },
            set: { newColor in
                if let hex = newColor.toHexString() {
                    store.setMapBackgroundHex(hex)
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            inspectorHeader
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

            ScrollView {
                if activeTab == .structure {
                    structureTabContent
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                } else {
                    paletteTabContent
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                }
            }
        }
        .background(Theme.groupedBackground)
        .onDisappear {
            store.clearPreviewStyle()
        }
    }

    private var inspectorHeader: some View {
        HStack(spacing: 12) {
            #if os(iOS)
            Button {
                store.clearPreviewStyle()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .nativeGlassButton()
            .buttonBorderShape(.circle)
            #endif

            Picker("导图样式分类", selection: $activeTab) {
                ForEach(InspectorTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Menu {
                Toggle("统一同级主题长度", isOn: Binding(
                    get: { store.mapUniformWidth },
                    set: { store.setMapUniformWidth($0) }
                ))
                Toggle("紧凑导图布局", isOn: Binding(
                    get: { store.mapCompact },
                    set: { store.setMapCompact($0) }
                ))
                Toggle("显示节点备注正文", isOn: Binding(
                    get: { store.mapShowNotes },
                    set: { store.setMapShowNotes($0) }
                ))
                Divider()
                ExpandLevelMenu(store: store)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .nativeGlassButton()
            .buttonBorderShape(.circle)
        }
    }

    // MARK: Tab 1 — Dual Layout Kernel + Named Connector Settings + 54 Visual Structure Presets

    private var structureTabContent: some View {
        let current = store.currentStructurePreset
        return VStack(alignment: .leading, spacing: 16) {
            // 1. Layout Kernel & Connector Style Quick Card
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    Text("排版算法")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Picker("排版算法", selection: Binding(
                        get: { store.mapLayoutMode },
                        set: { store.setMapLayoutMode($0) }
                    )) {
                        ForEach(MapLayoutMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 196)
                }

                Divider()

                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("连线与终点风格")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            ForEach(MapLineFinishStyle.allCases, id: \.self) { finish in
                                Button {
                                    store.setMapLineFinish(finish)
                                } label: {
                                    if store.mapLineFinish == finish {
                                        Label(finish.title, systemImage: "checkmark")
                                    } else {
                                        Text(finish.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text("终点：\(store.mapLineFinish.title)")
                                Image(systemName: "chevron.up.chevron.down")
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(MapNamedStructureSetting.builtins) { item in
                                let isMatch = store.mapEdge == item.edgeStyle && store.mapLineFinish == item.lineFinish
                                Button {
                                    store.applyNamedStructureSetting(item)
                                    app.preferences.defaultMapEdge = item.edgeStyle
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 4) {
                                            Image(systemName: item.edgeStyle.systemImage)
                                                .font(.system(size: 11, weight: .semibold))
                                            Text(item.title)
                                                .font(.caption.weight(.semibold))
                                        }
                                        Text(item.subtitle)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isMatch ? Color.indigo.opacity(0.14) : Color.primary.opacity(0.05))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(isMatch ? Color.indigo : Color.clear, lineWidth: 1.3)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8)
            )

            // 2. 54 Visual Structure Presets across 5 Categories
            ForEach(MapStructureCategory.allCases) { category in
                VStack(alignment: .leading, spacing: 9) {
                    Text(category.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)

                    LazyVGrid(columns: threeColumns, spacing: 10) {
                        ForEach(MapStructurePreset.presets(in: category)) { preset in
                            StructurePresetCard(
                                preset: preset,
                                isSelected: preset == current
                            ) {
                                store.setMapStructurePreset(preset)
                                app.preferences.defaultMapStructure = preset.structure
                                app.preferences.defaultMapNodeShape = preset.nodeShape
                                app.preferences.defaultMapEdge = preset.edgeStyle
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: Tab 2 — Canvas Background + 6 Seven-Color Rainbow Schemes + 15 Light/Dark Base Themes

    private var paletteTabContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            // 1. Custom Canvas Background Colour Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("画布背景色")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    if store.mapBackgroundHex != nil {
                        Button("恢复默认") {
                            store.setMapBackgroundHex(nil)
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    ColorPicker("画布背景色", selection: customBgColorBinding, supportsOpacity: false)
                        .labelsHidden()
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.quickBackgroundPresets, id: \.hex) { item in
                            let isCurrent = store.mapBackgroundHex?.uppercased() == item.hex
                            Button {
                                store.setMapBackgroundHex(item.hex)
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Color(hexString: item.hex) ?? .white)
                                        .frame(width: 14, height: 14)
                                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.8))
                                    Text(item.title)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .fill(isCurrent ? Color.primary.opacity(0.14) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(isCurrent ? Color.primary.opacity(0.65) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8)
            )

            // 2. Seven-Colour Rainbow Branch Palettes (`晴虹 · 霜岩 · 轻云 · 丹青 · 青瓷 · 烟雨`) + `分层润色 / 仅线条`
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("七彩分支色板")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                    Spacer()
                    if store.mapRainbowScheme != .none {
                        Picker("分支着色模式", selection: Binding(
                            get: { store.mapBranchColorMode },
                            set: { store.setMapBranchColorMode($0) }
                        )) {
                            ForEach(MapBranchColorMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 152)

                        Button("关闭七彩") {
                            store.setMapRainbowScheme(.none)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                    }
                }

                LazyVGrid(columns: twoColumns, spacing: 10) {
                    ForEach(MapRainbowScheme.activePalettes) { scheme in
                        RainbowSchemeSwatchCard(
                            scheme: scheme,
                            isSelected: store.mapRainbowScheme == scheme
                        ) {
                            store.setMapRainbowScheme(store.mapRainbowScheme == scheme ? .none : scheme)
                        } onHoverPreview: { hovering in
                            #if os(macOS)
                            if hovering && store.mapRainbowScheme != scheme {
                                store.setPreviewStyle(rainbowScheme: scheme)
                            } else if !hovering {
                                store.clearPreviewStyle()
                            }
                            #endif
                        }
                    }
                }
            }

            // 3. Minimalist, Light, and Dark Base Theme Grids (3 columns)
            ForEach(MapTheme.Tier.allCases, id: \.self) { tier in
                VStack(alignment: .leading, spacing: 9) {
                    Text(tier.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)

                    LazyVGrid(columns: threeColumns, spacing: 10) {
                        ForEach(MapTheme.themes(in: tier), id: \.self) { theme in
                            ThemeSwatchCard(
                                theme: theme,
                                isSelected: store.mapTheme == theme
                            ) {
                                store.setMapTheme(theme)
                                app.preferences.defaultMapTheme = theme
                            } onHoverPreview: { hovering in
                                #if os(macOS)
                                if hovering && store.mapTheme != theme {
                                    store.setPreviewStyle(theme: theme)
                                } else if !hovering {
                                    store.clearPreviewStyle()
                                }
                                #endif
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, 4)
    }
}

typealias MapAppearancePopover = MapAppearanceInspector

/// Seven-colour rainbow branch palette card (`晴虹 / 霜岩 / 轻云 / 丹青 / 青瓷 / 烟雨`).
struct RainbowSchemeSwatchCard: View {
    let scheme: MapRainbowScheme
    let isSelected: Bool
    let action: () -> Void
    var onHoverPreview: ((Bool) -> Void)? = nil

    var body: some View {
        let tokens = scheme.branches
        let bg = Color(hex: scheme.recommendedCanvasHex)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(scheme.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x22252C))
                    Spacer(minLength: 4)
                    Text(scheme.subtitle.components(separatedBy: " · ").first ?? "")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color(hex: 0x68707D))
                }

                HStack(spacing: 4) {
                    ForEach(Array(tokens.enumerated()), id: \.offset) { _, tok in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(hex: tok.solidBg))
                            .frame(maxWidth: .infinity)
                            .frame(height: 11)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.indigo : Color.black.opacity(0.08),
                        lineWidth: isSelected ? 2.0 : 0.8
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            onHoverPreview?(hovering)
        }
    }
}

/// Clean 3-tier hierarchy swatch card matching reference screenshots (`[Title]` on top, `[Root | L1 | L2]` below).
struct ThemeSwatchCard: View {
    let theme: MapTheme
    let isSelected: Bool
    let action: () -> Void
    var onHoverPreview: ((Bool) -> Void)? = nil

    var body: some View {
        let p = theme.palette
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Text(theme.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.cardTitleColor)
                    .lineLimit(1)

                HStack(alignment: .bottom, spacing: 5) {
                    // Tier 0: Root preview
                    if p.rootIsUnderline {
                        Capsule()
                            .fill(Color(hex: 0xB8BDC7))
                            .frame(width: 24, height: 2.2)
                    } else if let border = p.rootBorder {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(p.rootFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .strokeBorder(border, lineWidth: 1.5)
                            )
                            .frame(width: 24, height: 13)
                    } else {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(p.rootFill)
                            .frame(width: 24, height: 13)
                    }

                    // Tier 1: Primary topic preview
                    if let l1 = p.primaryCardFill {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(l1)
                            .frame(width: 16, height: 9.5)
                    } else {
                        Capsule()
                            .fill(p.branches.first?.opacity(0.65) ?? Color.gray.opacity(0.45))
                            .frame(width: 15, height: 2)
                    }

                    // Tier 2: Subtopic preview
                    if let l2 = p.subtopicCardFill {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(l2)
                            .frame(width: 12, height: 8)
                    } else {
                        Capsule()
                            .fill(p.branches.first?.opacity(0.55) ?? Color.gray.opacity(0.38))
                            .frame(width: 11, height: 1.8)
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(p.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? Color.indigo
                            : (p.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)),
                        lineWidth: isSelected ? 2.0 : 0.8
                    )
            )
            .shadow(color: .black.opacity(p.isDark ? 0.18 : 0.04), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            onHoverPreview?(hovering)
        }
    }
}

