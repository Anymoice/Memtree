import MindAnkiCore
import SwiftUI

/// Apple Human Interface Guidelines design tokens and shared UI components.
enum Theme {
    static let corner: CGFloat = 12
    static let cardCorner: CGFloat = 18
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

    static var tertiaryGroupedBackground: Color {
        #if os(macOS)
        Color(nsColor: .underPageBackgroundColor)
        #else
        Color(uiColor: .tertiarySystemGroupedBackground)
        #endif
    }
}

/// Apple Freeform / Maps style floating glass container.
struct GlassBarModifier: ViewModifier {
    var cornerRadius: CGFloat = 22

    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

extension View {
    func appleGlassBar(cornerRadius: CGFloat = 22) -> some View {
        modifier(GlassBarModifier(cornerRadius: cornerRadius))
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
        case .red: .red
        case .orange: .orange
        case .green: .green
        case .blue: .blue
        case .pink: .pink
        case .teal: .teal
        case .purple: .purple
        }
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
        .background(tint.opacity(0.12), in: Capsule())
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
