import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Apple Human Interface Guidelines & iOS 27 Monochrome Liquid Glass design tokens.
enum Theme {
    static let corner: CGFloat = 16
    static let cardCorner: CGFloat = 22
    static let clozeOrange = Color.orange
    static let defaultFolderBlue = Color(red: 0.20, green: 0.58, blue: 0.98)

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

    /// Monochrome functional button ink (`#111113` in Light mode, `#F5F5F7` in Dark mode).
    static func monoInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.96, green: 0.96, blue: 0.97)
            : Color(red: 0.07, green: 0.07, blue: 0.08)
    }

    /// High-contrast foreground over `monoInk`.
    static func monoOnInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.07, green: 0.07, blue: 0.08)
            : .white
    }

    /// Monochrome toggle track tint matching reference iOS 27 Settings (`#141416` light / `#545458` dark so white knob stays crisp).
    static func monoToggleTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(white: 0.36)
            : Color(white: 0.08)
    }
}

/// High-contrast adaptive Liquid Glass floating surface for iOS & macOS:
/// - In Light mode (including over bright mind-map canvases): frosted optical glass with
///   both an inner specular white highlight and a crisp outer hairline border + dual-depth shadow,
///   preventing floating bars from ever blending into light backgrounds.
/// - In Dark mode: deep refractive dark glass with luminous specular rim lighting.
struct LiquidGlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    /// Optional explicit surface darkness override (e.g. when floating over a dark or light mind-map theme).
    var overDarkCanvas: Bool? = nil
    /// When `true`, uses higher translucency (`ultraThinMaterial`) for iOS 27 tab/navigation capsules
    /// so underlying content refracts softly through the glass.
    var opticalRefraction = false
    @Environment(\.colorScheme) private var systemScheme

    private var isDark: Bool {
        overDarkCanvas ?? (systemScheme == .dark)
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .environment(\.colorScheme, isDark ? .dark : .light)
            .background {
                ZStack {
                    if isDark {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.15, blue: 0.18, opacity: opticalRefraction ? 0.68 : 0.78),
                                    Color(red: 0.08, green: 0.09, blue: 0.11, opacity: opticalRefraction ? 0.76 : 0.85),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    } else if opticalRefraction {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.62),
                                    Color(red: 0.96, green: 0.96, blue: 0.98, opacity: 0.44),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    } else {
                        shape.fill(.regularMaterial)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.86),
                                    Color(red: 0.95, green: 0.96, blue: 0.98, opacity: 0.78),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                }
            }
            .overlay {
                // Inner specular highlight rim
                shape
                    .inset(by: 0.75)
                    .strokeBorder(
                        LinearGradient(
                            colors: isDark
                                ? [Color.white.opacity(0.32), Color.white.opacity(0.06)]
                                : [Color.white.opacity(0.96), Color.white.opacity(0.38)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.95
                    )
            }
            .overlay {
                // Crisp outer definition keyline
                shape.strokeBorder(
                    isDark ? Color.white.opacity(0.15) : Color.black.opacity(0.10),
                    lineWidth: 0.7
                )
            }
            .shadow(color: .black.opacity(isDark ? 0.40 : 0.10), radius: 16, y: 6)
            .shadow(color: .black.opacity(isDark ? 0.20 : 0.04), radius: 2.5, y: 1)
    }
}

extension View {
    func appleGlassBar(cornerRadius: CGFloat = 24, overDarkCanvas: Bool? = nil, opticalRefraction: Bool = false) -> some View {
        modifier(LiquidGlassModifier(cornerRadius: cornerRadius, overDarkCanvas: overDarkCanvas, opticalRefraction: opticalRefraction))
    }
}

// MARK: - Monochrome Functional Chrome Controls (iOS 27 Reference Style)

/// Primary monochrome CTA button (pure black pill in Light mode, pure white pill in Dark mode).
struct MonochromePrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    var cornerRadius: CGFloat = 15
    var verticalPadding: CGFloat = 12
    var horizontalPadding: CGFloat = 18
    var expandHorizontally = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.monoOnInk(colorScheme))
            .frame(maxWidth: expandHorizontally ? .infinity : nil)
            .padding(.vertical, verticalPadding)
            .padding(.horizontal, horizontalPadding)
            .background(
                Theme.monoInk(colorScheme).opacity(isEnabled ? (configuration.isPressed ? 0.80 : 1.0) : 0.25),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

/// Secondary monochrome capsule button (matches soft gray pill buttons with pure black/white label).
struct MonochromeCapsuleButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    var verticalPadding: CGFloat = 6
    var horizontalPadding: CGFloat = 13

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.primary.opacity(isEnabled ? 1.0 : 0.38))
            .padding(.vertical, verticalPadding)
            .padding(.horizontal, horizontalPadding)
            .background(
                Capsule()
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(configuration.isPressed ? 0.20 : 0.12)
                            : Color.black.opacity(configuration.isPressed ? 0.11 : 0.06)
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

/// Floating circular Liquid Glass button (`38×38`) for `<` back or single-action toolbar buttons,
/// with pure monochrome icon and SF Symbol bounce animation on tap.
struct GlassCircleButton: View {
    let systemImage: String
    var size: CGFloat = 38
    var overDarkCanvas: Bool? = nil
    let action: () -> Void

    @State private var tapBounce = 0

    var body: some View {
        Button {
            tapBounce += 1
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(Color.primary)
                .symbolEffect(.bounce, value: tapBounce)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .appleGlassBar(cornerRadius: size / 2, overDarkCanvas: overDarkCanvas, opticalRefraction: true)
    }
}

/// Floating Liquid Glass toolbar pill grouping 1–3 monochrome functional buttons (`[ +   ⋯ ]`),
/// matching the top-right native iOS 27 toolbar capsule.
struct GlassToolbarCapsule<Content: View>: View {
    var height: CGFloat = 36
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 4) {
            content
        }
        .foregroundStyle(Color.primary)
        .tint(.primary)
        .padding(.horizontal, 6)
        .frame(height: height)
        .appleGlassBar(cornerRadius: height / 2, opticalRefraction: true)
    }
}

/// Standard monochrome icon target inside `GlassToolbarCapsule`.
struct GlassToolbarIcon: View {
    let systemImage: String
    var weight: Font.Weight = .medium
    var size: CGFloat = 16.5

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(Color.primary)
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
    }
}

/// Native Apple iOS 27 capsule search bar (`🔍 搜索…`) with monochrome tint, instant clear button,
/// and smooth animated `"取消"` button when focused.
struct AppleCapsuleSearchBar: View {
    @Binding var text: String
    var prompt: String
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField(prompt, text: $text)
                    .font(.body)
                    .tint(.primary)
                    .focused($isFocused)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    #endif
                    .autocorrectionDisabled()

                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15.5))
                            .foregroundStyle(.secondary.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 40)
            .background(
                Capsule()
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.10)
                            : Color.black.opacity(0.055)
                    )
            )

            if isFocused || !text.isEmpty {
                Button("取消") {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        text = ""
                        isFocused = false
                    }
                }
                .font(.body)
                .foregroundStyle(.primary)
                .buttonStyle(.plain)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: isFocused)
        .animation(.easeOut(duration: 0.15), value: text.isEmpty)
    }
}

/// Monochrome outline row icon column used across the redesigned Settings page (`photo-1.png` style).
struct SettingsRowLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.primary)
                .frame(width: 24, alignment: .center)
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
        }
    }
}

extension Folder {
    var displayColor: Color {
        color?.color ?? Theme.defaultFolderBlue
    }
}

extension NodeColor {
    var rgbTuple: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .red: (0.90, 0.28, 0.30)
        case .orange: (0.94, 0.53, 0.24)
        case .yellow: (0.89, 0.72, 0.07)
        case .green: (0.25, 0.65, 0.42)
        case .teal: (0.12, 0.65, 0.65)
        case .blue: (0.23, 0.51, 0.96)
        case .purple: (0.55, 0.36, 0.96)
        case .gray: (0.54, 0.56, 0.60)
        }
    }

    /// Non-template (`alwaysOriginal`) swatch image so native UIMenu / NSMenu displays real folder & node colours.
    @MainActor
    var swatchImage: Image {
        if let cached = NodeColorSwatchCache.images[self] { return cached }
        let (r, g, b) = rgbTuple
        let img = ColorSwatchRenderer.circleImage(r: r, g: g, b: b)
        NodeColorSwatchCache.images[self] = img
        return img
    }

    @MainActor
    static var defaultFolderSwatchImage: Image {
        if let cached = NodeColorSwatchCache.defaultFolder { return cached }
        let img = ColorSwatchRenderer.circleImage(r: 0.20, g: 0.58, b: 0.98)
        NodeColorSwatchCache.defaultFolder = img
        return img
    }
}

@MainActor
private enum NodeColorSwatchCache {
    static var images: [NodeColor: Image] = [:]
    static var defaultFolder: Image?
}

@MainActor
enum ColorSwatchRenderer {
    static func circleImage(r: CGFloat, g: CGFloat, b: CGFloat) -> Image {
        #if os(macOS)
        let size = NSSize(width: 14, height: 14)
        let nsImage = NSImage(size: size, flipped: false) { rect in
            NSColor(srgbRed: r, green: g, blue: b, alpha: 1).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        nsImage.isTemplate = false
        return Image(nsImage: nsImage)
        #else
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14))
        let uiImage = renderer.image { ctx in
            UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 12, height: 12))
        }.withRenderingMode(.alwaysOriginal)
        return Image(uiImage: uiImage)
        #endif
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
        let img = ColorSwatchRenderer.circleImage(r: r, g: g, b: b)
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
