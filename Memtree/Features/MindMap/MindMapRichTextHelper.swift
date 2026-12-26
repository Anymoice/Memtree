import MindAnkiCore
import SwiftUI

// MARK: - Cached Inline Rich Text Renderer for Mind Map Canvas (`v0.18.0`)

@MainActor
final class MindMapAttributedTextCache {
    static let shared = MindMapAttributedTextCache()

    private struct CacheKey: Hashable {
        let raw: String
        let fontSize10: Int
        let weightTag: Int
        let isItalic: Bool
        let isUnderline: Bool
        let isStrike: Bool
        let colorKey: Int
        let isDark: Bool
    }

    private var store: [CacheKey: AttributedString] = [:]
    private let maxEntries = 1800

    private init() {}

    func attributedString(
        for raw: String,
        fontSize: CGFloat,
        isBold: Bool,
        isSemibold: Bool,
        isItalic: Bool,
        isUnderline: Bool,
        isStrike: Bool,
        baseColor: Color,
        colorHash: Int,
        isDark: Bool
    ) -> AttributedString {
        let key = CacheKey(
            raw: raw,
            fontSize10: Int((fontSize * 10).rounded()),
            weightTag: isBold ? 2 : (isSemibold ? 1 : 0),
            isItalic: isItalic,
            isUnderline: isUnderline,
            isStrike: isStrike,
            colorKey: colorHash,
            isDark: isDark
        )
        if let hit = store[key] {
            return hit
        }

        let spans = InlineRichText.parse(raw)
        var result = AttributedString()
        for span in spans {
            var part = AttributedString(span.text)
            let spanWeight: Font.Weight = (isBold || span.isBold) ? .bold : (isSemibold ? .semibold : .regular)
            var font = Font.system(size: fontSize, weight: spanWeight)
            if isItalic || span.isItalic { font = font.italic() }
            part.font = font

            if let customHex = span.hexColor {
                part.foregroundColor = Color(hex: customHex)
            } else if span.wikiLinkTitle != nil {
                part.foregroundColor = isDark ? Color.white.opacity(0.92) : Color.black.opacity(0.86)
                part.underlineStyle = .single
            } else if span.clozeOrdinal != nil {
                part.foregroundColor = isDark ? Color(hex: 0xFBBF24) : Color(hex: 0xB45309)
            } else {
                part.foregroundColor = baseColor
            }

            if let bgHex = span.highlightHexColor {
                part.backgroundColor = Color(hex: bgHex).opacity(isDark ? 0.36 : 0.34)
            } else if span.isHighlight {
                if span.clozeOrdinal != nil {
                    part.backgroundColor = Color.orange.opacity(isDark ? 0.28 : 0.18)
                } else {
                    part.backgroundColor = Color(hex: 0xFACC15).opacity(isDark ? 0.34 : 0.44)
                }
            }
            if isUnderline || span.isUnderline { part.underlineStyle = .single }
            if isStrike || span.isStrike { part.strikethroughStyle = .single }
            result.append(part)
        }

        if store.count >= maxEntries {
            store.removeAll(keepingCapacity: true)
        }
        store[key] = result
        return result
    }

    func clear() {
        store.removeAll(keepingCapacity: true)
    }
}

// MARK: - Unified Inline Rich Text Formatting Bar (Shared by MindMap Node, Note & Card Editor)

struct MindMapInlineRichFormatStrip: View {
    @Binding var draftText: String
    var selectionRange: NSRange?
    var embeddedInCallout: Bool = false
    var adaptiveLightDark: Bool = false
    /// Shows line numbering (`list.number`) & inline icon/sticker insert (`face.smiling`) — used for notes.
    var showNoteExtras: Bool = false
    var onOpenWikiLinkPicker: (() -> Void)? = nil
    var onAppliedCloze: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @State private var showColorPopover = false
    @State private var showIconPopover = false
    @State private var lastPickedTextHex: UInt32? = nil
    @State private var lastPickedBgHex: UInt32? = nil

    private var activeFormat: ActiveRichTextFormat {
        ActiveWYSIWYGEditorController.shared.activeFormat
    }

    private static let paletteSwatches: [(name: String, hex: UInt32)] = [
        ("红", 0xE5484D),
        ("橙", 0xF0883E),
        ("黄", 0xE2B713),
        ("绿", 0x3FA56B),
        ("青", 0x1FA5A5),
        ("蓝", 0x3B82F6),
        ("紫", 0x8B5CF6),
        ("灰", 0x8A8F98),
    ]

    private static let quickIcons: [(category: String, items: [String])] = [
        ("重点标记", ["⭐️", "❗️", "❓", "💡", "🔥", "📌", "✅", "❌"]),
        ("逻辑箭头", ["➡️", "⬅️", "⬆️", "⬇️", "🔄", "⚡️", "🎯", "🔑"]),
        ("学习符号", ["📖", "✏️", "🧠", "💎", "🏆", "⏰", "📊", "📝"]),
        ("序号徽章", ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧"]),
    ]

    private var iconTint: Color {
        if adaptiveLightDark {
            return colorScheme == .dark ? Color.white.opacity(0.92) : Color.black.opacity(0.86)
        }
        return Color.white
    }

    private var activeTint: Color {
        if adaptiveLightDark {
            return colorScheme == .dark ? Color(hex: 0x38BDF8) : Color.black
        }
        return Color(hex: 0x38BDF8)
    }

    private var subtleFill: Color {
        if adaptiveLightDark {
            return colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
        }
        return Color.white.opacity(0.16)
    }

    private var dividerTint: Color {
        if adaptiveLightDark {
            return colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
        }
        return Color.white.opacity(0.18)
    }

    var body: some View {
        let fmt = activeFormat
        let shownTextHex = fmt.textColorHex ?? lastPickedTextHex
        let shownBgHex = fmt.highlightColorHex ?? lastPickedBgHex
        let hasColorActive = fmt.textColorHex != nil || fmt.highlightColorHex != nil

        let content = HStack(spacing: 2) {
            typoButton("B", bold: true, active: fmt.isBold, help: "加粗 (⌘B)") {
                dispatch(.bold, fallback: .bold)
            }
            typoButton("I", italic: true, active: fmt.isItalic, help: "斜体 (⌘I)") {
                dispatch(.italic, fallback: .italic)
            }
            typoButton("U", underline: true, active: fmt.isUnderline, help: "下划线 (⌘U)") {
                dispatch(.underline, fallback: .underline)
            }
            typoButton("S", strike: true, active: fmt.isStrike, help: "删除线 (⇧⌘X)") {
                dispatch(.strikethrough, fallback: .strikethrough)
            }

            Button {
                showColorPopover.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(shownTextHex.map { Color(hex: $0) } ?? iconTint.opacity(0.88))
                        .frame(width: 11, height: 11)
                        .overlay(
                            Circle().strokeBorder(
                                shownBgHex.map { Color(hex: $0) } ?? iconTint.opacity(0.36),
                                lineWidth: shownBgHex == nil ? 0.9 : 2.1
                            )
                        )
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(iconTint.opacity(0.75))
                }
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill((showColorPopover || hasColorActive) ? subtleFill : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("文字颜色与荧光高亮")
            .popover(isPresented: $showColorPopover, arrowEdge: .bottom) {
                inlineColorPalettePopover
                    .presentationCompactAdaptation(.popover)
            }

            if showNoteExtras {
                Rectangle()
                    .fill(dividerTint)
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 3)

                Menu {
                    ForEach(InlineRichText.NoteListStyle.allCases, id: \.self) { listStyle in
                        Button {
                            if !ActiveWYSIWYGEditorController.shared.send(.applyNoteListStyle(listStyle)) {
                                draftText = InlineRichText.applyNoteListStyle(listStyle, to: draftText)
                            }
                        } label: {
                            Label(listStyle.title, systemImage: listStyle.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: "list.number")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(iconTint)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .help("备注排序与列表编号")

                Button {
                    showIconPopover.toggle()
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(showIconPopover ? activeTint : iconTint)
                        .frame(width: 26, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(showIconPopover ? subtleFill : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("插入图标与符号")
                .popover(isPresented: $showIconPopover, arrowEdge: .bottom) {
                    inlineIconPickerPopover
                        .presentationCompactAdaptation(.popover)
                }
            }

            Rectangle()
                .fill(dividerTint)
                .frame(width: 1, height: 14)
                .padding(.horizontal, 3)

            iconButton("rectangle.dashed", help: "选中词一键挖空") {
                dispatch(.cloze, fallback: .cloze)
                onAppliedCloze()
            }
            iconButton("function", help: "行内公式") {
                dispatch(.formula, fallback: .formula)
            }
            if let onOpenWikiLinkPicker {
                iconButton("link.badge.plus", help: "插入双向链接") {
                    onOpenWikiLinkPicker()
                }
            }
            iconButton("eraser", help: "清除选中格式 (⌘\\)") {
                lastPickedTextHex = nil
                lastPickedBgHex = nil
                dispatch(.clearFormatting, fallback: .clearFormatting)
            }
        }

        if embeddedInCallout {
            content
        } else {
            let bg: Color = adaptiveLightDark
                ? (colorScheme == .dark ? Color(hex: 0x22242A) : Color.white)
                : Color(hex: 0x1F2229)
            let border: Color = adaptiveLightDark
                ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                : Color.white.opacity(0.14)
            content
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(bg, in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).strokeBorder(border, lineWidth: 0.8))
                .shadow(color: .black.opacity(adaptiveLightDark ? 0.14 : 0.24), radius: 10, y: 4)
        }
    }

    private var inlineIconPickerPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.quickIcons, id: \.category) { group in
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.category)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(group.items, id: \.self) { symbol in
                            Button {
                                if !ActiveWYSIWYGEditorController.shared.send(.insertText(symbol)) {
                                    draftText += symbol
                                }
                                showIconPopover = false
                            } label: {
                                Text(symbol)
                                    .font(.system(size: 16))
                                    .frame(width: 28, height: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.primary.opacity(0.05))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.cardBackground)
    }

    private var inlineColorPalettePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("文字颜色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("默认") {
                        lastPickedTextHex = nil
                        if !ActiveWYSIWYGEditorController.shared.send(.color(nil)) {
                            applyFallback(.clearFormatting)
                        }
                        showColorPopover = false
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    ForEach(Self.paletteSwatches, id: \.hex) { item in
                        Button {
                            lastPickedTextHex = item.hex
                            dispatch(.color(item.hex), fallback: .color(item.hex))
                            showColorPopover = false
                        } label: {
                            Circle()
                                .fill(Color(hex: item.hex))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle().strokeBorder(
                                        (activeFormat.textColorHex ?? lastPickedTextHex) == item.hex ? Color.primary : Color.primary.opacity(0.14),
                                        lineWidth: (activeFormat.textColorHex ?? lastPickedTextHex) == item.hex ? 2 : 0.8
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .help("文字：\(item.name)")
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("荧光高亮")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("默认黄") {
                        lastPickedBgHex = WYSIWYGRichTextCodec.defaultHighlightHex
                        dispatch(.highlight(WYSIWYGRichTextCodec.defaultHighlightHex, isDefaultYellow: true), fallback: .highlight)
                        showColorPopover = false
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    Button("无") {
                        lastPickedBgHex = nil
                        _ = ActiveWYSIWYGEditorController.shared.send(.highlight(nil, isDefaultYellow: false))
                        showColorPopover = false
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    ForEach(Self.paletteSwatches, id: \.hex) { item in
                        Button {
                            lastPickedBgHex = item.hex
                            dispatch(.highlight(item.hex, isDefaultYellow: false), fallback: .highlightColor(item.hex))
                            showColorPopover = false
                        } label: {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(hex: item.hex).opacity(0.36))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(Color(hex: item.hex).opacity(0.85), lineWidth: 1.1)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("高亮：\(item.name)")
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.cardBackground)
    }

    private func dispatch(_ command: WYSIWYGFormatCommand, fallback: InlineRichStyleKind) {
        if !ActiveWYSIWYGEditorController.shared.send(command) {
            applyFallback(fallback)
        }
    }

    private func applyFallback(_ style: InlineRichStyleKind) {
        let res = InlineRichText.applyStyle(style, to: draftText, utf16Range: selectionRange)
        draftText = res.newText
    }

    private func typoButton(
        _ symbol: String,
        bold: Bool = false,
        italic: Bool = false,
        underline: Bool = false,
        strike: Bool = false,
        active: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(symbol)
                .font(.system(size: 12, weight: bold ? .heavy : .semibold, design: .serif))
                .italic(italic)
                .underline(underline)
                .strikethrough(strike)
                .foregroundStyle(active ? activeTint : iconTint)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(active ? subtleFill : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func iconButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconTint)
                .frame(width: 25, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Cross-Document Bidirectional Wiki-Link Picker (`v0.18.0`)

struct WikiLinkPickerSheet: View {
    let database: AppDatabase
    let excludeNodeID: RowID?
    let onSelect: (WikiLinkCandidate) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [WikiLinkCandidate] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索任意导图中的节点标题…", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(12)

                Divider()

                if results.isEmpty {
                    ContentUnavailableView(
                        "未找到可链接的节点",
                        systemImage: "link",
                        description: Text("尝试输入其他关键词，或先在其他导图中创建主题节点。")
                    )
                } else {
                    List(results) { item in
                        Button {
                            onSelect(item)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.nodeTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.text")
                                        .font(.caption2)
                                    Text(item.documentTitle)
                                        .font(.caption)
                                }
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("插入双向链接 [[…]]")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 380)
        #endif
        .onAppear { reload() }
        .onChange(of: query) { _, _ in reload() }
    }

    private func reload() {
        let repo = OutlineRepository(database)
        results = (try? repo.searchNodesForWikiLink(query: query, excludeNodeID: excludeNodeID, limit: 30)) ?? []
    }
}

// MARK: - Backlinks Popover (`v0.18.0`)

struct NodeBacklinksPopover: View {
    let backlinks: [BacklinkReference]
    let onJump: (BacklinkReference) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("反向链接（\(backlinks.count)）", systemImage: "arrow.uturn.left.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(hex: 0x4F46E5))
                Spacer()
            }
            Divider()
            if backlinks.isEmpty {
                Text("暂无其他节点引用此处")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(backlinks) { ref in
                            Button {
                                onJump(ref)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ref.snippet)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    Text(ref.sourceDocumentTitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(12)
        .frame(width: 280)
        .background(Theme.cardBackground)
    }
}

// MARK: - Node Image Preview, Resize & 1-Click Image Occlusion Sheet (`v0.18.0`)

struct NodeImageInspectorSheet: View {
    let nodeID: RowID
    let nodeTitle: String
    let imageFilename: String
    let initialNodeWidth: CGFloat
    let onApplyNodeWidth: (CGFloat) -> Void
    let onCreateOcclusionCard: (ImageOcclusionPayload) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var widthValue: CGFloat
    @State private var showOcclusionMode = false
    @State private var occlusionPayload: ImageOcclusionPayload
    @State private var zoomScale: CGFloat = 1.0
    @State private var savedBanner = false

    init(
        nodeID: RowID,
        nodeTitle: String,
        imageFilename: String,
        initialNodeWidth: CGFloat,
        onApplyNodeWidth: @escaping (CGFloat) -> Void,
        onCreateOcclusionCard: @escaping (ImageOcclusionPayload) -> Void
    ) {
        self.nodeID = nodeID
        self.nodeTitle = nodeTitle
        self.imageFilename = imageFilename
        self.initialNodeWidth = initialNodeWidth
        self.onApplyNodeWidth = onApplyNodeWidth
        self.onCreateOcclusionCard = onCreateOcclusionCard
        _widthValue = State(initialValue: min(max(initialNodeWidth, 140), 420))
        _occlusionPayload = State(initialValue: ImageOcclusionPayload(imageFilename: imageFilename, masks: [], mode: .hideAllGuessOne))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if showOcclusionMode {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("在导图插图上直接框选需要记忆的区域，完成后将自动生成图片遮挡卡。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ImageOcclusionEditorView(payload: $occlusionPayload)
                        }
                        .padding(16)
                    }
                } else {
                    if let img = MediaImageCache.shared.image(named: imageFilename) {
                        ScrollView([.horizontal, .vertical]) {
                            img
                                .resizable()
                                .scaledToFit()
                                .scaleEffect(zoomScale)
                                .frame(maxWidth: 680, maxHeight: 420)
                                .padding(16)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 16)
                    } else {
                        ContentUnavailableView("无法加载图片", systemImage: "photo")
                    }

                    VStack(spacing: 10) {
                        HStack {
                            Label("节点图片宽度：\(Int(widthValue)) pt", systemImage: "arrow.left.and.right")
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Button("重置") {
                                widthValue = 220
                                onApplyNodeWidth(220)
                            }
                            .font(.caption)
                        }
                        Slider(value: $widthValue, in: 140...420, step: 10) { editing in
                            if !editing {
                                onApplyNodeWidth(widthValue)
                            }
                        }
                        HStack(spacing: 12) {
                            Button {
                                zoomScale = zoomScale > 1.2 ? 1.0 : 1.75
                            } label: {
                                Label(zoomScale > 1.2 ? "还原缩放" : "放大预览", systemImage: zoomScale > 1.2 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                showOcclusionMode = true
                            } label: {
                                Label("制作图片遮挡卡", systemImage: "rectangle.dashed.badge.record")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }
            .navigationTitle(showOcclusionMode ? "制作图片遮挡卡" : (nodeTitle.isEmpty ? "节点插图预览" : nodeTitle))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if showOcclusionMode {
                        Button("返回预览") { showOcclusionMode = false }
                    } else {
                        Button("关闭") { dismiss() }
                    }
                }
                if showOcclusionMode {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("生成遮挡卡") {
                            onCreateOcclusionCard(occlusionPayload)
                            savedBanner = true
                            dismiss()
                        }
                        .disabled(!occlusionPayload.isValid)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 580, minHeight: 500)
        #endif
    }
}
