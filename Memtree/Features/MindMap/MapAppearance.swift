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

extension MapStructure {
    var title: String {
        switch self {
        case .balanced: "双向导图"
        case .right: "向右逻辑图"
        case .left: "向左逻辑图"
        case .down: "组织架构"
        case .tree: "目录树"
        }
    }

    var shortTitle: String {
        switch self {
        case .balanced: "双向"
        case .right: "向右"
        case .left: "向左"
        case .down: "向下"
        case .tree: "目录树"
        }
    }

    var systemImage: String {
        switch self {
        case .balanced: "arrow.left.and.right"
        case .right: "arrow.right.to.line"
        case .left: "arrow.left.to.line"
        case .down: "arrow.down.to.line"
        case .tree: "list.bullet.indent"
        }
    }

    /// Deeper nodes are drawn as text on a branch line (not boxes).
    var usesUnderlineTopics: Bool {
        switch self {
        case .balanced, .right, .left: true
        case .down, .tree: false
        }
    }
}

extension MapEdgeStyle {
    var title: String {
        switch self {
        case .curve: "柔和曲线"
        case .elbow: "圆角折线"
        case .straight: "直线"
        case .tapered: "渐细枝干"
        }
    }

    var shortTitle: String {
        switch self {
        case .curve: "曲线"
        case .elbow: "折线"
        case .straight: "直线"
        case .tapered: "渐细"
        }
    }

    var systemImage: String {
        switch self {
        case .curve: "point.topleft.down.to.point.bottomright.curvepath"
        case .elbow: "arrow.turn.down.right"
        case .straight: "line.diagonal"
        case .tapered: "scribble.variable"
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

// MARK: - Harmonious Fresh Theme Palettes & New Templates

/// Colours of one mind-map theme. Canvas, root node, topic block tint, subtopic card fill
/// and branch connectors are specifically balanced for effortless reading.
struct MapPalette {
    var canvas: Color
    var dotGrid: Color
    var rootFill: Color
    var rootText: Color
    var text: Color
    var secondaryText: Color
    var topicFillOpacity: Double
    var boxFill: Color
    var branches: [Color]
    var isDark: Bool
    /// Raw hex colours `[canvas, root, branch0, branch1, branch2]` for visual theme swatches.
    var previewHexes: [UInt32]

    func branchColor(_ index: Int?) -> Color {
        guard let index, !branches.isEmpty else { return secondaryText }
        return branches[index % branches.count]
    }
}

extension MapTheme {
    var title: String {
        switch self {
        case .underline: "缤纷下划线"
        case .capsule: "糖果胶囊"
        case .ocean: "晴空"
        case .mint: "薄荷"
        case .mist: "晨雾"
        case .meadow: "竹青"
        case .lemon: "柠光"
        case .lavender: "晴紫"
        case .sakura: "樱粉"
        case .amber: "暖砂"
        case .ink: "墨夜"
        case .dusk: "星夜"
        }
    }

    /// Template 1 (`image1.png`): black rounded-rect root, unboxed bold primary topics with thick vivid bottom underline bar,
    /// and orthogonal elbow connectors running into colored underlines on sub-topics.
    var isUnderlineTemplate: Bool { self == .underline }

    /// Template 2 (`image2.png`): black full-capsule root, solid vivid candy-colored full-capsule primary topics with dark ink text,
    /// and orthogonal elbow connectors running into colored underlines on sub-topics.
    var isCapsuleTemplate: Bool { self == .capsule }

    var palette: MapPalette {
        switch self {
        case .underline:
            // Pure crisp white canvas + solid jet-black root + vivid rainbow thick-underline primary topics
            MapPalette(
                canvas: Color(hex: 0xFFFFFF), dotGrid: Color(hex: 0xE6E9EF),
                rootFill: Color(hex: 0x0A0A0C), rootText: .white,
                text: Color(hex: 0x111317), secondaryText: Color(hex: 0x5E6673),
                topicFillOpacity: 0.0, boxFill: .white,
                branches: [0xFF6464, 0xFFA057, 0x8CD1A8, 0x7AD9CA, 0x6CC5FA, 0xD98CFA].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xFFFFFF, 0x0A0A0C, 0xFF6464, 0x8CD1A8, 0x6CC5FA]
            )
        case .capsule:
            // Pure crisp white canvas + solid jet-black capsule root + vivid pastel-candy capsule primary topics
            MapPalette(
                canvas: Color(hex: 0xFFFFFF), dotGrid: Color(hex: 0xE6E9EF),
                rootFill: Color(hex: 0x0A0A0C), rootText: .white,
                text: Color(hex: 0x14161A), secondaryText: Color(hex: 0x5E6673),
                topicFillOpacity: 1.0, boxFill: .white,
                branches: [0xFF6B6B, 0xFFA25B, 0x92D3AC, 0x82DDD0, 0x6EC6FA, 0xDA8FFA].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xFFFFFF, 0x0A0A0C, 0xFF6B6B, 0xFFA25B, 0x6EC6FA]
            )
        case .ocean:
            // Fresh airy sky-white canvas + crisp royal-sky root + refreshing multi-colour branches
            MapPalette(
                canvas: Color(hex: 0xF7FAFD), dotGrid: Color(hex: 0xDAE4F0),
                rootFill: Color(hex: 0x2563EB), rootText: .white,
                text: Color(hex: 0x1E293B), secondaryText: Color(hex: 0x64748B),
                topicFillOpacity: 0.13, boxFill: .white,
                branches: [0x3B82F6, 0x10B981, 0xF59E0B, 0xEC4899, 0x8B5CF6, 0x06B6D4].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xF7FAFD, 0x2563EB, 0x3B82F6, 0x10B981, 0xF59E0B]
            )
        case .mint:
            // Refreshing mint-cream canvas + jade-teal root + botanical spring branches
            MapPalette(
                canvas: Color(hex: 0xF3FBF8), dotGrid: Color(hex: 0xCFE8DF),
                rootFill: Color(hex: 0x0D9488), rootText: .white,
                text: Color(hex: 0x13332E), secondaryText: Color(hex: 0x527871),
                topicFillOpacity: 0.14, boxFill: .white,
                branches: [0x14B8A6, 0x0EA5E9, 0x22C55E, 0xF59E0B, 0x6366F1, 0xEC4899].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xF3FBF8, 0x0D9488, 0x14B8A6, 0x0EA5E9, 0x22C55E]
            )
        case .mist:
            // Clean Nordic slate-white + calm navy-slate root + balanced soft-vivid branches
            MapPalette(
                canvas: Color(hex: 0xF6F8FB), dotGrid: Color(hex: 0xDAE0E8),
                rootFill: Color(hex: 0x334E68), rootText: .white,
                text: Color(hex: 0x1F2933), secondaryText: Color(hex: 0x616E7C),
                topicFillOpacity: 0.13, boxFill: .white,
                branches: [0x4A7BD0, 0x3AA77D, 0xE67E5A, 0xD99B26, 0x8E6CC9, 0x2A9D8F].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xF6F8FB, 0x334E68, 0x4A7BD0, 0x3AA77D, 0xE67E5A]
            )
        case .meadow:
            // Soft celadon-green canvas + deep bamboo root + woodland accents
            MapPalette(
                canvas: Color(hex: 0xF4F9F3), dotGrid: Color(hex: 0xD4E5D0),
                rootFill: Color(hex: 0x2D6A4F), rootText: .white,
                text: Color(hex: 0x1B3022), secondaryText: Color(hex: 0x58725F),
                topicFillOpacity: 0.14, boxFill: Color(hex: 0xFCFDFB),
                branches: [0x40916C, 0x219EBC, 0xE09F3E, 0xE76F51, 0x6C8EAD, 0x8E7DBE].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xF4F9F3, 0x2D6A4F, 0x40916C, 0x219EBC, 0xE09F3E]
            )
        case .lemon:
            // Sunlit warm cream canvas + tangerine-coral root + lively citrus & turquoise branches
            MapPalette(
                canvas: Color(hex: 0xFEFDF6), dotGrid: Color(hex: 0xECE5CD),
                rootFill: Color(hex: 0xEA580C), rootText: .white,
                text: Color(hex: 0x292524), secondaryText: Color(hex: 0x78716C),
                topicFillOpacity: 0.13, boxFill: .white,
                branches: [0xF97316, 0xEAB308, 0x10B981, 0x3B82F6, 0xEC4899, 0x8B5CF6].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xFEFDF6, 0xEA580C, 0xF97316, 0xEAB308, 0x10B981]
            )
        case .lavender:
            // Airy iris-white canvas + soft violet root + periwinkle, mint & rose branches
            MapPalette(
                canvas: Color(hex: 0xF8F7FF), dotGrid: Color(hex: 0xDFDCF4),
                rootFill: Color(hex: 0x6D28D9), rootText: .white,
                text: Color(hex: 0x251E3E), secondaryText: Color(hex: 0x6E668A),
                topicFillOpacity: 0.13, boxFill: .white,
                branches: [0x8B5CF6, 0x3B82F6, 0x14B8A6, 0xEC4899, 0xF59E0B, 0x6366F1].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xF8F7FF, 0x6D28D9, 0x8B5CF6, 0x3B82F6, 0xEC4899]
            )
        case .sakura:
            // Delicate petal-blush canvas + cherry-rose root + spring pastel-vivid branches
            MapPalette(
                canvas: Color(hex: 0xFFF7F9), dotGrid: Color(hex: 0xF3DADF),
                rootFill: Color(hex: 0xDB2777), rootText: .white,
                text: Color(hex: 0x39212C), secondaryText: Color(hex: 0x8A6475),
                topicFillOpacity: 0.13, boxFill: .white,
                branches: [0xEC4899, 0x60A5FA, 0x34D399, 0xF59E0B, 0xA78BFA, 0x2DD4BF].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xFFF7F9, 0xDB2777, 0xEC4899, 0x60A5FA, 0x34D399]
            )
        case .amber:
            // Warm editorial paper + amber-sienna root + reading-room tones
            MapPalette(
                canvas: Color(hex: 0xFBF7F0), dotGrid: Color(hex: 0xE8DEC9),
                rootFill: Color(hex: 0xB45309), rootText: .white,
                text: Color(hex: 0x362619), secondaryText: Color(hex: 0x806B58),
                topicFillOpacity: 0.14, boxFill: Color(hex: 0xFFFDF9),
                branches: [0xD97706, 0xC2410C, 0x4D7C0F, 0x2563EB, 0x0D9488, 0x9333EA].map { Color(hex: $0) },
                isDark: false,
                previewHexes: [0xFBF7F0, 0xB45309, 0xD97706, 0x4D7C0F, 0x2563EB]
            )
        case .ink:
            // Deep obsidian dark mode + vivid sapphire root + elevated charcoal boxes & luminous branches
            MapPalette(
                canvas: Color(hex: 0x13161B), dotGrid: Color(hex: 0x262C36),
                rootFill: Color(hex: 0x3B82F6), rootText: .white,
                text: Color(hex: 0xECEFF4), secondaryText: Color(hex: 0x94A3B8),
                topicFillOpacity: 0.20, boxFill: Color(hex: 0x1D222B),
                branches: [0x60A5FA, 0x34D399, 0xFBBF24, 0xF472B6, 0xA78BFA, 0x38BDF8].map { Color(hex: $0) },
                isDark: true,
                previewHexes: [0x13161B, 0x3B82F6, 0x60A5FA, 0x34D399, 0xFBBF24]
            )
        case .dusk:
            // Starry midnight-violet dark mode + glowing iris root + neon-pastel branches
            MapPalette(
                canvas: Color(hex: 0x171526), dotGrid: Color(hex: 0x2D2946),
                rootFill: Color(hex: 0x8B5CF6), rootText: .white,
                text: Color(hex: 0xEFEFF8), secondaryText: Color(hex: 0xA5A0C4),
                topicFillOpacity: 0.22, boxFill: Color(hex: 0x232038),
                branches: [0xA78BFA, 0xF472B6, 0x2DD4BF, 0xFBBF24, 0x60A5FA, 0x4ADE80].map { Color(hex: $0) },
                isDark: true,
                previewHexes: [0x171526, 0x8B5CF6, 0xA78BFA, 0xF472B6, 0x2DD4BF]
            )
        }
    }

    /// Non-template multi-colour swatch badge image for native `Picker` / `Menu` items.
    @MainActor
    var swatchImage: Image {
        if let cached = ThemeSwatchCache.images[self] { return cached }
        let hexes = palette.previewHexes
        #if os(macOS)
        let size = NSSize(width: 28, height: 14)
        let nsImage = NSImage(size: size, flipped: false) { rect in
            let bg = Self.nsColor(hexes[0])
            bg.setFill()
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

// MARK: - Genuine Apple `.inspector` Panel for Map Theme, Structure & Layout Options

/// Native SwiftUI Inspector panel (`Form` + segmented `Picker` + visual `ThemeSwatchCard` grid)
/// presented via `.inspector(isPresented:)` on macOS, iPadOS, and iPhone.
struct MapAppearanceInspector: View {
    @Environment(AppModel.self) private var app
    let store: DocumentStore

    private let themeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private var structureBinding: Binding<MapStructure> {
        Binding(
            get: { store.mapStructure },
            set: { newValue in
                store.setMapStructure(newValue)
                app.preferences.defaultMapStructure = newValue
            }
        )
    }

    private var edgeBinding: Binding<MapEdgeStyle> {
        Binding(
            get: { store.mapEdge },
            set: { newValue in
                store.setMapEdge(newValue)
                app.preferences.defaultMapEdge = newValue
            }
        )
    }

    private var uniformWidthBinding: Binding<Bool> {
        Binding(
            get: { store.mapUniformWidth },
            set: { store.setMapUniformWidth($0) }
        )
    }

    private var compactBinding: Binding<Bool> {
        Binding(
            get: { store.mapCompact },
            set: { store.setMapCompact($0) }
        )
    }

    var body: some View {
        Form {
            Section("配色与模板") {
                LazyVGrid(columns: themeColumns, spacing: 10) {
                    ForEach(MapTheme.allCases, id: \.self) { theme in
                        ThemeSwatchCard(
                            theme: theme,
                            isSelected: store.mapTheme == theme
                        ) {
                            store.setMapTheme(theme)
                            app.preferences.defaultMapTheme = theme
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("导图布局与连线") {
                Picker("导图结构", selection: structureBinding) {
                    ForEach(MapStructure.allCases, id: \.self) { s in
                        Label(s.title, systemImage: s.systemImage).tag(s)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("分支连线")
                        .font(.subheadline)
                    Picker("分支连线", selection: edgeBinding) {
                        ForEach(MapEdgeStyle.allCases, id: \.self) { e in
                            Text(e.shortTitle).tag(e)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(.vertical, 2)

                Toggle("统一同级主题长度", isOn: uniformWidthBinding)
                Toggle("紧凑导图布局", isOn: compactBinding)
            }

            Section("展开层级") {
                HStack(spacing: 6) {
                    ForEach(1...4, id: \.self) { level in
                        Button("\(level)层") {
                            store.expand(toLevel: level)
                        }
                        .controlSize(.small)
                        .nativeGlassButton()
                        .frame(maxWidth: .infinity)
                    }
                    Button("全展") {
                        store.setAllCollapsed(false)
                    }
                    .controlSize(.small)
                    .nativeGlassButton()
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("导图样式")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

typealias MapAppearancePopover = MapAppearanceInspector

/// Miniature visual preview of a `MapTheme`: shows actual canvas colour, root pill,
/// branch lines + template-accurate node blocks (thick underline, full candy capsule, or tinted card).
struct ThemeSwatchCard: View {
    let theme: MapTheme
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let p = theme.palette
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: theme.isCapsuleTemplate ? 8 : 4, style: .continuous)
                        .fill(p.rootFill)
                        .frame(width: 24, height: 15)

                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(0..<3, id: \.self) { idx in
                            let c = p.branchColor(idx)
                            HStack(spacing: 2) {
                                Capsule()
                                    .fill(c)
                                    .frame(width: 10, height: 2)
                                if theme.isUnderlineTemplate {
                                    VStack(spacing: 1) {
                                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                                            .fill(p.text.opacity(0.75))
                                            .frame(width: idx == 1 ? 26 : 20, height: 3.5)
                                        Capsule()
                                            .fill(c)
                                            .frame(width: idx == 1 ? 30 : 24, height: 2.5)
                                    }
                                } else if theme.isCapsuleTemplate {
                                    Capsule()
                                        .fill(c)
                                        .frame(width: idx == 1 ? 30 : 24, height: 7)
                                } else {
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .fill(c.opacity(p.topicFillOpacity + 0.14))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                .strokeBorder(c, lineWidth: 1)
                                        )
                                        .frame(width: idx == 1 ? 30 : 24, height: 6.5)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(p.canvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(p.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.75)
                )

                HStack(spacing: 4) {
                    Text(theme.title)
                        .font(.caption.weight(isSelected ? .bold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 2)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.09) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isSelected ? Color.primary : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }
}
