import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Apple Human Interface Guidelines & iOS Liquid Glass design tokens.
enum Theme {
    static let corner: CGFloat = 14
    static let cardCorner: CGFloat = 20
    static let clozeOrange = Color.orange

    static var windowBackground: Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }

    static var groupedBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemGroupedBackground)
        #endif
    }

    static var cardBackground: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }
}

/// iOS Liquid Glass / macOS vibrancy floating capsule surface:
/// refractive `.ultraThinMaterial`, directional specular rim highlight, and soft depth shadow.
struct LiquidGlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let topRim = colorScheme == .dark ? Color.white.opacity(0.28) : Color.white.opacity(0.72)
        let bottomRim = colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.08)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.06 : 0.22),
                                Color.white.opacity(0.01),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [topRim, bottomRim],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 16, y: 6)
    }
}

extension View {
    func appleGlassBar(cornerRadius: CGFloat = 24) -> some View {
        modifier(LiquidGlassModifier(cornerRadius: cornerRadius))
    }
}

extension MasteryLevel {
    var color: Color {
        switch self {
        case .noCards: .secondary
        case .fresh: .blue
        case .learning: .orange
        case .weak: .red
        case .mastered: .green
        }
    }

    var label: String {
        switch self {
        case .noCards: "未制卡"
        case .fresh: "新卡"
        case .learning: "学习中"
        case .weak: "需巩固"
        case .mastered: "已掌握"
        }
    }
}

extension CardState {
    var label: String {
        switch self {
        case .new: "新卡"
        case .learning: "学习中"
        case .review: "复习"
        case .relearning: "重学"
        }
    }
}

extension CardType {
    var label: String {
        switch self {
        case .qaNote: "问答卡"
        case .qaChildren: "分支卡"
        case .cloze: "挖空"
        }
    }
}

extension CardGrade {
    var title: String {
        switch self {
        case .hard: "困难"
        case .normal: "一般"
        case .easy: "简单"
        }
    }

    var systemImage: String {
        switch self {
        case .hard: "tortoise"
        case .normal: "checkmark.circle"
        case .easy: "hare"
        }
    }

    var tint: Color {
        switch self {
        case .hard: .red
        case .normal: .blue
        case .easy: .green
        }
    }
}

extension CardFlag {
    var color: Color {
        switch self {
        case .none: .secondary
        case .red: Color(red: 0.92, green: 0.26, blue: 0.24)
        case .orange: Color(red: 0.96, green: 0.54, blue: 0.14)
        case .green: Color(red: 0.20, green: 0.74, blue: 0.36)
        case .blue: Color(red: 0.18, green: 0.52, blue: 0.96)
        case .pink: Color(red: 0.93, green: 0.33, blue: 0.62)
        case .teal: Color(red: 0.14, green: 0.70, blue: 0.74)
        case .purple: Color(red: 0.58, green: 0.36, blue: 0.92)
        }
    }

    private var rgbComponents: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .none: (0.55, 0.55, 0.58)
        case .red: (0.92, 0.26, 0.24)
        case .orange: (0.96, 0.54, 0.14)
        case .green: (0.20, 0.74, 0.36)
        case .blue: (0.18, 0.52, 0.96)
        case .pink: (0.93, 0.33, 0.62)
        case .teal: (0.14, 0.70, 0.74)
        case .purple: (0.58, 0.36, 0.92)
        }
    }

    /// Non-template (`alwaysOriginal`) coloured flag swatch image so native UIMenu / NSMenu
    /// renders each flag in its distinct vivid colour instead of monochrome template tint.
    @MainActor
    var swatchImage: Image {
        if let cached = FlagSwatchCache.images[self] { return cached }
        let (r, g, b) = rgbComponents
        #if os(macOS)
        let size = NSSize(width: 14, height: 14)
        let nsImage = NSImage(size: size, flipped: false) { rect in
            NSColor(srgbRed: r, green: g, blue: b, alpha: 1).setFill()
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            circle.fill()
            return true
        }
        nsImage.isTemplate = false
        let img = Image(nsImage: nsImage)
        #else
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14))
        let uiImage = renderer.image { ctx in
            UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 12, height: 12))
        }.withRenderingMode(.alwaysOriginal)
        let img = Image(uiImage: uiImage)
        #endif
        FlagSwatchCache.images[self] = img
        return img
    }

    var colorName: String {
        switch self {
        case .none: "无"
        case .red: "红色"
        case .orange: "橙色"
        case .green: "绿色"
        case .blue: "蓝色"
        case .pink: "粉色"
        case .teal: "青色"
        case .purple: "紫色"
        }
    }

    var defaultName: String {
        switch self {
        case .none: "无旗标"
        case .red: "重点"
        case .orange: "易错"
        case .green: "理解"
        case .blue: "概念"
        case .pink: "例题"
        case .teal: "拓展"
        case .purple: "待查"
        }
    }
}

@MainActor
private enum FlagSwatchCache {
    static var images: [CardFlag: Image] = [:]
}

extension Rating {
    var title: String {
        switch self {
        case .again: "重来"
        case .hard: "困难"
        case .good: "一般"
        case .easy: "简单"
        }
    }

    var tint: Color {
        switch self {
        case .again: .red
        case .hard: .orange
        case .good: .blue
        case .easy: .green
        }
    }
}

/// Small native capsule badge.
struct Pill: View {
    var text: String
    var systemImage: String?
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .foregroundStyle(tint)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

/// Due-count capsule for lists.
struct CountBadge: View {
    var count: Int
    var tint: Color = .accentColor
    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .foregroundStyle(.white)
                .background(tint, in: Capsule())
        }
    }
}

/// Distinct note callout box used in Cards browser and Review sessions to
/// visually separate supplementary notes from primary node body text.
struct NoteCalloutBox: View {
    var note: String
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.orange.opacity(0.75))
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 3) {
                if !compact {
                    Label("备注", systemImage: "note.text")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                RichLine(text: note, font: compact ? .caption : .callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 2 : nil)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.vertical, compact ? 5 : 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: compact ? 8 : 11, style: .continuous))
    }
}

/// Renders cloze runs as styled SwiftUI text.
struct ClozeText: View {
    var source: String
    var activeIndex: Int
    var side: ClozeRenderer.Side
    var font: Font = .title3

    var body: some View {
        ClozeRenderer.runs(for: source, activeIndex: activeIndex, side: side)
            .reduce(Text("")) { partial, run in
                switch run.style {
                case .plain:
                    return partial + Text(run.text)
                case .blank:
                    return partial + Text(run.text).foregroundColor(Theme.clozeOrange).bold()
                case .revealed:
                    return partial + Text(run.text).foregroundColor(Theme.clozeOrange).bold().underline(color: Theme.clozeOrange.opacity(0.6))
                }
            }
            .font(font)
    }
}

/// Simple inline Markdown text (`**bold**`, `*italic*`).
struct RichLine: View {
    var text: String
    var font: Font = .body

    var body: some View {
        Text(Self.attributed(text)).font(font)
    }

    static func attributed(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
