import MindAnkiCore
import SwiftUI

/// Visual language: calm neutrals, one accent, semantic memory colours.
enum Theme {
    static let corner: CGFloat = 12
    static let cardCorner: CGFloat = 20
    static let clozeOrange = Color(red: 0.95, green: 0.55, blue: 0.10)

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

extension MasteryLevel {
    /// 灰=未制卡 · 蓝=新卡 · 橙=学习中/今日待复习 · 红=逾期/易忘 · 绿=已掌握
    var color: Color {
        switch self {
        case .noCards: .gray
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
        case .weak: "逾期/易忘"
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
        case .qaNote: "问答·备注"
        case .qaChildren: "问答·子节点"
        case .cloze: "挖空"
        }
    }
}

extension Rating {
    var title: String {
        switch self {
        case .again: "重来"
        case .hard: "困难"
        case .good: "良好"
        case .easy: "简单"
        }
    }

    var tint: Color {
        switch self {
        case .again: .red
        case .hard: .orange
        case .good: .green
        case .easy: .blue
        }
    }
}

/// Small capsule badge.
struct Pill: View {
    var text: String
    var systemImage: String?
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(tint)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

/// Due-count capsule for sidebars / lists.
struct CountBadge: View {
    var count: Int
    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.caption2.weight(.bold).monospacedDigit())
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .foregroundStyle(.white)
                .background(Color.accentColor, in: Capsule())
        }
    }
}

/// Renders cloze runs as styled SwiftUI text (for cards and mind-map labels).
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

/// Simple markdown-ish text: renders `**bold**`, `*italic*` via AttributedString(markdown:).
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
