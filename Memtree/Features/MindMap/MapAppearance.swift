import MindAnkiCore
import SwiftUI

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
        case .red: "红"
        case .orange: "橙"
        case .yellow: "黄"
        case .green: "绿"
        case .teal: "青"
        case .blue: "蓝"
        case .purple: "紫"
        case .gray: "灰"
        }
    }
}

extension NodeHeading {
    static func title(_ level: Int) -> String {
        switch level {
        case 1: "大标题"
        case 2: "中标题"
        case 3: "小标题"
        default: "正文"
        }
    }

    /// Extra point size added to the base font.
    static func sizeBoost(_ level: Int) -> CGFloat {
        switch level {
        case 1: 5
        case 2: 3
        case 3: 1.5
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
    var title: String {
        switch self {
        case .p1: "优先级 1"
        case .p2: "优先级 2"
        case .p3: "优先级 3"
        case .p4: "优先级 4"
        case .p5: "优先级 5"
        case .prog0: "未开始 0%"
        case .prog25: "进度 25%"
        case .prog50: "进度 50%"
        case .prog75: "进度 75%"
        case .prog100: "已完成 100%"
        case .star: "星标重点"
        case .fire: "高频热点"
        case .heart: "喜爱"
        case .idea: "灵感"
        case .question: "疑问"
        case .warning: "注意"
        case .flagRed: "红旗"
        case .flagBlue: "蓝旗"
        case .pin: "图钉"
        case .book: "阅读参考"
        }
    }

    var color: Color {
        switch self {
        case .p1: Color(hex: 0xE5484D)
        case .p2: Color(hex: 0xF0883E)
        case .p3: Color(hex: 0xE2B713)
        case .p4: Color(hex: 0x3B82F6)
        case .p5: Color(hex: 0x8A8F98)
        case .prog0: Color(hex: 0x8A8F98)
        case .prog25, .prog50, .prog75: Color(hex: 0x3B82F6)
        case .prog100: Color(hex: 0x3FA56B)
        case .star: Color(hex: 0xF5A623)
        case .fire: Color(hex: 0xF05D23)
        case .heart: Color(hex: 0xE5484D)
        case .idea: Color(hex: 0xE2B713)
        case .question: Color(hex: 0x8B5CF6)
        case .warning: Color(hex: 0xF0883E)
        case .flagRed: Color(hex: 0xE5484D)
        case .flagBlue: Color(hex: 0x3B82F6)
        case .pin: Color(hex: 0x1FA5A5)
        case .book: Color(hex: 0x3FA56B)
        }
    }

    var priorityNumber: Int? {
        switch self {
        case .p1: 1
        case .p2: 2
        case .p3: 3
        case .p4: 4
        case .p5: 5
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

    var systemImage: String {
        switch self {
        case .p1: "1.circle.fill"
        case .p2: "2.circle.fill"
        case .p3: "3.circle.fill"
        case .p4: "4.circle.fill"
        case .p5: "5.circle.fill"
        case .prog0: "circle"
        case .prog25: "chart.pie.fill"
        case .prog50: "circle.lefthalf.filled"
        case .prog75: "chart.pie.fill"
        case .prog100: "checkmark.circle.fill"
        case .star: "star.fill"
        case .fire: "flame.fill"
        case .heart: "heart.fill"
        case .idea: "lightbulb.fill"
        case .question: "questionmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .flagRed, .flagBlue: "flag.fill"
        case .pin: "pin.fill"
        case .book: "book.closed.fill"
        }
    }

    static let priorities: [NodeMarker] = [.p1, .p2, .p3, .p4, .p5]
    static let progresses: [NodeMarker] = [.prog0, .prog25, .prog50, .prog75, .prog100]
    static let symbols: [NodeMarker] = [.star, .fire, .heart, .idea, .question, .warning, .flagRed, .flagBlue, .pin, .book]
}

/// Crisp XMind-style vector badge rendered inside Mind Map nodes, Outliner rows, and Marker pickers.
struct NodeMarkerBadgeView: View {
    let marker: NodeMarker
    var size: CGFloat = 15

    var body: some View {
        if let p = marker.priorityNumber {
            Text("\(p)")
                .font(.system(size: size * 0.68, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(marker.color))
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

// MARK: - Theme palettes

/// Colours of one mind-map theme. Every top-level branch takes a colour from
/// `branches`; its descendants inherit it for lines and accents.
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

    func branchColor(_ index: Int?) -> Color {
        guard let index, !branches.isEmpty else { return secondaryText }
        return branches[index % branches.count]
    }
}

extension MapTheme {
    var title: String {
        switch self {
        case .mist: "晨雾"
        case .meadow: "青草"
        case .ink: "墨夜"
        case .amber: "琥珀"
        case .dusk: "暮紫"
        case .sakura: "樱粉"
        }
    }

    var palette: MapPalette {
        switch self {
        case .mist:
            MapPalette(
                canvas: Color(hex: 0xF5F7FA), dotGrid: Color(hex: 0xD9DEE5),
                rootFill: Color(hex: 0x2F4858), rootText: .white,
                text: Color(hex: 0x1F2933), secondaryText: Color(hex: 0x6B7785),
                topicFillOpacity: 0.14, boxFill: .white,
                branches: [0xE07A5F, 0x3D9970, 0x4A7BD0, 0xC8963E, 0x8E6CC9, 0x2A9D8F, 0xD1495B].map { Color(hex: $0) },
                isDark: false
            )
        case .meadow:
            MapPalette(
                canvas: Color(hex: 0xF3F8F1), dotGrid: Color(hex: 0xD3E2CF),
                rootFill: Color(hex: 0x386641), rootText: .white,
                text: Color(hex: 0x23301F), secondaryText: Color(hex: 0x5E6F59),
                topicFillOpacity: 0.16, boxFill: Color(hex: 0xFCFEFB),
                branches: [0x6A994E, 0xBC4749, 0xE09F3E, 0x3E7CB1, 0x7B9E89, 0xA07BC0].map { Color(hex: $0) },
                isDark: false
            )
        case .ink:
            MapPalette(
                canvas: Color(hex: 0x16191D), dotGrid: Color(hex: 0x2A2F36),
                rootFill: Color(hex: 0xE8E6E3), rootText: Color(hex: 0x16191D),
                text: Color(hex: 0xE6E8EB), secondaryText: Color(hex: 0x9AA3AE),
                topicFillOpacity: 0.22, boxFill: Color(hex: 0x22262C),
                branches: [0x7FB4FF, 0xF6C177, 0x9CCFD8, 0xEB6F92, 0xC4A7E7, 0xA3BE8C].map { Color(hex: $0) },
                isDark: true
            )
        case .amber:
            MapPalette(
                canvas: Color(hex: 0xFBF6EE), dotGrid: Color(hex: 0xEADFCC),
                rootFill: Color(hex: 0x9C4A1A), rootText: .white,
                text: Color(hex: 0x3B2A1E), secondaryText: Color(hex: 0x86705C),
                topicFillOpacity: 0.15, boxFill: Color(hex: 0xFFFDF8),
                branches: [0xD9822B, 0xB5523B, 0x8C6D31, 0x4F7CAC, 0x6B8F47, 0xA05C8B].map { Color(hex: $0) },
                isDark: false
            )
        case .dusk:
            MapPalette(
                canvas: Color(hex: 0x1E1B2E), dotGrid: Color(hex: 0x312C47),
                rootFill: Color(hex: 0xF4A261), rootText: Color(hex: 0x1E1B2E),
                text: Color(hex: 0xECE9F5), secondaryText: Color(hex: 0xA59FBF),
                topicFillOpacity: 0.24, boxFill: Color(hex: 0x29253D),
                branches: [0xF4A261, 0xE76F51, 0x2A9D8F, 0x8AB17D, 0xB392F0, 0x64B5F6].map { Color(hex: $0) },
                isDark: true
            )
        case .sakura:
            MapPalette(
                canvas: Color(hex: 0xFFF7F8), dotGrid: Color(hex: 0xF4DCE1),
                rootFill: Color(hex: 0xC44569), rootText: .white,
                text: Color(hex: 0x3A2430), secondaryText: Color(hex: 0x8F6B7A),
                topicFillOpacity: 0.15, boxFill: .white,
                branches: [0xE77F9C, 0x6C9BD2, 0x6FB08A, 0xE9A23B, 0xA68BD1, 0x5FB3B3].map { Color(hex: $0) },
                isDark: false
            )
        }
    }
}
