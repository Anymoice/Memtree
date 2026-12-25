import ImageIO
import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Native Apple Human Interface Guidelines & Liquid Glass design tokens.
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

    /// Monochrome functional ink (`#141416` in Light mode, `#F2F2F7` in Dark mode).
    static func monoInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.95, green: 0.95, blue: 0.97)
            : Color(red: 0.08, green: 0.08, blue: 0.09)
    }

    /// High-contrast foreground over `monoInk`.
    static func monoOnInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.08, green: 0.08, blue: 0.09)
            : .white
    }

    /// Monochrome toggle track tint (`#141416` light / `#58585E` dark so the native white/glass thumb stays crisp).
    static func monoToggleTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(white: 0.38)
            : Color(white: 0.08)
    }

    /// Prominent native button tint that guarantees white system button labels remain high-contrast in both Light & Dark modes.
    static func prominentButtonTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(white: 0.26)
            : Color(white: 0.08)
    }
}

// MARK: - Genuine Apple Liquid Glass Containers & Modifiers (with iOS 17 / macOS 14 Fallback)

/// Groups multiple Liquid Glass controls into Apple's genuine `GlassEffectContainer` on iOS 26+ / macOS 26+
/// so sibling glass controls share one optical sampling layer and morph seamlessly, falling back cleanly on older OSes.
struct NativeGlassContainer<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            if let spacing {
                GlassEffectContainer(spacing: spacing) {
                    content()
                }
            } else {
                GlassEffectContainer {
                    content()
                }
            }
        } else {
            content()
        }
    }
}

private struct NativeGlassSurfaceModifier<S: Shape>: ViewModifier {
    var shape: S
    var interactive: Bool
    var overDarkCanvas: Bool?
    @Environment(\.colorScheme) private var systemScheme

    private var effectiveScheme: ColorScheme {
        if let overDarkCanvas {
            return overDarkCanvas ? .dark : .light
        }
        return systemScheme
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            #if os(iOS)
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                .environment(\.colorScheme, effectiveScheme)
            #else
            content
                .glassEffect(.regular, in: shape)
                .environment(\.colorScheme, effectiveScheme)
            #endif
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay {
                    shape.stroke(
                        effectiveScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                        lineWidth: 0.7
                    )
                }
                .shadow(color: .black.opacity(effectiveScheme == .dark ? 0.35 : 0.10), radius: 14, y: 5)
                .environment(\.colorScheme, effectiveScheme)
        }
    }
}

extension Image {
    /// Harmonious custom Mind Map rounded-fork icon paired with `list.bullet`.
    static var mindMapModeIcon: Image {
        Image("MindMapSwitchIcon")
    }

    /// Native Apple Outline bullet list icon (`list.bullet`).
    static var outlineModeIcon: Image {
        Image(systemName: "list.bullet")
    }
}

private struct NativeGlassButtonModifier: ViewModifier {
    var prominent: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .tint(Theme.prominentButtonTint(colorScheme))
            } else {
                content
                    .buttonStyle(.glass)
            }
        } else {
            if prominent {
                content
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.prominentButtonTint(colorScheme))
            } else {
                content
                    .buttonStyle(.bordered)
            }
        }
    }
}

extension View {
    /// Applies Apple's genuine `.glassEffect` on iOS 26+ / macOS 26+, or native `.regularMaterial` on iOS 17–18 / macOS 14–15.
    func nativeGlassSurface<S: Shape>(
        in shape: S = Capsule(),
        interactive: Bool = false,
        overDarkCanvas: Bool? = nil
    ) -> some View {
        modifier(NativeGlassSurfaceModifier(shape: shape, interactive: interactive, overDarkCanvas: overDarkCanvas))
    }

    /// Convenience rounded-rectangle wrapper used for floating banners, zoom pills, and progress overlays.
    func appleGlassBar(cornerRadius: CGFloat = 24, overDarkCanvas: Bool? = nil, interactive: Bool = false) -> some View {
        nativeGlassSurface(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            interactive: interactive,
            overDarkCanvas: overDarkCanvas
        )
    }

    /// Applies Apple's genuine `.buttonStyle(.glass)` / `.buttonStyle(.glassProminent)` on iOS 26+ / macOS 26+,
    /// falling back to native `.bordered` / `.borderedProminent` on iOS 17–18 / macOS 14–15.
    func nativeGlassButton(prominent: Bool = false) -> some View {
        modifier(NativeGlassButtonModifier(prominent: prominent))
    }

    /// Extends scrollable/split content seamlessly behind floating Liquid Glass sidebars on iOS 26+ / macOS 26+.
    @ViewBuilder
    func nativeBackgroundExtension() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.backgroundExtensionEffect()
        } else {
            self
        }
    }
}

/// ChatGPT-inspired sleek Settings row label with uniform `22×22` monochrome icon box and crisp vertical alignment.
struct SettingsRowLabel: View {
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    var tint: Color = .primary

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 16.5, weight: .regular))
                .imageScale(.medium)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(tint)
                .frame(width: 22, height: 22, alignment: .center)

            if let subtitle, !subtitle.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(tint)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(title)
                    .font(.body)
                    .foregroundStyle(tint)
            }
        }
        .padding(.vertical, 1)
    }
}

// MARK: - Domain Colour & Swatch Extensions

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
    var tint: Color = .primary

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

/// Monochrome due-count capsule for lists (black pill with white digits in Light mode, white pill with black digits in Dark mode).
struct CountBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    var count: Int
    var tint: Color? = nil

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .foregroundStyle(tint == nil ? Theme.monoOnInk(colorScheme) : .white)
                .background(tint ?? Theme.monoInk(colorScheme), in: Capsule())
        }
    }
}

/// Shared cache & loader for local node media images stored in `AppPaths.mediaDirectory()`.
@MainActor
final class MediaImageCache {
    static let shared = MediaImageCache()
    private var cache: [String: PlatformImage] = [:]
    private var thumbnails: [String: PlatformImage] = [:]
    private var inflightThumbnails: Set<String> = []
    private var missingFilenames: Set<String> = []

    #if os(macOS)
    typealias PlatformImage = NSImage
    #else
    typealias PlatformImage = UIImage
    #endif

    /// O(1) memory-only lookup safe for 120Hz `Canvas` rendering without blocking main thread on disk I/O.
    func cachedThumbnail(named filename: String) -> PlatformImage? {
        thumbnails[filename] ?? cache[filename]
    }

    /// Asynchronously decodes a 480px downsampled thumbnail 100% off the main thread via ImageIO
    /// so opening large multi-image mind maps stays locked at 120Hz with minimal RAM.
    func warmThumbnailNearViewport(named filename: String, isInteracting: Bool = false, onDecoded: @escaping @MainActor () -> Void) {
        guard !isInteracting,
              !filename.isEmpty,
              !filename.contains("/"),
              !filename.contains(".."),
              thumbnails[filename] == nil,
              cache[filename] == nil,
              !missingFilenames.contains(filename),
              !inflightThumbnails.contains(filename) else {
            return
        }
        guard let dir = try? AppPaths.mediaDirectory() else { return }
        let url = dir.appendingPathComponent(filename)
        inflightThumbnails.insert(filename)

        Task { @MainActor [weak self] in
            let cgThumb: CGImage? = await Task.detached(priority: .utility) {
                Self.decodeDownsampledCGImage(at: url, maxPixelSize: 480)
            }.value
            guard let self else { return }
            self.inflightThumbnails.remove(filename)
            guard let cgThumb else {
                self.missingFilenames.insert(filename)
                return
            }
            #if os(macOS)
            let img = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
            #else
            let img = UIImage(cgImage: cgThumb)
            #endif
            if self.thumbnails.count > 240 {
                self.thumbnails.removeAll(keepingCapacity: true)
            }
            self.thumbnails[filename] = img
            onDecoded()
        }
    }

    nonisolated private static func decodeDownsampledCGImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    nonisolated private static func optimizeImportedImageData(_ data: Data, preferredExtension ext: String) -> (data: Data, ext: String) {
        // Keep animated GIFs and small WebP/SVG assets untouched.
        if ext == "gif" || ext == "svg" || data.count < 350_000 {
            return (data, ext)
        }
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return (data, ext)
        }
        let maxEdge = max(w, h)
        guard maxEdge > 2048 || data.count > 1_800_000 else {
            return (data, ext)
        }
        let targetEdge = min(maxEdge, 2048)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetEdge,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return (data, ext)
        }
        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, "public.jpeg" as CFString, 1, nil) else {
            return (data, ext)
        }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        guard CGImageDestinationFinalize(dest), outData.length > 0, outData.length < data.count else {
            return (data, ext)
        }
        return (outData as Data, "jpg")
    }

    func platformImage(named filename: String) -> PlatformImage? {
        guard !filename.isEmpty, !filename.contains("/"), !filename.contains("..") else { return nil }
        if let hit = cache[filename] { return hit }
        guard let dir = try? AppPaths.mediaDirectory() else { return nil }
        let url = dir.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        #if os(macOS)
        guard let img = NSImage(contentsOf: url) else { return nil }
        #else
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        #endif
        if cache.count > 160 { cache.removeAll(keepingCapacity: true) }
        cache[filename] = img
        return img
    }

    func image(named filename: String) -> Image? {
        guard let img = platformImage(named: filename) else { return nil }
        #if os(macOS)
        return Image(nsImage: img)
        #else
        return Image(uiImage: img)
        #endif
    }

    /// Saves imported image data into `AppPaths.mediaDirectory()`, automatically downscaling >2048px images
    /// to keep RAM usage and multi-device sync payloads lean while preserving Retina sharpness.
    func saveImportedImageData(_ data: Data, preferredExtension ext: String = "png") throws -> String {
        let cleanExt = ext.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let baseExt = cleanExt.isEmpty ? "png" : cleanExt
        let optimized = Self.optimizeImportedImageData(data, preferredExtension: baseExt)
        let shortID = UUID().uuidString.prefix(10).lowercased()
        let filename = "img-\(shortID).\(optimized.ext)"
        let dir = try AppPaths.mediaDirectory()
        let url = dir.appendingPathComponent(filename)
        try optimized.data.write(to: url, options: .atomic)
        cache.removeValue(forKey: filename)
        thumbnails.removeValue(forKey: filename)
        missingFilenames.remove(filename)
        return filename
    }

    /// Invalidates cached image/missing markers when a media file arrives via sync.
    func invalidate(filename: String) {
        cache.removeValue(forKey: filename)
        thumbnails.removeValue(forKey: filename)
        missingFilenames.remove(filename)
    }

    /// Releases decoded full-size and thumbnail image caches under memory pressure.
    func purgeMemoryCaches() {
        cache.removeAll(keepingCapacity: false)
        thumbnails.removeAll(keepingCapacity: false)
        missingFilenames.removeAll(keepingCapacity: false)
    }
}

/// Thumbnail gallery for `![](filename)` attachments on outline nodes & flashcards, with tap-to-zoom preview.
struct NodeMediaGalleryView: View {
    var filenames: [String]
    var maxHeight: CGFloat = 140
    @State private var previewFilename: String?

    var body: some View {
        let valid = filenames.filter { MediaImageCache.shared.image(named: $0) != nil }
        if !valid.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(valid, id: \.self) { name in
                        if let img = MediaImageCache.shared.image(named: name) {
                            Button {
                                previewFilename = name
                            } label: {
                                img
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: maxHeight)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { previewFilename != nil },
                set: { if !$0 { previewFilename = nil } }
            )) {
                if let name = previewFilename, let img = MediaImageCache.shared.image(named: name) {
                    NavigationStack {
                        ZStack {
                            Color.black.opacity(0.92).ignoresSafeArea()
                            img
                                .resizable()
                                .scaledToFit()
                                .padding()
                        }
                        .navigationTitle(name)
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("关闭") { previewFilename = nil }
                            }
                        }
                    }
                    #if os(macOS)
                    .frame(minWidth: 540, minHeight: 420)
                    #endif
                }
            }
        }
    }
}

/// Distinct note callout box used in Cards browser and Review sessions to
/// visually separate supplementary notes from primary node body text.
struct NoteCalloutBox: View {
    @Environment(\.colorScheme) private var colorScheme
    var note: String
    var compact = false
    var stripMnemonic = true

    var body: some View {
        let displayNote: String = stripMnemonic
            ? (MnemonicCodec.bodyWithoutMnemonic(from: note) ?? "")
            : note.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = MathAndMediaFormatter.extractImageFilenames(displayNote)
        if !displayNote.isEmpty || !images.isEmpty {
            let fill = colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
            let stroke = colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.11)
            let corner: CGFloat = compact ? 8 : 11

            VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                if !compact {
                    Label("备注", systemImage: "note.text")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if !displayNote.isEmpty {
                    RichLine(text: displayNote, font: compact ? .caption : .callout, showImages: false)
                        .foregroundStyle(compact ? Color.secondary : Color.primary.opacity(0.86))
                }
                if !images.isEmpty {
                    NodeMediaGalleryView(filenames: images, maxHeight: compact ? 64 : 130)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 6 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 0.85)
            )
        }
    }
}

/// Renders cloze runs as styled SwiftUI text, including inline LaTeX math and attached images.
struct ClozeText: View {
    var source: String
    var activeIndex: Int
    var side: ClozeRenderer.Side
    var font: Font = .title3

    var body: some View {
        let images = MathAndMediaFormatter.extractImageFilenames(source)
        let cleanSource = MathAndMediaFormatter.stripImageMarkdown(source)
        VStack(alignment: .leading, spacing: 10) {
            ClozeRenderer.runs(for: cleanSource, activeIndex: activeIndex, side: side)
                .reduce(Text("")) { partial, run in
                    let formatted = MathAndMediaFormatter.formatInlineMath(run.text)
                    switch run.style {
                    case .plain:
                        return partial + Text(formatted)
                    case .blank:
                        return partial + Text(formatted).foregroundColor(Theme.clozeOrange).bold()
                    case .revealed:
                        return partial + Text(formatted).foregroundColor(Theme.clozeOrange).bold().underline(color: Theme.clozeOrange.opacity(0.6))
                    }
                }
                .font(font)
            if !images.isEmpty {
                NodeMediaGalleryView(filenames: images, maxHeight: 160)
            }
        }
    }
}

/// Inline Markdown + `InlineRichText` + Unicode LaTeX math text (`**bold**`, `<i>italic</i>`, `<c:#HEX>`, `==highlight==`, `$E = mc^2$`, `![](image.png)`).
struct RichLine: View {
    @Environment(\.colorScheme) private var colorScheme
    var text: String
    var font: Font = .body
    var showImages: Bool = true

    var body: some View {
        let images = showImages ? MathAndMediaFormatter.extractImageFilenames(text) : []
        let formatted = MathAndMediaFormatter.formatInlineMath(MathAndMediaFormatter.stripImageMarkdown(text))
        if images.isEmpty {
            Text(Self.attributed(formatted, isDark: colorScheme == .dark)).font(font)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if !formatted.isEmpty {
                    Text(Self.attributed(formatted, isDark: colorScheme == .dark)).font(font)
                }
                NodeMediaGalleryView(filenames: images, maxHeight: 150)
            }
        }
    }

    static func attributed(_ s: String, isDark: Bool = false) -> AttributedString {
        if InlineRichText.containsInlineMarkup(s) {
            let spans = InlineRichText.parse(s)
            var result = AttributedString()
            for span in spans {
                var part = AttributedString(span.text)
                if span.isBold && span.isItalic {
                    part.inlinePresentationIntent = [.stronglyEmphasized, .emphasized]
                } else if span.isBold {
                    part.inlinePresentationIntent = .stronglyEmphasized
                } else if span.isItalic {
                    part.inlinePresentationIntent = .emphasized
                }
                if span.isUnderline { part.underlineStyle = .single }
                if span.isStrike { part.strikethroughStyle = .single }
                if let hex = span.hexColor {
                    part.foregroundColor = Color(hex: hex)
                } else if span.wikiLinkTitle != nil {
                    part.underlineStyle = .single
                } else if span.clozeOrdinal != nil {
                    part.foregroundColor = Theme.clozeOrange
                }
                if let bgHex = span.highlightHexColor {
                    part.backgroundColor = Color(hex: bgHex).opacity(isDark ? 0.36 : 0.32)
                } else if span.isHighlight {
                    part.backgroundColor = (span.clozeOrdinal != nil ? Color.orange : Color(hex: 0xFACC15))
                        .opacity(isDark ? 0.32 : 0.38)
                }
                result.append(part)
            }
            return result
        }
        return (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
