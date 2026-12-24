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
    // Fresh curated 9-color marker palette (Coral, Tangerine, AmberGold, Mint, Teal, Sky, Indigo, Violet, Slate)
    static let vividRed = Color(hex: 0xEE5A66)
    static let vividOrange = Color(hex: 0xF28B3C)
    static let vividYellow = Color(hex: 0xE2A418) // Rich golden amber so white numeral "3" has crisp contrast
    static let vividGreen = Color(hex: 0x2DB87B)
    static let vividTeal = Color(hex: 0x1CA9B3)
    static let vividBlue = Color(hex: 0x3393F2)
    static let vividIndigo = Color(hex: 0x5B6CE8)
    static let vividPurple = Color(hex: 0xA26BE8)
    static let vividGray = Color(hex: 0x8A95A5)

    var title: String {
        switch self {
        case .dotRed: "珊瑚红圆标"
        case .dotOrange: "暖橘圆标"
        case .dotYellow: "琥珀金圆标"
        case .dotGreen: "薄荷绿圆标"
        case .dotTeal: "海青圆标"
        case .dotBlue: "晴空蓝圆标"
        case .dotIndigo: "靛蓝圆标"
        case .dotPurple: "丁香紫圆标"
        case .dotGray: "岩灰圆标"
        case .p1: "优先级 1"
        case .p2: "优先级 2"
        case .p3: "优先级 3"
        case .p4: "优先级 4"
        case .p5: "优先级 5"
        case .p6: "优先级 6"
        case .p7: "优先级 7"
        case .p8: "优先级 8"
        case .p9: "优先级 9"
        case .prog0: "未开始 0%"
        case .prog25: "进度 25%"
        case .prog50: "进度 50%"
        case .prog75: "进度 75%"
        case .prog100: "已完成 100%"
        case .progPause: "已暂停"
        case .progReview: "待复核"
        case .progBlocked: "阻塞中"
        case .progCancel: "已取消"
        case .flagRed: "珊瑚旗"
        case .flagOrange: "暖橘旗"
        case .flagYellow: "琥珀旗"
        case .flagGreen: "薄荷旗"
        case .flagTeal: "海青旗"
        case .flagBlue: "晴空旗"
        case .flagIndigo: "靛蓝旗"
        case .flagPurple: "丁香旗"
        case .flagGray: "岩灰旗"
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
        case .dotOrange, .p2, .progPause, .progBlocked, .flagOrange, .warning, .bolt, .bell, .stickerRocket, .stickerPencil:
            Self.vividOrange
        case .dotYellow, .p3, .flagYellow, .star, .idea, .crown, .key, .stickerTrophy, .stickerBulb, .stickerMedal, .stickerSparkles:
            Self.vividYellow
        case .dotGreen, .p4, .prog100, .flagGreen, .book, .thumbsUp, .stickerBook, .stickerClover, .stickerCheck:
            Self.vividGreen
        case .dotTeal, .p5, .flagTeal, .stickerCompass:
            Self.vividTeal
        case .dotBlue, .p6, .prog25, .prog50, .prog75, .flagBlue, .pin, .tag, .clock, .link, .bookmark, .stickerMagnifier, .stickerGem:
            Self.vividBlue
        case .dotIndigo, .p7, .progReview, .flagIndigo:
            Self.vividIndigo
        case .dotPurple, .p8, .flagPurple, .question, .brain, .formula, .stickerPuzzle:
            Self.vividPurple
        case .dotGray, .p9, .prog0, .flagGray:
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
        case .p8: 8
        case .p9: 9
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
        case .dotRed, .dotOrange, .dotYellow, .dotGreen, .dotTeal, .dotBlue, .dotIndigo, .dotPurple, .dotGray:
            "circle.fill"
        case .p1: "1.square.fill"
        case .p2: "2.square.fill"
        case .p3: "3.square.fill"
        case .p4: "4.square.fill"
        case .p5: "5.square.fill"
        case .p6: "6.square.fill"
        case .p7: "7.square.fill"
        case .p8: "8.square.fill"
        case .p9: "9.square.fill"
        case .prog0: "circle"
        case .prog25: "chart.pie.fill"
        case .prog50: "circle.lefthalf.filled"
        case .prog75: "chart.pie.fill"
        case .prog100: "checkmark.circle.fill"
        case .progPause: "pause.circle.fill"
        case .progReview: "eye.circle.fill"
        case .progBlocked: "exclamationmark.circle.fill"
        case .progCancel: "xmark.circle.fill"
        case .flagRed, .flagOrange, .flagYellow, .flagGreen, .flagTeal, .flagBlue, .flagIndigo, .flagPurple, .flagGray:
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

    static let colorDots: [NodeMarker] = [.dotRed, .dotOrange, .dotYellow, .dotGreen, .dotTeal, .dotBlue, .dotIndigo, .dotPurple, .dotGray]
    static let priorities: [NodeMarker] = [.p1, .p2, .p3, .p4, .p5, .p6, .p7, .p8, .p9]
    static let progresses: [NodeMarker] = [.prog0, .prog25, .prog50, .prog75, .prog100, .progPause, .progReview, .progBlocked, .progCancel]
    static let flags: [NodeMarker] = [.flagRed, .flagOrange, .flagYellow, .flagGreen, .flagTeal, .flagBlue, .flagIndigo, .flagPurple, .flagGray]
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
                .foregroundStyle(Color.white)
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
        } else if marker == .progPause || marker == .progCancel || marker == .progReview || marker == .progBlocked {
            let icon: String = switch marker {
            case .progPause: "pause.fill"
            case .progReview: "eye.fill"
            case .progBlocked: "exclamationmark"
            default: "xmark"
            }
            ZStack {
                Circle().fill(marker.color)
                Image(systemName: icon)
                    .font(.system(size: size * 0.46, weight: .heavy))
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
        // 浅色 (6 套单色系梯度)
        case .inkDraft: "素墨"
        case .mistSlate: "海盐"
        case .breezeGreen: "松露"
        case .warmPaper: "琥珀"
        case .pulseCoral: "绯樱"
        case .voyageBlue: "鸢尾"
        // 深色 (6 套单色系梯度)
        case .focusNight: "曜石"
        case .deepDive: "深潜"
        case .secretForest: "幽林"
        case .volcano: "熔岩"
        case .nightChart: "绯夜"
        case .dreamLake: "星渊"
        }
    }

    /// Minimalist templates draw depth-1 topics as clean underlines instead of filled cards.
    var isUnderlineTemplate: Bool {
        self == .pureLine || self == .clearFrame || self == .plainPage
    }

    /// Deeper subtopics (`depth >= 2`) use filled cards in lush themes and clean underlines in minimal ones.
    var usesSubtopicCards: Bool {
        palette.subtopicCardFill != nil
    }

    /// High-contrast UI accent colour for file rows (`LibraryView`) and outline markers (`OutlinerView`)
    /// so dark-root themes remain crystal-clear on dark mode list cells (`#1C1C1E`).
    func uiIconTint(for colorScheme: ColorScheme) -> Color {
        let isDarkUI = (colorScheme == .dark)
        switch self {
        case .pureLine, .clearFrame, .plainPage, .inkDraft:
            return isDarkUI ? Color(hex: 0xD2D7E0) : Color(hex: 0x2B313B)
        case .mistSlate:
            return isDarkUI ? Color(hex: 0x7AB4FA) : Color(hex: 0x2463B5)
        case .breezeGreen:
            return isDarkUI ? Color(hex: 0x5FD49A) : Color(hex: 0x1D7A4E)
        case .warmPaper:
            return isDarkUI ? Color(hex: 0xF2B863) : Color(hex: 0xB86A14)
        case .pulseCoral:
            return isDarkUI ? Color(hex: 0xF5849E) : Color(hex: 0xC42B52)
        case .voyageBlue:
            return isDarkUI ? Color(hex: 0xB695FA) : Color(hex: 0x6735C9)
        case .focusNight:
            return isDarkUI ? Color(hex: 0xE2E5EC) : Color(hex: 0x353942)
        case .deepDive:
            return isDarkUI ? Color(hex: 0x5AC2FA) : Color(hex: 0x1D5C8A)
        case .secretForest:
            return isDarkUI ? Color(hex: 0x52D9A6) : Color(hex: 0x1B6B4F)
        case .volcano:
            return isDarkUI ? Color(hex: 0xF5A84B) : Color(hex: 0x9C5514)
        case .nightChart:
            return isDarkUI ? Color(hex: 0xF57D96) : Color(hex: 0x9C2847)
        case .dreamLake:
            return isDarkUI ? Color(hex: 0xB599FA) : Color(hex: 0x57399E)
        }
    }

    /// Title accent colour displayed inside `ThemeSwatchCard`.
    var cardTitleColor: Color {
        switch self {
        case .pureLine, .clearFrame, .plainPage, .inkDraft:
            Color(hex: 0x1F242D)
        case .mistSlate:
            Color(hex: 0x1D4E89)
        case .breezeGreen:
            Color(hex: 0x166534)
        case .warmPaper:
            Color(hex: 0x9A4B0C)
        case .pulseCoral:
            Color(hex: 0xA81D42)
        case .voyageBlue:
            Color(hex: 0x5528B0)
        case .focusNight:
            Color(hex: 0xECEDF2)
        case .deepDive:
            Color(hex: 0x93D5FA)
        case .secretForest:
            Color(hex: 0x86E5C0)
        case .volcano:
            Color(hex: 0xF7C179)
        case .nightChart:
            Color(hex: 0xFAA4B6)
        case .dreamLake:
            Color(hex: 0xCBB8FA)
        }
    }

    var palette: MapPalette {
        switch self {
        // MARK: Legacy Minimalist Light (retained for backward compatibility)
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

        // MARK: 浅色 — 6 Single-Hue Monochromatic Light Depth Gradients
        case .inkDraft: // 素墨（灰阶单色）
            MapPalette(
                canvas: Color(hex: 0xF9FAFB), dotGrid: Color(hex: 0xE2E6EC),
                rootFill: Color(hex: 0x1F242D), rootText: .white,
                primaryCardFill: Color(hex: 0xDCE1E8), subtopicCardFill: Color(hex: 0xEEF1F5),
                text: Color(hex: 0x1F242D), secondaryText: Color(hex: 0x5A6372),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xEEF1F5),
                branches: [Color(hex: 0x646E7D)],
                isDark: false,
                previewHexes: [0xF9FAFB, 0x1F242D, 0xDCE1E8, 0xEEF1F5]
            )
        case .mistSlate: // 海盐（冷蓝单色）
            MapPalette(
                canvas: Color(hex: 0xF6FAFE), dotGrid: Color(hex: 0xD8E7F8),
                rootFill: Color(hex: 0x1D5BA6), rootText: .white,
                primaryCardFill: Color(hex: 0xCCE1FA), subtopicCardFill: Color(hex: 0xE6F1FD),
                text: Color(hex: 0x142E4F), secondaryText: Color(hex: 0x4A6B94),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xE6F1FD),
                branches: [Color(hex: 0x3B7DD1)],
                isDark: false,
                previewHexes: [0xF6FAFE, 0x1D5BA6, 0xCCE1FA, 0xE6F1FD]
            )
        case .breezeGreen: // 松露（森绿单色）
            MapPalette(
                canvas: Color(hex: 0xF5FBF8), dotGrid: Color(hex: 0xD4ECDF),
                rootFill: Color(hex: 0x1B7349), rootText: .white,
                primaryCardFill: Color(hex: 0xC6EAD7), subtopicCardFill: Color(hex: 0xE4F6EC),
                text: Color(hex: 0x123826), secondaryText: Color(hex: 0x45735C),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xE4F6EC),
                branches: [Color(hex: 0x2F9664)],
                isDark: false,
                previewHexes: [0xF5FBF8, 0x1B7349, 0xC6EAD7, 0xE4F6EC]
            )
        case .warmPaper: // 琥珀（暖金单色）
            MapPalette(
                canvas: Color(hex: 0xFFFBF3), dotGrid: Color(hex: 0xF2E3C9),
                rootFill: Color(hex: 0xB86214), rootText: .white,
                primaryCardFill: Color(hex: 0xF8DFB8), subtopicCardFill: Color(hex: 0xFCF0DB),
                text: Color(hex: 0x42250A), secondaryText: Color(hex: 0x8A633D),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xFCF0DB),
                branches: [Color(hex: 0xD4802A)],
                isDark: false,
                previewHexes: [0xFFFBF3, 0xB86214, 0xF8DFB8, 0xFCF0DB]
            )
        case .pulseCoral: // 绯樱（玫瑰单色）
            MapPalette(
                canvas: Color(hex: 0xFFF7F9), dotGrid: Color(hex: 0xF5D8E0),
                rootFill: Color(hex: 0xC22952), rootText: .white,
                primaryCardFill: Color(hex: 0xF8CFD9), subtopicCardFill: Color(hex: 0xFDE8ED),
                text: Color(hex: 0x471222), secondaryText: Color(hex: 0x8E4C5F),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xFDE8ED),
                branches: [Color(hex: 0xDC4C72)],
                isDark: false,
                previewHexes: [0xFFF7F9, 0xC22952, 0xF8CFD9, 0xFDE8ED]
            )
        case .voyageBlue: // 鸢尾（紫罗兰单色）
            MapPalette(
                canvas: Color(hex: 0xFAF8FF), dotGrid: Color(hex: 0xE3DBF8),
                rootFill: Color(hex: 0x6234C2), rootText: .white,
                primaryCardFill: Color(hex: 0xDDD1FA), subtopicCardFill: Color(hex: 0xEFE9FD),
                text: Color(hex: 0x26144F), secondaryText: Color(hex: 0x634E91),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0xEFE9FD),
                branches: [Color(hex: 0x7E54DB)],
                isDark: false,
                previewHexes: [0xFAF8FF, 0x6234C2, 0xDDD1FA, 0xEFE9FD]
            )

        // MARK: 深色 — 6 Single-Hue Monochromatic Dark Depth Gradients
        case .focusNight: // 曜石（灰阶暗色）
            MapPalette(
                canvas: Color(hex: 0x14161A), dotGrid: Color(hex: 0x282C34),
                rootFill: Color(hex: 0xDFE3EA), rootText: Color(hex: 0x14161A),
                primaryCardFill: Color(hex: 0x323742), subtopicCardFill: Color(hex: 0x22262E),
                text: Color(hex: 0xECEFF4), secondaryText: Color(hex: 0x9AA2B0),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x22262E),
                branches: [Color(hex: 0x757D8C)],
                isDark: true,
                previewHexes: [0x14161A, 0xDFE3EA, 0x323742, 0x22262E]
            )
        case .deepDive: // 深潜（深蓝暗色）
            MapPalette(
                canvas: Color(hex: 0x0E1624), dotGrid: Color(hex: 0x1E2D47),
                rootFill: Color(hex: 0x3B9AE8), rootText: Color(hex: 0xFFFFFF),
                primaryCardFill: Color(hex: 0x1C3454), subtopicCardFill: Color(hex: 0x15253D),
                text: Color(hex: 0xE6F0FC), secondaryText: Color(hex: 0x8BA8CC),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x15253D),
                branches: [Color(hex: 0x4A89C4)],
                isDark: true,
                previewHexes: [0x0E1624, 0x3B9AE8, 0x1C3454, 0x15253D]
            )
        case .secretForest: // 幽林（深绿暗色）
            MapPalette(
                canvas: Color(hex: 0x0E1A16), dotGrid: Color(hex: 0x1D332B),
                rootFill: Color(hex: 0x2FB580), rootText: Color(hex: 0xFFFFFF),
                primaryCardFill: Color(hex: 0x193D30), subtopicCardFill: Color(hex: 0x132B22),
                text: Color(hex: 0xE4F5EE), secondaryText: Color(hex: 0x82B5A0),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x132B22),
                branches: [Color(hex: 0x3B9B74)],
                isDark: true,
                previewHexes: [0x0E1A16, 0x2FB580, 0x193D30, 0x132B22]
            )
        case .volcano: // 熔岩（暖琥珀暗色）
            MapPalette(
                canvas: Color(hex: 0x1A140F), dotGrid: Color(hex: 0x33271D),
                rootFill: Color(hex: 0xD9822B), rootText: Color(hex: 0xFFFFFF),
                primaryCardFill: Color(hex: 0x472D18), subtopicCardFill: Color(hex: 0x2E1F13),
                text: Color(hex: 0xF7ECE0), secondaryText: Color(hex: 0xC29F7E),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x2E1F13),
                branches: [Color(hex: 0xB87332)],
                isDark: true,
                previewHexes: [0x1A140F, 0xD9822B, 0x472D18, 0x2E1F13]
            )
        case .nightChart: // 绯夜（深玫红暗色）
            MapPalette(
                canvas: Color(hex: 0x1B1216), dotGrid: Color(hex: 0x36222B),
                rootFill: Color(hex: 0xDC5374), rootText: Color(hex: 0xFFFFFF),
                primaryCardFill: Color(hex: 0x4A1E2E), subtopicCardFill: Color(hex: 0x301720),
                text: Color(hex: 0xF8E8EC), secondaryText: Color(hex: 0xC48E9D),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x301720),
                branches: [Color(hex: 0xB84A67)],
                isDark: true,
                previewHexes: [0x1B1216, 0xDC5374, 0x4A1E2E, 0x301720]
            )
        case .dreamLake: // 星渊（深紫暗色）
            MapPalette(
                canvas: Color(hex: 0x141121), dotGrid: Color(hex: 0x292242),
                rootFill: Color(hex: 0x8A64E8), rootText: Color(hex: 0xFFFFFF),
                primaryCardFill: Color(hex: 0x332459), subtopicCardFill: Color(hex: 0x221A3B),
                text: Color(hex: 0xEFEAFC), secondaryText: Color(hex: 0xA696CC),
                topicFillOpacity: 1.0, boxFill: Color(hex: 0x221A3B),
                branches: [Color(hex: 0x7657BF)],
                isDark: true,
                previewHexes: [0x141121, 0x8A64E8, 0x332459, 0x221A3B]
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
    private enum StudioTab: String, CaseIterable, Identifiable {
        case structure = "结构"
        case color = "色彩"
        case shapeAndLine = "线条与节点"
        case canvas = "画布排版"
        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .structure: "point.3.connected.trianglepath.dotted"
            case .color: "paintpalette"
            case .shapeAndLine: "scribble.variable"
            case .canvas: "rectangle.3.group"
            }
        }
    }

    private enum ColorFamilyTab: String, CaseIterable, Identifiable {
        case colorful = "彩色"
        case light = "浅色"
        case dark = "深色"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let store: DocumentStore
    @State private var activeTab: StudioTab = .structure
    @State private var selectedCategory: MapStructureCategory = .mindMap
    @State private var colorFamily: ColorFamilyTab = .colorful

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

    private var activePalette: MapPalette {
        store.mapTheme.palette.resolved(
            customBackgroundHex: store.mapBackgroundHex,
            rainbowScheme: store.mapRainbowScheme,
            branchColorMode: store.mapBranchColorMode
        )
    }

    private var customBgColorBinding: Binding<Color> {
        Binding(
            get: { activePalette.canvas },
            set: { newColor in
                if let hex = newColor.toHexString() {
                    store.setMapBackgroundHex(hex)
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            studioHeader
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

            liveMiniPreviewCard
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            studioTabRail
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            ScrollView {
                Group {
                    switch activeTab {
                    case .structure:
                        structureTabContent
                    case .color:
                        colorTabContent
                    case .shapeAndLine:
                        shapeAndLineTabContent
                    case .canvas:
                        canvasLayoutTabContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.groupedBackground)
        .onAppear {
            if store.mapRainbowScheme != .none {
                colorFamily = .colorful
            } else if store.mapTheme.isDarkTheme {
                colorFamily = .dark
            } else {
                colorFamily = .light
            }
        }
        .onDisappear {
            store.clearPreviewStyle()
        }
    }

    // MARK: - Studio Header & Live Mini Preview

    private var studioHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("样式工作台")
                    .font(.headline.weight(.bold))
                Text("\(store.mapStructure.title) · \(store.mapRainbowScheme != .none ? store.mapRainbowScheme.title : store.mapTheme.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            #if os(iOS)
            Button {
                store.clearPreviewStyle()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .nativeGlassButton()
            .buttonBorderShape(.circle)
            #endif
        }
    }

    private var liveMiniPreviewCard: some View {
        let pal = activePalette
        let branchColors: [Color] = (0..<3).map { idx in
            if store.mapRainbowScheme != .none {
                let tok = store.mapRainbowScheme.token(forBranchIndex: idx)
                return Color(hex: tok.solidBg)
            }
            return pal.branchColor(idx)
        }
        let shapeRadius: CGFloat = store.mapNodeShape == .capsule ? 999 : 6

        return ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(pal.canvas)

            Canvas { ctx, size in
                let rootCenter = CGPoint(x: size.width * 0.27, y: size.height * 0.5)
                let rootW: CGFloat = 68
                let rootH: CGFloat = 26
                let rootRect = CGRect(x: rootCenter.x - rootW / 2, y: rootCenter.y - rootH / 2, width: rootW, height: rootH)
                let childYs: [CGFloat] = [size.height * 0.24, size.height * 0.5, size.height * 0.76]
                let childX = size.width * 0.64

                for (i, cy) in childYs.enumerated() {
                    let bCol = branchColors[i % branchColors.count]
                    let start = CGPoint(x: rootRect.maxX, y: rootRect.midY)
                    let end = CGPoint(x: childX, y: cy)
                    var path = Path()
                    path.move(to: start)
                    switch store.mapEdge {
                    case .straight:
                        path.addLine(to: end)
                    case .elbow:
                        let midX = (start.x + end.x) * 0.5
                        path.addLine(to: CGPoint(x: midX, y: start.y))
                        path.addLine(to: CGPoint(x: midX, y: end.y))
                        path.addLine(to: end)
                    case .curve, .tapered:
                        let dx = (end.x - start.x) * 0.55
                        path.addCurve(
                            to: end,
                            control1: CGPoint(x: start.x + dx, y: start.y),
                            control2: CGPoint(x: end.x - dx, y: end.y)
                        )
                    }
                    ctx.stroke(path, with: .color(bCol), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                    let childRect = CGRect(x: childX, y: cy - 9, width: 64, height: 18)
                    let cPath = Path(roundedRect: childRect, cornerRadius: min(shapeRadius, 9))
                    let fillCol = (store.mapRainbowScheme != .none && store.mapBranchColorMode == .tinted)
                        ? bCol.opacity(0.22)
                        : (pal.subtopicCardFill ?? pal.nodeFill)
                    ctx.fill(cPath, with: .color(fillCol))
                    ctx.stroke(cPath, with: .color(bCol.opacity(0.65)), lineWidth: 1)

                    let lineBar = CGRect(x: childRect.minX + 10, y: childRect.midY - 2, width: 34, height: 4)
                    ctx.fill(Path(roundedRect: lineBar, cornerRadius: 2), with: .color(pal.text.opacity(0.55)))
                }

                let rPath = Path(roundedRect: rootRect, cornerRadius: min(shapeRadius, 13))
                ctx.fill(rPath, with: .color(pal.rootFill))
                let rootBar = CGRect(x: rootRect.minX + 14, y: rootRect.midY - 2.5, width: 40, height: 5)
                ctx.fill(Path(roundedRect: rootBar, cornerRadius: 2.5), with: .color(pal.rootText.opacity(0.9)))
            }
        }
        .frame(height: 82)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.9)
        )
    }

    private var studioTabRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(StudioTab.allCases) { tab in
                    let isSelected = activeTab == tab
                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            activeTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(isSelected ? Theme.monoOnInk(colorScheme) : Color.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            Capsule()
                                .fill(isSelected ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Tab 1: Structure (Category Chips + Preset Grid)

    private var structureTabContent: some View {
        let current = store.currentStructurePreset
        return VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MapStructureCategory.allCases) { category in
                        let isSelected = selectedCategory == category
                        Button {
                            selectedCategory = category
                        } label: {
                            Text(category.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isSelected ? Theme.monoOnInk(colorScheme) : Color.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(isSelected ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.05))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            LazyVGrid(columns: threeColumns, spacing: 10) {
                ForEach(MapStructurePreset.presets(in: selectedCategory)) { preset in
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
        .padding(.top, 2)
    }

    // MARK: - Tab 2: Color (Colorful / Light / Dark + Canvas Background)

    private var colorTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("配色类别", selection: $colorFamily) {
                ForEach(ColorFamilyTab.allCases) { fam in
                    Text(fam.rawValue).tag(fam)
                }
            }
            .pickerStyle(.segmented)

            if colorFamily == .colorful {
                if store.mapRainbowScheme != .none {
                    HStack {
                        Text("分支着色模式")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("分支着色模式", selection: Binding(
                            get: { store.mapBranchColorMode },
                            set: { store.setMapBranchColorMode($0) }
                        )) {
                            ForEach(MapBranchColorMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 160)
                    }
                }

                LazyVGrid(columns: twoColumns, spacing: 10) {
                    ForEach(MapRainbowScheme.activePalettes) { scheme in
                        RainbowSchemeSwatchCard(
                            scheme: scheme,
                            isSelected: store.mapRainbowScheme == scheme
                        ) {
                            store.setMapRainbowScheme(scheme)
                            if store.mapTheme.isDarkTheme {
                                store.setMapTheme(.inkDraft)
                            }
                        }
                    }
                }
            } else {
                let tier: MapTheme.Tier = (colorFamily == .dark) ? .dark : .light
                LazyVGrid(columns: threeColumns, spacing: 10) {
                    ForEach(MapTheme.themes(in: tier), id: \.self) { theme in
                        ThemeSwatchCard(
                            theme: theme,
                            isSelected: store.mapRainbowScheme == .none && store.mapTheme == theme
                        ) {
                            store.setMapRainbowScheme(.none)
                            store.setMapTheme(theme)
                            app.preferences.defaultMapTheme = theme
                        }
                    }
                }
            }

            // Canvas Background Swatch Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("自定义画布背景")
                        .font(.subheadline.weight(.medium))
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
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8))
        }
        .padding(.top, 2)
    }

    // MARK: - Tab 3: Shape & Line

    private var shapeAndLineTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Node Shape Card
            VStack(alignment: .leading, spacing: 9) {
                Text("节点外框形状")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(MapNodeShape.allCases, id: \.self) { shape in
                        let isSelected = store.mapNodeShape == shape
                        Button {
                            store.setMapNodeShape(shape)
                            app.preferences.defaultMapNodeShape = shape
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: shape.systemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                Text(shape.title)
                                    .font(.caption.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(isSelected ? Theme.monoOnInk(colorScheme) : Color.primary)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(isSelected ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.05))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8))

            // Connector Style Presets Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("分支连线风格")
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

                LazyVGrid(columns: twoColumns, spacing: 8) {
                    ForEach(MapNamedStructureSetting.builtins) { item in
                        let isMatch = store.mapEdge == item.edgeStyle && store.mapLineFinish == item.lineFinish
                        Button {
                            store.applyNamedStructureSetting(item)
                            app.preferences.defaultMapEdge = item.edgeStyle
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Image(systemName: item.edgeStyle.systemImage)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(item.title)
                                        .font(.caption.weight(.semibold))
                                }
                                Text(item.subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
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
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8))
        }
        .padding(.top, 2)
    }

    // MARK: - Tab 4: Canvas Layout & Visibility

    private var canvasLayoutTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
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

                Toggle("紧凑导图布局", isOn: Binding(
                    get: { store.mapCompact },
                    set: { store.setMapCompact($0) }
                ))
                .font(.subheadline)

                Toggle("统一同级主题长度", isOn: Binding(
                    get: { store.mapUniformWidth },
                    set: { store.setMapUniformWidth($0) }
                ))
                .font(.subheadline)

                Toggle("展开显示节点备注正文", isOn: Binding(
                    get: { store.mapShowNotes },
                    set: { store.setMapShowNotes($0) }
                ))
                .font(.subheadline)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8))

            VStack(alignment: .leading, spacing: 10) {
                Text("快速展开层级")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(1...4, id: \.self) { level in
                        Button("\(level)层") {
                            store.expand(toLevel: level)
                        }
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
                        .buttonStyle(.plain)
                    }
                    Button("全部") {
                        store.setAllCollapsed(false)
                    }
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardBackground))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8))
        }
        .padding(.top, 2)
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

