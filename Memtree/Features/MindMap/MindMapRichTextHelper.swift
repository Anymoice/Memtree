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
            if isItalic { font = font.italic() }
            part.font = font

            if let customHex = span.hexColor {
                part.foregroundColor = Color(hex: customHex)
            } else if span.wikiLinkTitle != nil {
                part.foregroundColor = isDark ? Color(hex: 0x818CF8) : Color(hex: 0x4F46E5)
                part.underlineStyle = .single
            } else if span.clozeOrdinal != nil {
                part.foregroundColor = isDark ? Color(hex: 0xFBBF24) : Color(hex: 0xB45309)
            } else {
                part.foregroundColor = baseColor
            }

            if span.isHighlight {
                if span.clozeOrdinal != nil {
                    part.backgroundColor = Color.orange.opacity(isDark ? 0.28 : 0.18)
                } else {
                    part.backgroundColor = Color(hex: 0xFACC15).opacity(isDark ? 0.34 : 0.44)
                }
            }
            if isUnderline { part.underlineStyle = .single }
            if isStrike { part.strikethroughStyle = .single }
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

// MARK: - Inline Partial Rich Text Strip (Shown Above Active Node Editor) (`v0.18.0`)

struct MindMapInlineRichFormatStrip: View {
    @Binding var draftText: String
    var selectionRange: NSRange?
    var onOpenWikiLinkPicker: () -> Void
    var onAppliedCloze: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            stripButton(title: "B", systemImage: nil, tint: .primary, bold: true, help: "局部加粗 (**文字**)") {
                let res = InlineRichText.applyStyle(.bold, to: draftText, utf16Range: selectionRange)
                draftText = res.newText
            }
            stripButton(title: "高亮", systemImage: "highlighter", tint: Color(hex: 0xD97706), help: "局部荧光高亮 (==文字==)") {
                let res = InlineRichText.applyStyle(.highlight, to: draftText, utf16Range: selectionRange)
                draftText = res.newText
            }
            stripButton(title: "标红", systemImage: "a.square.fill", tint: Color(hex: 0xE53935), help: "局部关键词标红") {
                let res = InlineRichText.applyStyle(.color(0xE53935), to: draftText, utf16Range: selectionRange)
                draftText = res.newText
            }
            stripButton(title: "挖空", systemImage: "rectangle.dashed", tint: Color(hex: 0xF59E0B), help: "选中词一键挖空并制卡") {
                let res = InlineRichText.applyStyle(.cloze, to: draftText, utf16Range: selectionRange)
                draftText = res.newText
                onAppliedCloze()
            }
            stripButton(title: "公式", systemImage: "function", tint: Color(hex: 0x0EA5E9), help: "包裹为行内 LaTeX 公式 ($公式$)") {
                let res = InlineRichText.applyStyle(.formula, to: draftText, utf16Range: selectionRange)
                draftText = res.newText
            }
            Divider().frame(height: 14)
            stripButton(title: "双链", systemImage: "link.badge.plus", tint: Color(hex: 0x4F46E5), help: "插入跨文档双向链接 ([[节点]])") {
                onOpenWikiLinkPicker()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    @ViewBuilder
    private func stripButton(
        title: String,
        systemImage: String?,
        tint: Color,
        bold: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: bold ? .heavy : .semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .contentShape(Capsule())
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
