import CoreGraphics
import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Node Typography & Cached Measurement

/// Typography / padding of one mind-map node, derived from its depth, the
/// map structure, theme template, rainbow colour mode, custom width, markers/numbering, and inline note.
struct MapNodeStyle: Hashable {
    var depth: Int
    var theme: MapTheme = .mistSlate
    var nodeShape: MapNodeShape = .roundedRect
    var rainbowScheme: MapRainbowScheme = .none
    var branchColorMode: MapBranchColorMode = .tinted
    var compact: Bool = false
    var heading: Int = 0
    var textStyle: NodeTextStyle = []
    var underlineTopic = false
    /// Primary topic (`depth == 1`) in underline-accent themes: unboxed bold text over a thick colored bar.
    var thickPrimaryUnderline = false
    /// Boxed node using stadium pill silhouette (`nodeShape == .capsule`).
    var fullCapsule = false
    var isDone = false
    var isTodo = false
    var markerCount: Int = 0
    var numberPrefix: String?
    /// True whenever the node has a non-empty note (renders the note badge next to the title even when `showNotes == false`).
    var hasNoteBadge = false
    /// Populated only when `showNotes == true` so toggling off note display collapses inline note boxes while keeping `hasNoteBadge`.
    var noteText: String?
    var imageFilenames: [String] = []
    var linkURL: String?
    var linkDisplayText: String?
    var nodeTable: MindMapNodeTable?
    var isEditingNote = false
    var customWidth: CGFloat?

    static let imageThumbnailHeight: CGFloat = 86
    static let linkPillHeight: CGFloat = 20
    static let tableRowHeight: CGFloat = 22

    init(
        depth: Int,
        node: OutlineNode?,
        structure: MapStructure,
        theme: MapTheme = .mistSlate,
        nodeShape: MapNodeShape = .roundedRect,
        rainbowScheme: MapRainbowScheme = .none,
        branchColorMode: MapBranchColorMode = .tinted,
        showNotes: Bool = true,
        compact: Bool = false,
        numberPrefix: String? = nil,
        overrideWidth: CGFloat? = nil,
        isEditingNote: Bool = false
    ) {
        self.depth = depth
        self.theme = theme
        self.nodeShape = nodeShape
        self.rainbowScheme = rainbowScheme
        self.branchColorMode = branchColorMode
        self.compact = compact
        heading = node?.heading ?? 0
        textStyle = node?.textStyle ?? []
        isDone = node?.isDone ?? false
        isTodo = node?.isTodo ?? false
        markerCount = node?.markerList.count ?? 0
        self.numberPrefix = numberPrefix
        self.isEditingNote = isEditingNote
        imageFilenames = node.map { MathAndMediaFormatter.extractImageFilenames($0.content) } ?? []
        if let rawURL = node?.linkURL?.trimmingCharacters(in: .whitespacesAndNewlines), !rawURL.isEmpty {
            linkURL = rawURL
            if let customTitle = node?.linkTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !customTitle.isEmpty {
                linkDisplayText = customTitle
            } else if let host = URL(string: rawURL)?.host, !host.isEmpty {
                linkDisplayText = host
            } else {
                linkDisplayText = rawURL
            }
        } else {
            linkURL = nil
            linkDisplayText = nil
        }
        nodeTable = node?.nodeTable
        if let rawNote = node?.note?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNote.isEmpty {
            hasNoteBadge = true
            if showNotes {
                let formattedNote = MathAndMediaFormatter.formatInlineMath(MathAndMediaFormatter.stripImageMarkdown(rawNote))
                noteText = formattedNote.isEmpty ? rawNote : formattedNote
            } else {
                noteText = nil
            }
        } else {
            hasNoteBadge = false
            noteText = nil
        }
        if let overrideWidth {
            customWidth = overrideWidth
        } else if let w = node?.customWidth {
            customWidth = CGFloat(NodeWidth.clamp(w))
        } else {
            customWidth = nil
        }
        let plainSingleBlock = noteText == nil && imageFilenames.isEmpty && !isEditingNote && linkURL == nil && nodeTable == nil
        let rainbowForcesTintedBoxes = (rainbowScheme != .none && branchColorMode == .tinted)
        let rainbowForcesLineSubtopics = (rainbowScheme != .none && branchColorMode == .line)
        thickPrimaryUnderline = !rainbowForcesTintedBoxes
            && (theme.isUnderlineTemplate || rainbowForcesLineSubtopics)
            && depth == 1
            && structure.usesUnderlineTopics
            && plainSingleBlock
            && nodeShape != .capsule
        let subtopicAllowsUnderline = !rainbowForcesTintedBoxes
            && (rainbowForcesLineSubtopics || theme.palette.subtopicCardFill == nil)
        underlineTopic = (depth >= 2 && structure.usesUnderlineTopics && plainSingleBlock && nodeShape != .capsule && subtopicAllowsUnderline)
            || thickPrimaryUnderline
        fullCapsule = (nodeShape == .capsule) && !underlineTopic && !(depth == 0 && theme.palette.rootIsUnderline && !rainbowForcesTintedBoxes)
    }

    var fontSize: CGFloat {
        let base: CGFloat = switch depth {
        case 0: 18
        case 1: 15
        default: 13.5
        }
        return base + NodeHeading.sizeBoost(heading)
    }

    static let noteFontSize: CGFloat = 10.5

    var isBold: Bool { depth == 0 || thickPrimaryUnderline || (fullCapsule && depth == 1) || textStyle.contains(.bold) }
    var isSemibold: Bool { depth == 1 || heading > 0 }

    var font: Font {
        var f = Font.system(size: fontSize, weight: isBold ? .bold : isSemibold ? .semibold : .regular, design: .rounded)
        if textStyle.contains(.italic) { f = f.italic() }
        return f
    }

    var platformFont: PlatformFont {
        let weight: PlatformFont.Weight = isBold ? .bold : isSemibold ? .semibold : .regular
        return PlatformFont.systemFont(ofSize: fontSize, weight: weight)
    }

    static var notePlatformFont: PlatformFont {
        PlatformFont.systemFont(ofSize: noteFontSize, weight: .light)
    }

    var padding: CGSize {
        let vTrim: CGFloat = compact ? 2 : 0
        if depth == 0 {
            return CGSize(width: fullCapsule ? 24 : 20, height: max(8, 12 - vTrim))
        }
        if thickPrimaryUnderline {
            return CGSize(width: 8, height: max(5, 7 - vTrim))
        }
        if depth == 1 {
            return CGSize(width: fullCapsule ? 18 : 14, height: max(6, 8 - vTrim))
        }
        if underlineTopic {
            return CGSize(width: 7, height: max(3.5, 5 - vTrim * 0.7))
        }
        return CGSize(width: fullCapsule ? 14 : 11, height: max(5, 7 - vTrim))
    }

    var cornerRadius: CGFloat {
        if fullCapsule { return 999 }
        return switch depth {
        case 0: 12
        case 1: 10
        default: 8
        }
    }

    /// Leading width occupied by todo/completion checkbox + markers + sequence number prefix.
    var leadingAccessoryWidth: CGFloat {
        var w: CGFloat = 0
        if isTodo || isDone { w += 19 }
        if markerCount > 0 { w += CGFloat(markerCount) * 18 + 2 }
        if let prefix = numberPrefix, !prefix.isEmpty {
            w += CGFloat(prefix.count) * (fontSize * 0.58) + 8
        }
        return w
    }

    /// Trailing width reserved for the note indicator icon next to the title.
    var trailingAccessoryWidth: CGFloat {
        hasNoteBadge ? 20 : 0
    }
}

/// Fast cached node measurer supporting multi-thousand-node mind maps.
@MainActor
final class MindMapMeasurer {
    private struct NodeFastKey: Hashable {
        var nodeID: RowID
        var updatedAt: Double
        var depthBucket: Int
        var themeKind: Int
        var compact: Bool
        var underline: Bool
        var hasNoteBadge: Bool
        var showNoteBody: Bool
        var numberPrefix: String?
        var customWidth: Int
        var isEditingNote: Bool
    }

    static let shared = MindMapMeasurer()
    private var cache: [String: CGSize] = [:]
    private var fastNodeCache: [NodeFastKey: CGSize] = [:]
    let defaultMaxWidth: CGFloat = 260
    let maxNoteHeight: CGFloat = 72

    func sizeForNode(_ node: OutlineNode, plainLabel: String, style: MapNodeStyle, fastEstimate: Bool = false) -> CGSize {
        let themeKind = style.fullCapsule ? 2 : (style.thickPrimaryUnderline ? 1 : 0)
        if let id = node.id {
            let fKey = NodeFastKey(
                nodeID: id,
                updatedAt: node.updatedAt.timeIntervalSince1970,
                depthBucket: min(style.depth, 2),
                themeKind: themeKind,
                compact: style.compact,
                underline: style.underlineTopic,
                hasNoteBadge: style.hasNoteBadge,
                showNoteBody: style.noteText != nil,
                numberPrefix: style.numberPrefix,
                customWidth: style.customWidth.map { Int($0.rounded()) } ?? -1,
                isEditingNote: style.isEditingNote
            )
            if let hit = fastNodeCache[fKey] { return hit }
            let computed = (fastEstimate && !style.isEditingNote && style.noteText == nil && style.imageFilenames.isEmpty && style.linkURL == nil && style.nodeTable == nil)
                ? fastEstimatedSize(plainLabel, style: style)
                : size(plainLabel, style: style)
            if fastNodeCache.count > 16_000 { fastNodeCache.removeAll(keepingCapacity: true) }
            fastNodeCache[fKey] = computed
            return computed
        }
        return size(plainLabel, style: style)
    }

    /// Sub-millisecond O(L) glyph advance estimator used on initial open of 450+ node mind maps
    /// so 2,000–5,000 node maps lay out in < 15ms without thousands of CoreText allocations.
    private func fastEstimatedSize(_ text: String, style: MapNodeStyle) -> CGSize {
        let pad = style.padding
        let fixedOuterWidth = style.customWidth.map { min(max($0, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)) }
        let availableContentWidth = fixedOuterWidth.map { max(44, $0 - pad.width * 2 - 4) } ?? defaultMaxWidth
        let accessoryWidth = style.leadingAccessoryWidth + style.trailingAccessoryWidth
        let titleAvailWidth = max(36, availableContentWidth - accessoryWidth)

        let fs = style.fontSize * (style.isBold ? 1.04 : 1.0)
        let lineHeight = ceil(style.fontSize * 1.32)
        var maxLineWidth: CGFloat = 0
        var totalLines = 0

        let paragraphs = text.isEmpty ? [" "[...]] : text.split(separator: "\n", omittingEmptySubsequences: false)
        for para in paragraphs {
            var lineW: CGFloat = 0
            for scalar in para.unicodeScalars {
                let adv: CGFloat
                if scalar.value <= 0x007F {
                    adv = fs * 0.56
                } else if scalar.value >= 0x2E80 {
                    adv = fs * 1.03
                } else {
                    adv = fs * 0.72
                }
                lineW += adv
            }
            let wrapped = max(1, Int(ceil(max(lineW, 1) / titleAvailWidth)))
            totalLines += wrapped
            maxLineWidth = max(maxLineWidth, min(lineW, titleAvailWidth))
        }

        let contentWidth = ceil(max(maxLineWidth, fs)) + accessoryWidth
        let contentHeight = max(CGFloat(max(totalLines, 1)) * lineHeight, (style.markerCount > 0 || style.hasNoteBadge) ? 18 : 0)
        let finalWidth = fixedOuterWidth ?? (contentWidth + pad.width * 2 + 8)
        let finalHeight = contentHeight + pad.height * 2
        return CGSize(width: ceil(finalWidth), height: ceil(finalHeight))
    }

    func size(_ text: String, style: MapNodeStyle) -> CGSize {
        let widthTag = style.customWidth.map { "\(Int($0.rounded()))" } ?? "auto"
        let accessoryWidth = style.leadingAccessoryWidth + style.trailingAccessoryWidth
        let tableTag = style.nodeTable.map { "\($0.rows.count)x\($0.columnCount)" } ?? ""
        let key = "\(style.fontSize)|\(style.isBold)|\(style.isSemibold)|\(Int(accessoryWidth))|\(style.depth)|\(style.padding.width)x\(style.padding.height)|\(style.underlineTopic)|\(style.fullCapsule)|\(style.isEditingNote)|\(style.imageFilenames.count)|\(style.linkDisplayText ?? "")|\(tableTag)|\(widthTag)|\(text)|\(style.noteText ?? "")"
        if let cached = cache[key] { return cached }

        let pad = style.padding
        let fixedOuterWidth = style.customWidth.map { min(max($0, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)) }
        let availableContentWidth: CGFloat
        if let fixedOuterWidth {
            availableContentWidth = max(44, fixedOuterWidth - pad.width * 2 - 4)
        } else {
            availableContentWidth = defaultMaxWidth
        }

        let titleAvailWidth = max(36, availableContentWidth - accessoryWidth)
        let label = text.isEmpty ? " " : text
        let titleRect = NSAttributedString(string: label, attributes: [.font: style.platformFont])
            .boundingRect(
                with: CGSize(width: titleAvailWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )

        var contentWidth = ceil(min(titleRect.width, titleAvailWidth)) + accessoryWidth
        var contentHeight = max(ceil(titleRect.height), (style.markerCount > 0 || style.hasNoteBadge) ? 18 : 0)

        if !style.imageFilenames.isEmpty {
            contentWidth = max(contentWidth, min(availableContentWidth, 148))
            contentHeight += 6 + MapNodeStyle.imageThumbnailHeight
        }

        if let linkLabel = style.linkDisplayText, !linkLabel.isEmpty {
            let linkW = min(availableContentWidth, max(82, CGFloat(linkLabel.count) * 7.2 + 26))
            contentWidth = max(contentWidth, linkW)
            contentHeight += 5 + MapNodeStyle.linkPillHeight
        }

        if let table = style.nodeTable, !table.isEmpty {
            let tableW = min(availableContentWidth, max(148, CGFloat(table.columnCount) * 64))
            contentWidth = max(contentWidth, tableW)
            contentHeight += 6 + CGFloat(table.rows.count) * MapNodeStyle.tableRowHeight + 2
        }

        if style.isEditingNote {
            let editorNote = style.noteText ?? "输入备注…"
            let noteAvailWidth = max(176, availableContentWidth - 14)
            let noteRect = NSAttributedString(string: editorNote, attributes: [.font: MapNodeStyle.notePlatformFont])
                .boundingRect(
                    with: CGSize(width: noteAvailWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
            contentWidth = max(contentWidth, 210)
            contentHeight += 8 + max(68, min(ceil(noteRect.height) + 34, 168))
        } else if let note = style.noteText, !note.isEmpty {
            let noteAvailWidth = max(56, availableContentWidth - 14)
            let noteRect = NSAttributedString(string: note, attributes: [.font: MapNodeStyle.notePlatformFont])
                .boundingRect(
                    with: CGSize(width: noteAvailWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
            let noteBoxWidth = ceil(min(noteRect.width, noteAvailWidth)) + 16
            let noteBoxHeight = min(ceil(noteRect.height), maxNoteHeight) + 10
            contentWidth = max(contentWidth, noteBoxWidth)
            contentHeight += 6 + noteBoxHeight
        }

        let finalWidth = fixedOuterWidth ?? (contentWidth + pad.width * 2 + 6)
        let finalHeight = contentHeight + pad.height * 2

        let result = CGSize(width: ceil(finalWidth), height: ceil(finalHeight))
        if cache.count > 12_000 { cache.removeAll(keepingCapacity: true) }
        cache[key] = result
        return result
    }
}

// MARK: - Isolated Inline Title & Inline Note Editors (Zero-Lag, Bounded Height, Paste-Filtered)

private struct InlineNodeEditorView: View {
    let nodeID: RowID
    let initialText: String
    let initialSeed: String?
    let fontSize: CGFloat
    let isBold: Bool
    let isSemibold: Bool
    let isItalic: Bool
    let textColor: Color
    var database: AppDatabase? = nil
    let onCommit: (RowID, String, Int) -> Void
    let onCancel: () -> Void
    let onSwitchToNote: () -> Void
    var onDeleteAtStart: (() -> Void)? = nil

    @State private var draft: String
    @State private var typedCount = 0
    @State private var didFinish = false
    @State private var selectionRange: NSRange? = nil
    @State private var showWikiLinkPicker = false
    @State private var didAutoPromptWikiLink = false

    init(
        nodeID: RowID,
        initialText: String,
        initialSeed: String? = nil,
        fontSize: CGFloat,
        isBold: Bool,
        isSemibold: Bool,
        isItalic: Bool,
        textColor: Color,
        database: AppDatabase? = nil,
        onCommit: @escaping (RowID, String, Int) -> Void,
        onCancel: @escaping () -> Void,
        onSwitchToNote: @escaping () -> Void,
        onDeleteAtStart: (() -> Void)? = nil
    ) {
        self.nodeID = nodeID
        self.initialText = initialText
        self.initialSeed = initialSeed
        self.fontSize = fontSize
        self.isBold = isBold
        self.isSemibold = isSemibold
        self.isItalic = isItalic
        self.textColor = textColor
        self.database = database
        self.onCommit = onCommit
        self.onCancel = onCancel
        self.onSwitchToNote = onSwitchToNote
        self.onDeleteAtStart = onDeleteAtStart
        _draft = State(initialValue: initialText)
    }

    var body: some View {
        MindMapNativeTextEditor(
            text: $draft,
            placeholder: "输入主题…",
            fontSize: fontSize,
            isBold: isBold,
            isSemibold: isSemibold,
            isItalic: isItalic,
            textColor: textColor,
            commitsOnReturn: true,
            initialSeed: initialSeed,
            maxHeight: 112,
            onTypedDelta: { typedCount += $0 },
            onCommit: { finishCommit() },
            onCancel: {
                didFinish = true
                onCancel()
            },
            onSwitchToNote: {
                finishCommit()
                onSwitchToNote()
            },
            onDeleteAtStart: onDeleteAtStart,
            onSelectionChange: { range in
                selectionRange = range
            }
        )
        .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .topLeading) {
            if database != nil {
                MindMapInlineRichFormatStrip(
                    draftText: $draft,
                    selectionRange: selectionRange,
                    onOpenWikiLinkPicker: { showWikiLinkPicker = true },
                    onAppliedCloze: {}
                )
                .fixedSize()
                .offset(y: -38)
            }
        }
        .onChange(of: draft) { oldValue, newValue in
            if database != nil,
               !didAutoPromptWikiLink,
               newValue.hasSuffix("[["),
               !oldValue.hasSuffix("[[") {
                didAutoPromptWikiLink = true
                showWikiLinkPicker = true
            } else if !newValue.hasSuffix("[[") {
                didAutoPromptWikiLink = false
            }
        }
        .sheet(isPresented: $showWikiLinkPicker) {
            if let database {
                WikiLinkPickerSheet(
                    database: database,
                    excludeNodeID: nodeID > 0 ? nodeID : nil
                ) { candidate in
                    let token = InlineRichText.makeWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                    if draft.hasSuffix("[[") {
                        draft = String(draft.dropLast(2)) + token
                    } else if let r = selectionRange,
                              r.location >= 0,
                              r.location + r.length <= (draft as NSString).length {
                        draft = (draft as NSString).replacingCharacters(in: r, with: token)
                    } else {
                        draft += (draft.isEmpty || draft.hasSuffix(" ") ? "" : " ") + token
                    }
                }
            }
        }
        .onDisappear {
            if !didFinish {
                didFinish = true
                onCommit(nodeID, draft, typedCount)
            }
        }
    }

    private func finishCommit() {
        guard !didFinish else { return }
        didFinish = true
        onCommit(nodeID, draft, typedCount)
    }
}

private struct InlineNoteEditorView: View {
    let nodeID: RowID
    @Binding var draft: String
    @Binding var selectionRange: NSRange?
    let fontSize: CGFloat
    let maxEditorHeight: CGFloat
    let isRoot: Bool
    let isDark: Bool
    let accentColor: Color
    let textColor: Color
    let onCommit: (RowID, String, Int) -> Void
    let onCancel: () -> Void
    let onSwitchToTitle: () -> Void

    @State private var typedCount = 0
    @State private var didFinish = false

    var body: some View {
        let effectiveAccent = isRoot ? Color.white : accentColor
        let cappedMaxH = max(44, min(maxEditorHeight, 138))
        HStack(alignment: .top, spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(effectiveAccent.opacity(isRoot ? 0.88 : (isDark ? 0.90 : 0.85)))
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("备注")
                        .font(.system(size: max(10, fontSize * 0.85), weight: .bold))
                        .foregroundStyle(effectiveAccent.opacity(isRoot ? 0.92 : 0.95))
                    Spacer(minLength: 4)
                    if !draft.isEmpty {
                        Button {
                            draft = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: max(11, fontSize * 0.95)))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("清空备注")
                    }
                    Button {
                        finishCommit()
                    } label: {
                        Text("完成")
                            .font(.system(size: max(10, fontSize * 0.85), weight: .bold))
                            .foregroundStyle(isRoot ? Color.black.opacity(0.85) : Color.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(effectiveAccent))
                    }
                    .buttonStyle(.plain)
                }

                MindMapNativeTextEditor(
                    text: $draft,
                    placeholder: "直接在此输入备注…",
                    fontSize: fontSize,
                    isBold: false,
                    isSemibold: false,
                    isItalic: false,
                    textColor: textColor,
                    commitsOnReturn: false,
                    initialSeed: nil,
                    maxHeight: cappedMaxH,
                    onTypedDelta: { typedCount += $0 },
                    onCommit: { finishCommit() },
                    onCancel: {
                        didFinish = true
                        onCancel()
                    },
                    onSwitchToNote: {
                        finishCommit()
                        onSwitchToTitle()
                    },
                    onSelectionChange: { selectionRange = $0 }
                )
                .frame(minWidth: 140, maxWidth: .infinity, minHeight: max(30, min(cappedMaxH, fontSize * 2.2)), maxHeight: cappedMaxH, alignment: .topLeading)
                .clipped()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isRoot ? Color.white.opacity(0.20) : accentColor.opacity(isDark ? 0.24 : 0.145))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(effectiveAccent.opacity(isRoot ? 0.45 : 0.48), lineWidth: 1)
        )
        .clipped()
        .onDisappear {
            if !didFinish {
                didFinish = true
                onCommit(nodeID, draft, typedCount)
            }
        }
    }

    private func finishCommit() {
        guard !didFinish else { return }
        didFinish = true
        onCommit(nodeID, draft, typedCount)
    }
}

private struct InlineNodeTableEditorView: View {
    @Binding var rows: [[String]]
    @Binding var activeCell: (row: Int, col: Int)
    let fontSize: CGFloat
    let isDark: Bool
    let accentColor: Color
    let textColor: Color
    let onLiveChange: () -> Void

    private var colCount: Int {
        max(1, rows.map(\.count).max() ?? 2)
    }

    var body: some View {
        let gridStroke = isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.16)
        let headerBg = accentColor.opacity(isDark ? 0.24 : 0.14)
        VStack(spacing: 0) {
            ForEach(0..<rows.count, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { c in
                        let isSelectedCell = (activeCell.row == r && activeCell.col == c)
                        TextField(
                            r == 0 ? "列 \(c + 1)" : "内容",
                            text: cellBinding(row: r, col: c),
                            onEditingChanged: { editing in
                                if editing { activeCell = (r, c) }
                            }
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: max(10.5, fontSize), weight: r == 0 ? .semibold : .regular))
                        .foregroundStyle(textColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .frame(minWidth: 56, maxWidth: .infinity, alignment: .leading)
                        .background(
                            r == 0
                                ? headerBg
                                : (isSelectedCell ? accentColor.opacity(isDark ? 0.16 : 0.09) : Color.clear)
                        )
                        .overlay(
                            Rectangle()
                                .strokeBorder(
                                    isSelectedCell ? MindMapCanvas.selectionSkyBlue : gridStroke,
                                    lineWidth: isSelectedCell ? 1.5 : 0.6
                                )
                        )
                        .onTapGesture {
                            activeCell = (r, c)
                        }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(gridStroke, lineWidth: 0.9)
        )
    }

    private func cellBinding(row: Int, col: Int) -> Binding<String> {
        Binding(
            get: {
                guard rows.indices.contains(row), rows[row].indices.contains(col) else { return "" }
                return rows[row][col]
            },
            set: { newVal in
                guard rows.indices.contains(row) else { return }
                while rows[row].count <= col { rows[row].append("") }
                rows[row][col] = newVal
                activeCell = (row, col)
                onLiveChange()
            }
        )
    }
}

// MARK: - Connectors & Trunk Stem Geometry

enum MindMapEdges {
    static let trunkStemLength: CGFloat = 14

    static func anchors(
        parent a: CGRect,
        parentDepth: Int = 1,
        parentUnderline: Bool,
        parentHasStem: Bool,
        child b: CGRect,
        childUnderline: Bool,
        direction: MindMapLayout.Direction,
        style: MapEdgeStyle = .elbow
    ) -> (border: CGPoint, fork: CGPoint, target: CGPoint) {
        if style == .flower && parentDepth == 0 {
            let center = CGPoint(x: a.midX, y: a.midY)
            let by = childUnderline ? b.maxY : b.midY
            switch direction {
            case .right, .indent:
                return (center, center, CGPoint(x: b.minX, y: by))
            case .left, .indentLeft:
                return (center, center, CGPoint(x: b.maxX, y: by))
            case .down:
                return (center, center, CGPoint(x: b.midX, y: b.minY))
            case .up:
                return (center, center, CGPoint(x: b.midX, y: b.maxY))
            }
        }

        let ay = parentUnderline ? a.maxY : a.midY
        let by = childUnderline ? b.maxY : b.midY
        let stem: CGFloat = (parentHasStem && style != .flower) ? trunkStemLength : 0
        switch direction {
        case .right:
            let border = CGPoint(x: a.maxX, y: ay)
            let fork = CGPoint(x: min(a.maxX + stem, b.minX - 6), y: ay)
            return (border, fork, CGPoint(x: b.minX, y: by))
        case .left:
            let border = CGPoint(x: a.minX, y: ay)
            let fork = CGPoint(x: max(a.minX - stem, b.maxX + 6), y: ay)
            return (border, fork, CGPoint(x: b.maxX, y: by))
        case .down:
            let border = CGPoint(x: a.midX, y: a.maxY)
            let fork = CGPoint(x: a.midX, y: min(a.maxY + stem, b.minY - 6))
            return (border, fork, CGPoint(x: b.midX, y: b.minY))
        case .up:
            let border = CGPoint(x: a.midX, y: a.minY)
            let fork = CGPoint(x: a.midX, y: max(a.minY - stem, b.maxY + 6))
            return (border, fork, CGPoint(x: b.midX, y: b.maxY))
        case .indent:
            let border = CGPoint(x: a.minX + 14, y: a.maxY)
            return (border, border, CGPoint(x: b.minX, y: b.midY))
        case .indentLeft:
            let border = CGPoint(x: a.maxX - 14, y: a.maxY)
            return (border, border, CGPoint(x: b.maxX, y: b.midY))
        }
    }

    static func path(border: CGPoint, fork s: CGPoint, target e: CGPoint, direction: MindMapLayout.Direction, style: MapEdgeStyle) -> Path {
        ConnectorPathCache.buildPath(border: border, fork: s, target: e, direction: direction, style: style)
    }

    static func lineWidth(childDepth: Int) -> CGFloat {
        switch childDepth {
        case 1: 2.4
        case 2: 1.85
        default: 1.45
        }
    }
}

// MARK: - High-Performance GPU Stage Renderer (Shared by Live Zero-Redraw Snapshot & PNG/PDF/Review)

struct MindMapCanvas: View {
    let tree: OutlineTree
    let root: RowID?
    let rootTitle: String
    var structure: MapStructure = .right
    var theme: MapTheme = .mistSlate
    var nodeShape: MapNodeShape = .roundedRect
    var edgeStyle: MapEdgeStyle = .elbow
    var lineFinish: MapLineFinishStyle = .none
    var rainbowScheme: MapRainbowScheme = .none
    var branchColorMode: MapBranchColorMode = .tinted
    var layoutMode: MapLayoutMode = .tidy
    var customBackgroundHex: String? = nil
    var showNotes: Bool = true
    var uniformWidth = false
    var compact = false
    var relations: [MindMapRelation] = []
    var groups: [MindMapGroup] = []
    var liveWidths: [RowID: CGFloat] = [:]
    var mastery: [RowID: MasteryLevel] = [:]
    var heatmap = false
    var showGrid = false
    var selected: RowID?
    var isRootSelected = false
    var highlight: Set<RowID> = []
    var isSearchActive = false
    var searchMatches: Set<RowID> = []
    var activeSearchMatch: RowID? = nil
    var isRecallMode = false
    var recallWeakOnly = false
    var revealedRecallNodes: Set<RowID> = []
    var editing: RowID?
    var isEditingRootTitle = false
    var noteEditing: RowID?
    var initialEditSeed: String? = nil
    var selectedRelationID: String? = nil
    var editingRelationLabelID: String? = nil
    var arrowSourceID: RowID? = nil
    var arrowHoverPoint: CGPoint? = nil
    var hoveredArrowTargetID: RowID? = nil
    var dropTargetNodeID: RowID? = nil
    var isInteractingWithCamera = false
    var precomputedLayout: MindMapLayout.Result? = nil
    /// Unscaled visible canvas rect for viewport culling (`nil` = draw everything, e.g. PNG/PDF export).
    var visibleCanvasRect: CGRect? = nil
    var drawsBackground = true
    var zoomScale: CGFloat = 1
    var canvasMargin: CGPoint = compactMargin
    var showQuickAddButtons = false
    var onSpatialTap: ((CGPoint) -> Void)? = nil
    var onSelectNode: (RowID?) -> Void = { _ in }
    var onToggleCollapse: (RowID) -> Void = { _ in }
    var onImageDecoded: (@MainActor () -> Void)? = nil

    /// Compact margin used for PNG/PDF exports and the review context drawer.
    static let compactMargin = CGPoint(x: 64, y: 64)
    /// Spacious infinite-feeling workspace margin constant preserved for layout/tests compatibility.
    static let workspaceMargin = CGPoint(x: 960, y: 720)
    static let margin: CGFloat = 64
    static let selectionSkyBlue = Color(hex: 0x2AA8F2)
    static let quickPlusBlue = Color(hex: 0x389BFF)
    private static let tilePixelSpan: CGFloat = 2048

    private struct CanvasTileSpec: Hashable, Identifiable {
        var col: Int
        var row: Int
        var rect: CGRect
        var id: String { "\(col)_\(row)" }
    }

    var palette: MapPalette {
        theme.palette.resolved(
            customBackgroundHex: customBackgroundHex,
            rainbowScheme: rainbowScheme,
            branchColorMode: branchColorMode
        )
    }

    static func nodeLabel(_ id: RowID, in tree: OutlineTree) -> String {
        guard let n = tree[id] else { return "" }
        let stripped = MathAndMediaFormatter.stripImageMarkdown(InlineRichText.plainDisplayText(ClozeRenderer.plainText(n.content)))
        let formatted = MathAndMediaFormatter.formatInlineMath(stripped)
        if formatted.isEmpty {
            return MathAndMediaFormatter.extractImageFilenames(n.content).isEmpty ? " " : "📷 图片"
        }
        return formatted
    }

    @MainActor
    static func computeLayout(
        tree: OutlineTree,
        root: RowID?,
        rootTitle: String,
        structure: MapStructure,
        theme: MapTheme = .mistSlate,
        nodeShape: MapNodeShape = .roundedRect,
        rainbowScheme: MapRainbowScheme = .none,
        branchColorMode: MapBranchColorMode = .tinted,
        layoutMode: MapLayoutMode = .tidy,
        groups: [MindMapGroup] = [],
        showNotes: Bool = true,
        uniformWidth: Bool = false,
        compact: Bool = false,
        liveWidths: [RowID: CGFloat] = [:],
        noteEditing: RowID? = nil
    ) -> MindMapLayout.Result {
        let measurer = MindMapMeasurer.shared
        let useFastEstimate = tree.nodes.count > 420
        var depthByID: [RowID: Int] = [:]
        depthByID.reserveCapacity(min(tree.nodes.count, 8192))
        func recordDepths(parent: RowID?, depth: Int) {
            if let parent {
                depthByID[parent] = depth
                if depth > 0 && tree[parent]?.isCollapsed == true { return }
            }
            for kid in tree.children(of: parent) {
                recordDepths(parent: kid, depth: depth + 1)
            }
        }
        recordDepths(parent: root, depth: 0)

        var summaryAnchors = Set<RowID>()
        var boundaryAnchors = Set<RowID>()
        for g in groups {
            if g.kind == .summary {
                for nid in g.nodeIDs {
                    summaryAnchors.insert(nid)
                }
            } else if g.kind == .boundary {
                for nid in g.nodeIDs {
                    boundaryAnchors.insert(nid)
                }
            }
        }

        let rootNode = root.flatMap { tree[$0] }
        let rootStyle = MapNodeStyle(
            depth: 0,
            node: rootNode,
            structure: structure,
            theme: theme,
            nodeShape: nodeShape,
            rainbowScheme: rainbowScheme,
            branchColorMode: branchColorMode,
            showNotes: showNotes,
            compact: compact,
            numberPrefix: nil,
            overrideWidth: root.flatMap { liveWidths[$0] },
            isEditingNote: root != nil && root == noteEditing
        )
        let isTreeLayout = structure == .tree || structure == .treeLeft
        return MindMapLayout.layout(
            tree: tree,
            root: root,
            rootSize: measurer.size(rootTitle, style: rootStyle),
            config: MindMapLayout.Config(
                horizontalGap: isTreeLayout ? 44 : 62,
                verticalGap: structure.usesUnderlineTopics ? 15 : 18,
                structure: structure,
                treeIndent: 36,
                uniformSiblingWidth: uniformWidth,
                compact: compact,
                layoutMode: layoutMode,
                summaryAnchoredNodeIDs: summaryAnchors,
                boundaryAnchoredNodeIDs: boundaryAnchors
            )
        ) { id in
            let depth = depthByID[id] ?? 1
            let node = tree[id]
            let style = MapNodeStyle(
                depth: depth,
                node: node,
                structure: structure,
                theme: theme,
                nodeShape: nodeShape,
                rainbowScheme: rainbowScheme,
                branchColorMode: branchColorMode,
                showNotes: showNotes,
                compact: compact,
                numberPrefix: depth == 0 ? nil : tree.numberPrefix(for: id),
                overrideWidth: liveWidths[id],
                isEditingNote: id == noteEditing
            )
            let plain = nodeLabel(id, in: tree)
            if let node {
                return measurer.sizeForNode(node, plainLabel: plain, style: style, fastEstimate: useFastEstimate)
            }
            return measurer.size(plain, style: style)
        }
    }

    func style(for key: RowID?, depth: Int) -> MapNodeStyle {
        MapNodeStyle(
            depth: depth,
            node: key.flatMap { tree[$0] },
            structure: structure,
            theme: theme,
            nodeShape: nodeShape,
            rainbowScheme: rainbowScheme,
            branchColorMode: branchColorMode,
            showNotes: showNotes,
            compact: compact,
            numberPrefix: (depth == 0 || key == nil) ? nil : key.flatMap { tree.numberPrefix(for: $0) },
            overrideWidth: key.flatMap { liveWidths[$0] },
            isEditingNote: key != nil && key == noteEditing
        )
    }

    var layout: MindMapLayout.Result {
        if let precomputedLayout { return precomputedLayout }
        return Self.computeLayout(
            tree: tree,
            root: root,
            rootTitle: rootTitle,
            structure: structure,
            theme: theme,
            nodeShape: nodeShape,
            rainbowScheme: rainbowScheme,
            branchColorMode: branchColorMode,
            layoutMode: layoutMode,
            groups: groups,
            showNotes: showNotes,
            uniformWidth: uniformWidth,
            compact: compact,
            liveWidths: liveWidths,
            noteEditing: noteEditing
        )
    }

    func label(_ id: RowID) -> String {
        Self.nodeLabel(id, in: tree)
    }

    static func collapsePillCenter(for frame: MindMapLayout.Frame, isUnderline: Bool, margin m: CGPoint) -> CGPoint {
        let r = frame.rect.offsetBy(dx: m.x, dy: m.y)
        let anchorY = isUnderline ? r.maxY : r.midY
        switch frame.direction {
        case .right: return CGPoint(x: r.maxX + 11, y: anchorY)
        case .left: return CGPoint(x: r.minX - 11, y: anchorY)
        case .down: return CGPoint(x: r.midX, y: r.maxY + 11)
        case .up: return CGPoint(x: r.midX, y: r.minY - 11)
        case .indent: return CGPoint(x: r.minX - 12, y: r.midY)
        case .indentLeft: return CGPoint(x: r.maxX + 12, y: r.midY)
        }
    }

    static func rootQuickAddChildCenter(frame: MindMapLayout.Frame, structure: MapStructure, margin m: CGPoint) -> CGPoint {
        let r = frame.rect.offsetBy(dx: m.x, dy: m.y)
        switch structure {
        case .left, .treeLeft: return CGPoint(x: r.minX - 16, y: r.midY)
        case .down, .timelineVertical: return CGPoint(x: r.midX, y: r.maxY + 16)
        case .up: return CGPoint(x: r.midX, y: r.minY - 16)
        case .balanced, .right, .timelineHorizontal, .tree: return CGPoint(x: r.maxX + 16, y: r.midY)
        }
    }

    static func quickAddChildCenter(
        for id: RowID,
        frame: MindMapLayout.Frame,
        tree: OutlineTree,
        structure: MapStructure,
        isUnderline: Bool,
        margin m: CGPoint
    ) -> CGPoint {
        if frame.depth == 0 {
            return rootQuickAddChildCenter(frame: frame, structure: structure, margin: m)
        }
        let r = frame.rect.offsetBy(dx: m.x, dy: m.y)
        let hasCollapse = frame.depth > 0 && tree.hasChildren(id)
        let anchorY = isUnderline ? r.maxY : r.midY
        switch frame.direction {
        case .left, .indentLeft:
            return CGPoint(x: r.minX - (hasCollapse ? 52 : 28), y: anchorY)
        case .down:
            return CGPoint(x: r.midX, y: r.maxY + (hasCollapse ? 44 : 22))
        case .up:
            return CGPoint(x: r.midX, y: r.minY - (hasCollapse ? 44 : 22))
        case .right, .indent:
            return CGPoint(x: r.maxX + (hasCollapse ? 52 : 28), y: anchorY)
        }
    }

    static func quickAddSiblingCenter(
        frame: MindMapLayout.Frame,
        margin m: CGPoint
    ) -> CGPoint? {
        guard frame.depth > 0 else { return nil }
        let r = frame.rect.offsetBy(dx: m.x, dy: m.y)
        if frame.direction == .down || frame.direction == .up {
            return CGPoint(x: r.maxX + 16, y: r.midY)
        }
        return CGPoint(x: r.midX, y: r.maxY + 16)
    }

    static func groupIsLeftBranch(_ group: MindMapGroup, result: MindMapLayout.Result) -> Bool {
        let frames = group.nodeIDs.compactMap { result.frames[$0] }
        guard !frames.isEmpty else { return false }
        return frames.allSatisfy { $0.direction == .left || $0.direction == .indentLeft }
    }

    static func groupBoundingRect(_ group: MindMapGroup, tree: OutlineTree, result: MindMapLayout.Result, margin m: CGPoint) -> CGRect? {
        var ids = Set<RowID>()
        for nid in group.nodeIDs {
            if group.includeSubtrees {
                ids.formUnion(tree.subtree(of: nid))
            } else {
                ids.insert(nid)
            }
        }
        var unionRect: CGRect?
        for nid in ids {
            guard let frame = result.frames[nid] else { continue }
            let r = frame.rect.offsetBy(dx: m.x, dy: m.y)
            unionRect = unionRect.map { $0.union(r) } ?? r
        }
        guard var box = unionRect else { return nil }
        let topExtra: CGFloat = group.kind == .summary ? 10 : 38
        box = CGRect(
            x: box.minX - 14,
            y: box.minY - topExtra,
            width: box.width + 28,
            height: box.height + topExtra + 12
        )
        return box
    }

    static func groupBadgeCenter(_ group: MindMapGroup, box: CGRect, isLeft: Bool) -> CGPoint {
        let isSummary = group.kind == .summary
        let posX: CGFloat = isSummary ? (isLeft ? (box.minX - 66) : (box.maxX + 66)) : (box.minX + 52)
        let posY: CGFloat = isSummary ? box.midY : (box.minY + 14)
        return CGPoint(x: posX, y: posY)
    }

    private func computeVisibleTiles(scaledSize: CGSize, scale s: CGFloat, cullRect: CGRect?) -> [CanvasTileSpec] {
        let totalW = max(scaledSize.width, 1)
        let totalH = max(scaledSize.height, 1)
        let span = Self.tilePixelSpan
        let maxCol = max(0, Int(ceil(totalW / span)) - 1)
        let maxRow = max(0, Int(ceil(totalH / span)) - 1)

        let minCol: Int
        let endCol: Int
        let minRow: Int
        let endRow: Int

        if let cullRect {
            let scaledWindow = CGRect(
                x: cullRect.minX * s,
                y: cullRect.minY * s,
                width: cullRect.width * s,
                height: cullRect.height * s
            )
            minCol = min(maxCol, max(0, Int(floor(scaledWindow.minX / span))))
            endCol = min(maxCol, max(minCol, Int(floor(max(scaledWindow.minX, scaledWindow.maxX - 0.01) / span))))
            minRow = min(maxRow, max(0, Int(floor(scaledWindow.minY / span))))
            endRow = min(maxRow, max(minRow, Int(floor(max(scaledWindow.minY, scaledWindow.maxY - 0.01) / span))))
        } else {
            minCol = 0
            endCol = maxCol
            minRow = 0
            endRow = maxRow
        }

        var tiles: [CanvasTileSpec] = []
        tiles.reserveCapacity((endCol - minCol + 1) * (endRow - minRow + 1))
        for r in minRow...endRow {
            for c in minCol...endCol {
                let x = CGFloat(c) * span
                let y = CGFloat(r) * span
                let w = min(span, totalW - x)
                let h = min(span, totalH - y)
                if w > 0.5 && h > 0.5 {
                    tiles.append(CanvasTileSpec(col: c, row: r, rect: CGRect(x: x, y: y, width: w, height: h)))
                }
            }
        }
        return tiles
    }

    var body: some View {
        let result = layout
        let m = canvasMargin
        let s = max(zoomScale, 0.04)
        let naturalSize = CGSize(width: result.bounds.width + m.x * 2, height: result.bounds.height + m.y * 2)
        let scaledSize = CGSize(width: naturalSize.width * s, height: naturalSize.height * s)
        let tiles = computeVisibleTiles(scaledSize: scaledSize, scale: s, cullRect: visibleCanvasRect)

        ZStack(alignment: .topLeading) {
            ForEach(tiles) { tile in
                let tileUnscaled = CGRect(
                    x: tile.rect.minX / s,
                    y: tile.rect.minY / s,
                    width: tile.rect.width / s,
                    height: tile.rect.height / s
                )
                let tileCull = tileUnscaled.insetBy(dx: -200, dy: -200)
                Canvas { ctx, _ in
                    ctx.translateBy(x: -tile.rect.minX, y: -tile.rect.minY)
                    ctx.scaleBy(x: s, y: s)
                    drawFullStage(
                        in: ctx,
                        result: result,
                        margin: m,
                        cullRect: tileCull,
                        gridBounds: CGRect(origin: .zero, size: naturalSize),
                        drawsStaticBadgesForExport: true
                    )
                }
                .frame(width: tile.rect.width, height: tile.rect.height)
                .position(x: tile.rect.midX, y: tile.rect.midY)
                .allowsHitTesting(false)
            }

            if onSpatialTap != nil || visibleCanvasRect != nil {
                Color.clear
                    .frame(width: scaledSize.width, height: scaledSize.height)
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        SpatialTapGesture(count: 1, coordinateSpace: .local)
                            .onEnded { value in
                                let unscaled = CGPoint(x: value.location.x / s, y: value.location.y / s)
                                if let onSpatialTap {
                                    onSpatialTap(unscaled)
                                } else {
                                    handleFallbackTap(at: unscaled, result: result, margin: m)
                                }
                            }
                    )
            }

            Color.clear
                .frame(width: 1, height: 1)
                .position(
                    x: ((result.frames[root]?.rect.midX ?? result.bounds.width * 0.5) + m.x) * s,
                    y: ((result.frames[root]?.rect.midY ?? result.bounds.height * 0.5) + m.y) * s
                )
                .id("root")
                .allowsHitTesting(false)

            if let sel = selected, let selFrame = result.frames[sel] {
                Color.clear
                    .frame(width: 1, height: 1)
                    .position(x: (selFrame.rect.midX + m.x) * s, y: (selFrame.rect.midY + m.y) * s)
                    .id("n\(sel)")
                    .allowsHitTesting(false)
            }
        }
        .frame(width: scaledSize.width, height: scaledSize.height, alignment: .topLeading)
        .background { if drawsBackground { palette.canvas } }
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }

    private func handleFallbackTap(at pt: CGPoint, result: MindMapLayout.Result, margin m: CGPoint) {
        let localPt = CGPoint(x: pt.x - m.x, y: pt.y - m.y)
        for key in result.order {
            guard let id = key, let frame = result.frames[key], frame.depth > 0 else { continue }
            guard tree.hasChildren(id) && (frame.hasHiddenChildren || id == selected) else { continue }
            let center = Self.collapsePillCenter(for: frame, isUnderline: isUnderline(frame, key: id), margin: m)
            if hypot(pt.x - center.x, pt.y - center.y) <= 17 {
                onToggleCollapse(id)
                return
            }
        }
        if case .some(let hitKey) = result.hitTestKey(at: localPt, slop: 6) {
            onSelectNode(hitKey)
        } else {
            onSelectNode(nil)
        }
    }

    // MARK: Shared Hierarchical-Culled GPU Drawing Entry Point

    @MainActor
    func drawFullStage(
        in ctx: GraphicsContext,
        result: MindMapLayout.Result,
        margin m: CGPoint,
        cullRect: CGRect?,
        gridBounds: CGRect,
        drawsStaticBadgesForExport: Bool
    ) {
        if showGrid {
            drawDotGrid(ctx, bounds: gridBounds, cullRect: cullRect)
        }
        let localCull = cullRect?.offsetBy(dx: -m.x, dy: -m.y)
        let visibleKeys = result.collectVisibleKeys(intersecting: localCull, forceInclude: selected)
        let visibleSet = Set(visibleKeys)

        drawGroups(ctx, result: result, margin: m, cullRect: cullRect, drawBadges: drawsStaticBadgesForExport)
        drawEdges(ctx, result: result, visibleSet: visibleSet, margin: m, cullRect: cullRect)
        drawNodes(ctx, result: result, visibleKeys: visibleKeys, margin: m, cullRect: cullRect)
        drawCollapsePills(ctx, result: result, visibleKeys: visibleKeys, margin: m, cullRect: cullRect)
        drawRelations(ctx, result: result, margin: m, cullRect: cullRect, drawLabels: drawsStaticBadgesForExport)
    }

    private func drawDotGrid(_ ctx: GraphicsContext, bounds: CGRect, cullRect: CGRect?) {
        let area = cullRect ?? bounds
        let step: CGFloat = 24
        let startX = floor(area.minX / step) * step
        let endX = area.maxX
        let startY = floor(area.minY / step) * step
        let endY = area.maxY
        guard (endX - startX) < 18_000, (endY - startY) < 18_000 else { return }
        var dots = Path()
        var y = startY
        while y <= endY {
            var x = startX
            while x <= endX {
                dots.addRect(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                x += step
            }
            y += step
        }
        ctx.fill(dots, with: .color(palette.dotGrid.opacity(0.68)))
    }

    private func drawGroups(
        _ ctx: GraphicsContext,
        result: MindMapLayout.Result,
        margin m: CGPoint,
        cullRect: CGRect?,
        drawBadges: Bool
    ) {
        for group in groups {
            guard let box = Self.groupBoundingRect(group, tree: tree, result: result, margin: m) else { continue }
            if let cullRect, !box.insetBy(dx: -110, dy: -36).intersects(cullRect) { continue }
            let c = group.color.color
            let isLeft = Self.groupIsLeftBranch(group, result: result)

            if group.kind == .summary {
                let topY = box.minY + 2
                let bottomY = box.maxY - 2
                let midY = (topY + bottomY) * 0.5
                let span = max(bottomY - topY, 18)
                let r = min(11, span * 0.22)
                let x0: CGFloat = isLeft ? (box.minX + 2) : (box.maxX - 2)
                let x1: CGFloat = isLeft ? (box.minX - 7) : (box.maxX + 7)
                let x2: CGFloat = isLeft ? (box.minX - 15) : (box.maxX + 15)

                var brace = Path()
                brace.move(to: CGPoint(x: x0, y: topY))
                brace.addQuadCurve(to: CGPoint(x: x1, y: topY + r), control: CGPoint(x: x1, y: topY))
                brace.addLine(to: CGPoint(x: x1, y: midY - r))
                brace.addQuadCurve(to: CGPoint(x: x2, y: midY), control: CGPoint(x: x1, y: midY))
                brace.addQuadCurve(to: CGPoint(x: x1, y: midY + r), control: CGPoint(x: x1, y: midY))
                brace.addLine(to: CGPoint(x: x1, y: bottomY - r))
                brace.addQuadCurve(to: CGPoint(x: x0, y: bottomY), control: CGPoint(x: x1, y: bottomY))

                let firstBranchIdx = group.nodeIDs.first.flatMap { result.frames[$0]?.branchIndex }
                let themeAccent = palette.branchColor(firstBranchIdx)
                let braceColor = group.color == .gray ? themeAccent.opacity(0.85) : c.opacity(0.88)
                ctx.stroke(
                    brace,
                    with: .color(braceColor),
                    style: StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round)
                )

                if drawBadges {
                    let displayText = group.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let isPlaceholder = displayText.isEmpty
                    let resolved = ctx.resolve(
                        Text(isPlaceholder ? "概要" : displayText)
                            .font(.system(size: 12.5, weight: isPlaceholder ? .regular : .medium, design: .rounded))
                            .foregroundStyle(isPlaceholder ? palette.secondaryText.opacity(0.70) : palette.text)
                    )
                    let tSize = resolved.measure(in: CGSize(width: 168, height: 84))
                    let boxW = max(48, ceil(tSize.width) + 22)
                    let boxH = max(28, ceil(tSize.height) + 12)
                    let gapFromTip: CGFloat = 8
                    let boxX: CGFloat = isLeft ? (x2 - gapFromTip - boxW) : (x2 + gapFromTip)
                    let boxRect = CGRect(x: boxX, y: midY - boxH * 0.5, width: boxW, height: boxH)
                    let boxPath = Path(roundedRect: boxRect, cornerRadius: 9)
                    let fillCol = palette.isDark ? Color(hex: 0x262932) : Color.white
                    ctx.fill(boxPath, with: .color(fillCol))
                    ctx.stroke(boxPath, with: .color(braceColor.opacity(0.75)), lineWidth: 1.35)
                    ctx.draw(
                        resolved,
                        in: CGRect(x: boxRect.minX + 11, y: boxRect.minY + 6, width: boxRect.width - 22, height: boxRect.height - 12)
                    )
                }
            } else {
                let shape = Path(roundedRect: box, cornerRadius: 14)
                ctx.fill(shape, with: .color(c.opacity(palette.isDark ? 0.13 : 0.07)))
                ctx.stroke(
                    shape,
                    with: .color(c.opacity(0.75)),
                    style: StrokeStyle(lineWidth: 1.7, lineCap: .round, dash: [7, 5])
                )

                if drawBadges {
                    let title = group.title.isEmpty ? "外框分组" : group.title
                    let resolved = ctx.resolve(
                        Text(title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                    let tSize = resolved.measure(in: CGSize(width: 180, height: 22))
                    let pillW = ceil(tSize.width) + 18
                    let pillH: CGFloat = 20
                    let pillRect = CGRect(x: box.minX + 10, y: box.minY + 4, width: pillW, height: pillH)
                    ctx.fill(Path(roundedRect: pillRect, cornerRadius: 10), with: .color(c))
                    ctx.draw(resolved, at: CGPoint(x: pillRect.midX, y: pillRect.midY), anchor: .center)
                }
            }
        }
    }

    func isUnderline(_ frame: MindMapLayout.Frame, key: RowID?) -> Bool {
        guard nodeShape != .capsule else { return false }
        let rainbowTinted = (rainbowScheme != .none && branchColorMode == .tinted)
        let rainbowLine = (rainbowScheme != .none && branchColorMode == .line)
        guard !rainbowTinted else { return false }
        let eligibleDepth = (frame.depth >= 2 && structure.usesUnderlineTopics && (rainbowLine || palette.subtopicCardFill == nil))
            || ((theme.isUnderlineTemplate || rainbowLine) && frame.depth == 1 && structure.usesUnderlineTopics)
        guard eligibleDepth else { return false }
        if let key, key == noteEditing { return false }
        if let key, let n = tree[key] {
            if showNotes && n.hasNote { return false }
            if !MathAndMediaFormatter.extractImageFilenames(n.content).isEmpty { return false }
        }
        return true
    }

    private struct ParentDirectionKey: Hashable {
        var parent: MindMapLayout.Key
        var direction: MindMapLayout.Direction
    }

    @MainActor
    private func drawEdges(
        _ ctx: GraphicsContext,
        result: MindMapLayout.Result,
        visibleSet: Set<MindMapLayout.Key>,
        margin m: CGPoint,
        cullRect: CGRect?
    ) {
        var grouped: [ParentDirectionKey: [MindMapLayout.Edge]] = [:]
        var orderedKeys: [ParentDirectionKey] = []
        grouped.reserveCapacity(min(result.edges.count, 512))
        for edge in result.edges {
            if cullRect != nil && !visibleSet.contains(edge.from) && !visibleSet.contains(edge.to) {
                continue
            }
            guard let b = result.frames[edge.to] else { continue }
            let k = ParentDirectionKey(parent: edge.from, direction: b.direction)
            if grouped[k] == nil {
                orderedKeys.append(k)
                grouped[k] = [edge]
            } else {
                grouped[k]!.append(edge)
            }
        }

        let trunkInk = palette.rootBorder ?? (palette.rootIsUnderline ? palette.text : palette.rootFill)
        let isBlackTrunkTemplate = theme.isUnderlineTemplate && !(rainbowScheme != .none && branchColorMode == .tinted)

        if structure == .timelineHorizontal || structure == .timelineVertical,
           let rootFrame = result.frames[root] {
            let rootRect = rootFrame.rect.offsetBy(dx: m.x, dy: m.y)
            let primaryEdges = result.edges.filter { $0.from == root }
            if !primaryEdges.isEmpty {
                var prevRect = rootRect
                for edge in primaryEdges {
                    guard let b = result.frames[edge.to] else { continue }
                    let rb = b.rect.offsetBy(dx: m.x, dy: m.y)
                    let segBounds = prevRect.union(rb).insetBy(dx: -8, dy: -8)
                    if cullRect == nil || segBounds.intersects(cullRect!) {
                        var seg = Path()
                        if structure == .timelineHorizontal {
                            seg.move(to: CGPoint(x: prevRect.maxX, y: rootRect.midY))
                            seg.addLine(to: CGPoint(x: rb.minX, y: rb.midY))
                        } else {
                            seg.move(to: CGPoint(x: rootRect.midX, y: prevRect.maxY))
                            seg.addLine(to: CGPoint(x: rb.midX, y: rb.minY))
                        }
                        let branchTint = palette.branchColor(b.branchIndex)
                        let segColor = isBlackTrunkTemplate ? trunkInk : branchTint
                        ctx.stroke(
                            seg,
                            with: .color(segColor.opacity(0.90)),
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                        )
                    }
                    prevRect = rb
                }
            }
        }

        for groupKey in orderedKeys {
            guard let edges = grouped[groupKey],
                  let firstEdge = edges.first,
                  let a = result.frames[firstEdge.from] else { continue }

            if (structure == .timelineHorizontal || structure == .timelineVertical) && firstEdge.from == root {
                for edge in edges {
                    guard let b = result.frames[edge.to], isUnderline(b, key: edge.to) else { continue }
                    let rb = b.rect.offsetBy(dx: m.x, dy: m.y)
                    if let cullRect, !rb.intersects(cullRect) { continue }
                    let isThickPrimaryUnder = (theme.isUnderlineTemplate || branchColorMode == .line) && b.depth == 1
                    var bar = Path()
                    bar.move(to: CGPoint(x: rb.minX, y: rb.maxY))
                    bar.addLine(to: CGPoint(x: rb.maxX, y: rb.maxY))
                    ctx.stroke(
                        bar,
                        with: .color(palette.branchColor(b.branchIndex)),
                        style: StrokeStyle(lineWidth: isThickPrimaryUnder ? 4.2 : 2.2, lineCap: .round)
                    )
                }
                continue
            }

            let ra = a.rect.offsetBy(dx: m.x, dy: m.y)
            let parentUnder = isUnderline(a, key: firstEdge.from)
            let dir = groupKey.direction

            let isHorizontalFan = (dir == .right || dir == .left) && edgeStyle != .flower
            let useUnifiedBus = isHorizontalFan
                && (edgeStyle == .elbow || edgeStyle == .orthogonal)
                && edges.count >= 2
                && a.depth > 0
            var minTargetY = CGFloat.greatestFiniteMagnitude
            var maxTargetY = -CGFloat.greatestFiniteMagnitude
            var minChildNearX = CGFloat.greatestFiniteMagnitude
            var maxChildNearX = -CGFloat.greatestFiniteMagnitude
            if isHorizontalFan && (useUnifiedBus || edges.count >= 24) {
                for e in edges {
                    guard let bf = result.frames[e.to] else { continue }
                    let rb = bf.rect.offsetBy(dx: m.x, dy: m.y)
                    let ty = isUnderline(bf, key: e.to) ? rb.maxY : rb.midY
                    minTargetY = min(minTargetY, ty)
                    maxTargetY = max(maxTargetY, ty)
                    minChildNearX = min(minChildNearX, rb.minX)
                    maxChildNearX = max(maxChildNearX, rb.maxX)
                }
            }
            let useSharedSpine = useUnifiedBus || (isHorizontalFan && edges.count >= 28 && (maxTargetY - minTargetY) > 1200)

            if useSharedSpine {
                let parentY = parentUnder ? ra.maxY : ra.midY
                let busX: CGFloat
                let parentExitX: CGFloat
                let sign: CGFloat = (dir == .right) ? 1 : -1
                if dir == .right {
                    parentExitX = ra.maxX
                    let idealMid = (ra.maxX + minChildNearX) * 0.56
                    let safeMin = min(minChildNearX - 14, ra.maxX + 34)
                    busX = min(minChildNearX - 14, max(safeMin, idealMid))
                } else {
                    parentExitX = ra.minX
                    let idealMid = (ra.minX + maxChildNearX) * 0.56
                    let safeMax = max(maxChildNearX + 14, ra.minX - 34)
                    busX = max(maxChildNearX + 14, min(safeMax, idealMid))
                }
                let cornerR: CGFloat = (edgeStyle == .elbow)
                    ? min(9, abs(minChildNearX - busX) * 0.45, max(0, (maxTargetY - minTargetY) * 0.25))
                    : 0
                let spineTop = min(minTargetY, parentY)
                let spineBottom = max(maxTargetY, parentY)
                let spineBounds = CGRect(
                    x: min(parentExitX, busX) - 40,
                    y: spineTop - 20,
                    width: abs(busX - parentExitX) + 120,
                    height: (spineBottom - spineTop) + 40
                )
                let firstB = edges.first.flatMap { result.frames[$0.to] }
                let firstDepth = firstB?.depth ?? (a.depth + 1)
                let spineColor = (isBlackTrunkTemplate && firstDepth == 1) ? trunkInk : palette.branchColor(firstB?.branchIndex)
                let spineWidth = MindMapEdges.lineWidth(childDepth: firstDepth)

                if cullRect == nil || spineBounds.intersects(cullRect!) {
                    var trunk = Path()
                    // Single crisp horizontal trunk right into the vertical bus (zero notch)
                    trunk.move(to: CGPoint(x: parentExitX, y: parentY))
                    trunk.addLine(to: CGPoint(x: busX, y: parentY))
                    let trimTop = (minTargetY < parentY - cornerR) ? (minTargetY + cornerR) : spineTop
                    let trimBot = (maxTargetY > parentY + cornerR) ? (maxTargetY - cornerR) : spineBottom
                    let drawTop = cullRect.map { max(trimTop, $0.minY - 40) } ?? trimTop
                    let drawBot = cullRect.map { min(trimBot, $0.maxY + 40) } ?? trimBot
                    if drawBot >= drawTop {
                        trunk.move(to: CGPoint(x: busX, y: drawTop))
                        trunk.addLine(to: CGPoint(x: busX, y: drawBot))
                    }
                    ctx.stroke(
                        trunk,
                        with: .color(spineColor.opacity(0.90)),
                        style: StrokeStyle(lineWidth: spineWidth, lineCap: .round, lineJoin: .round)
                    )
                }

                for edge in edges {
                    guard let b = result.frames[edge.to] else { continue }
                    let rb = b.rect.offsetBy(dx: m.x, dy: m.y)
                    let childUnder = isUnderline(b, key: edge.to)
                    let isThickPrimaryUnder = (theme.isUnderlineTemplate || branchColorMode == .line) && b.depth == 1 && childUnder
                    let ty = childUnder ? rb.maxY : rb.midY
                    let tx = dir == .right ? rb.minX : rb.maxX
                    let branchBox = CGRect(
                        x: min(busX, rb.minX) - 8,
                        y: min(ty, rb.minY) - 8,
                        width: max(rb.maxX, busX) - min(busX, rb.minX) + 16,
                        height: rb.height + 16
                    )
                    if let cullRect, !branchBox.intersects(cullRect) { continue }

                    let emphasised = edge.to.map { highlight.contains($0) } ?? false
                    let branchTint = palette.branchColor(b.branchIndex)
                    var connectorColor = (isBlackTrunkTemplate && b.depth == 1) ? trunkInk : branchTint
                    if heatmap, let id = edge.to, let level = mastery[id], level != .noCards { connectorColor = level.color }
                    if emphasised { connectorColor = Self.selectionSkyBlue }
                    let width = MindMapEdges.lineWidth(childDepth: b.depth) + (emphasised ? 0.6 : 0)

                    var branchPath = Path()
                    let isTopOuter = cornerR > 0.5 && abs(ty - minTargetY) < 0.5 && ty < parentY - cornerR
                    let isBotOuter = cornerR > 0.5 && abs(ty - maxTargetY) < 0.5 && ty > parentY + cornerR
                    if isTopOuter {
                        branchPath.move(to: CGPoint(x: busX, y: ty + cornerR))
                        branchPath.addQuadCurve(to: CGPoint(x: busX + sign * cornerR, y: ty), control: CGPoint(x: busX, y: ty))
                        branchPath.addLine(to: CGPoint(x: tx, y: ty))
                    } else if isBotOuter {
                        branchPath.move(to: CGPoint(x: busX, y: ty - cornerR))
                        branchPath.addQuadCurve(to: CGPoint(x: busX + sign * cornerR, y: ty), control: CGPoint(x: busX, y: ty))
                        branchPath.addLine(to: CGPoint(x: tx, y: ty))
                    } else {
                        branchPath.move(to: CGPoint(x: busX, y: ty))
                        branchPath.addLine(to: CGPoint(x: tx, y: ty))
                    }
                    if childUnder && !isThickPrimaryUnder {
                        branchPath.addLine(to: CGPoint(x: dir == .right ? rb.maxX : rb.minX, y: rb.maxY))
                    }
                    ctx.stroke(
                        branchPath,
                        with: .color(connectorColor.opacity(0.90)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                    if !childUnder && lineFinish != .none {
                        ConnectorPathCache.drawLineFinish(
                            ctx,
                            finish: lineFinish,
                            at: CGPoint(x: tx, y: ty),
                            direction: b.direction,
                            color: connectorColor,
                            lineWidth: width
                        )
                    }
                    if isThickPrimaryUnder {
                        var thickBar = Path()
                        thickBar.move(to: CGPoint(x: rb.minX, y: rb.maxY))
                        thickBar.addLine(to: CGPoint(x: rb.maxX, y: rb.maxY))
                        ctx.stroke(thickBar, with: .color(branchTint), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    }
                }
                continue
            }

            // Cached Connector Paths: Orthogonal / Rounded Elbow / Cubic Curve / Petal Flower / Geometric Oblique
            for edge in edges {
                guard let b = result.frames[edge.to] else { continue }
                let rb = b.rect.offsetBy(dx: m.x, dy: m.y)
                if let cullRect, !ra.union(rb).intersects(cullRect) { continue }

                let parentHasStem = a.depth > 0 && b.direction != .indent && b.direction != .indentLeft
                let childUnder = isUnderline(b, key: edge.to)
                let isThickPrimaryUnder = (theme.isUnderlineTemplate || (rainbowScheme != .none && branchColorMode == .line)) && b.depth == 1 && childUnder
                let (border, fork, target) = MindMapEdges.anchors(
                    parent: ra,
                    parentDepth: a.depth,
                    parentUnderline: parentUnder,
                    parentHasStem: parentHasStem,
                    child: rb,
                    childUnderline: childUnder,
                    direction: b.direction,
                    style: edgeStyle
                )
                let emphasised = edge.to.map { highlight.contains($0) } ?? false
                let branchTint = palette.branchColor(b.branchIndex)
                var connectorColor = (isBlackTrunkTemplate && b.depth == 1) ? trunkInk : branchTint
                var underlineColor = branchTint
                if heatmap, let id = edge.to, let level = mastery[id], level != .noCards {
                    connectorColor = level.color
                    underlineColor = level.color
                }
                if emphasised {
                    connectorColor = Self.selectionSkyBlue
                }
                let width = MindMapEdges.lineWidth(childDepth: b.depth) + (emphasised ? 0.6 : 0)

                if childUnder && !isThickPrimaryUnder && connectorColor == underlineColor {
                    let endX = (b.direction == .left || b.direction == .indentLeft) ? rb.minX : rb.maxX
                    let path = ConnectorPathCache.shared.path(
                        border: border,
                        fork: fork,
                        target: target,
                        direction: b.direction,
                        style: edgeStyle,
                        underlineTailX: endX
                    )
                    ctx.stroke(
                        path,
                        with: .color(connectorColor.opacity(0.92)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                } else {
                    let path = ConnectorPathCache.shared.path(
                        border: border,
                        fork: fork,
                        target: target,
                        direction: b.direction,
                        style: edgeStyle
                    )
                    ctx.stroke(
                        path,
                        with: .color(connectorColor.opacity(0.92)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                    if !childUnder && lineFinish != .none {
                        ConnectorPathCache.drawLineFinish(
                            ctx,
                            finish: lineFinish,
                            at: target,
                            direction: b.direction,
                            color: connectorColor,
                            lineWidth: width
                        )
                    }
                    if childUnder {
                        var line = Path()
                        line.move(to: CGPoint(x: rb.minX, y: rb.maxY))
                        line.addLine(to: CGPoint(x: rb.maxX, y: rb.maxY))
                        ctx.stroke(
                            line,
                            with: .color(underlineColor.opacity(isThickPrimaryUnder ? 1.0 : 0.92)),
                            style: StrokeStyle(lineWidth: isThickPrimaryUnder ? 4.5 : width, lineCap: .round)
                        )
                    }
                }
            }
        }
    }

    @MainActor
    private func drawNodes(
        _ ctx: GraphicsContext,
        result: MindMapLayout.Result,
        visibleKeys: [MindMapLayout.Key],
        margin m: CGPoint,
        cullRect: CGRect?
    ) {
        for key in visibleKeys {
            guard let frame = result.frames[key] else { continue }
            let r = frame.rect.offsetBy(dx: m.x, dy: m.y)
            if let cullRect, !r.intersects(cullRect) { continue }
            if key == nil && isEditingRootTitle { continue }
            if let id = key, (editing == id || noteEditing == id) { continue }

            let id = key
            let node = id.flatMap { tree[$0] }
            let style = self.style(for: key, depth: frame.depth)
            let isRoot = frame.depth == 0
            let level = id.flatMap { mastery[$0] } ?? MasteryLevel.noCards
            let isPrimarySelected = (id != nil && id == selected) || (id == nil && isRoot && isRootSelected)
            let isHighlighted = id.map { highlight.contains($0) } ?? false
            let isArrowTargetHovered = (id != nil && id == hoveredArrowTargetID)
            let isDropTargetHovered = (id != nil && id == dropTargetNodeID)
            let isMatched = id.map { searchMatches.contains($0) } ?? false
            let isActiveMatch = (id != nil && id == activeSearchMatch)
            let dimmedBySearch = isSearchActive && !searchMatches.isEmpty && !isMatched
            let shouldMaskForLevel = !recallWeakOnly || (level != .mastered)
            let isMaskedByRecall = isRecallMode && !isRoot && shouldMaskForLevel && (id.map { !revealedRecallNodes.contains($0) } ?? false)
            let branch = palette.branchColor(frame.branchIndex)
            let heat: Color? = (heatmap && level != .noCards) ? level.color : nil
            let rainbowResolved = (!isRoot && rainbowScheme != .none)
                ? palette.rainbowNodeColors(depth: frame.depth, branchIndex: frame.branchIndex, isUnderline: style.underlineTopic)
                : nil

            var nodeCtx = ctx
            if dimmedBySearch {
                nodeCtx.opacity = 0.26
            }

            let effectiveRadius = style.fullCapsule ? min(r.height * 0.5, 42) : style.cornerRadius
            let shape = Path(roundedRect: r, cornerRadius: effectiveRadius)

            if isRoot {
                if palette.rootIsUnderline && !(rainbowScheme != .none && branchColorMode == .tinted) {
                    var bar = Path()
                    bar.move(to: CGPoint(x: r.minX + 2, y: r.maxY - 1.5))
                    bar.addLine(to: CGPoint(x: r.maxX - 2, y: r.maxY - 1.5))
                    nodeCtx.stroke(bar, with: .color(palette.text), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                } else if let rootBorder = palette.rootBorder {
                    nodeCtx.fill(shape, with: .color(palette.rootFill))
                    nodeCtx.stroke(shape, with: .color(rootBorder), lineWidth: 1.8)
                } else {
                    nodeCtx.drawLayer { layer in
                        layer.addFilter(.shadow(color: .black.opacity(palette.isDark ? 0.32 : 0.11), radius: 7, y: 2))
                        layer.fill(shape, with: .color(palette.rootFill))
                    }
                }
            } else if style.thickPrimaryUnderline || style.underlineTopic {
                if let heat {
                    nodeCtx.fill(shape, with: .color(heat.opacity(0.17)))
                }
            } else if let rainbowResolved {
                if let heat {
                    nodeCtx.fill(shape, with: .color(palette.canvas))
                    nodeCtx.fill(shape, with: .color(heat.opacity(0.22)))
                    nodeCtx.stroke(shape, with: .color(heat.opacity(0.75)), lineWidth: 1.2)
                } else if branchColorMode == .tinted {
                    nodeCtx.fill(shape, with: .color(rainbowResolved.fill))
                    if frame.depth >= 2 {
                        nodeCtx.stroke(shape, with: .color(rainbowResolved.border.opacity(0.45)), lineWidth: 1.0)
                    }
                } else {
                    nodeCtx.fill(shape, with: .color(rainbowResolved.fill))
                    nodeCtx.stroke(shape, with: .color(rainbowResolved.border.opacity(0.78)), lineWidth: 1.15)
                }
            } else if style.depth == 1, let cardFill = palette.primaryCardFill {
                let tint = heat ?? branch
                nodeCtx.fill(shape, with: .color(heat.map { $0.opacity(0.24) } ?? cardFill))
                if heat != nil || palette.isDark {
                    nodeCtx.stroke(shape, with: .color(tint.opacity(0.45)), lineWidth: 1.1)
                }
            } else if style.depth == 1 {
                let tint = heat ?? branch
                nodeCtx.fill(shape, with: .color(palette.canvas))
                nodeCtx.fill(shape, with: .color(tint.opacity(palette.topicFillOpacity + (heat != nil ? 0.08 : 0))))
                nodeCtx.stroke(shape, with: .color(tint.opacity(0.85)), lineWidth: 1.25)
            } else if let subFill = palette.subtopicCardFill {
                let tint = heat ?? branch
                nodeCtx.fill(shape, with: .color(heat.map { $0.opacity(0.20) } ?? subFill))
                nodeCtx.stroke(shape, with: .color(tint.opacity(0.32)), lineWidth: 0.95)
            } else {
                let tint = heat ?? branch
                nodeCtx.fill(shape, with: .color(heat.map { $0.opacity(0.20) } ?? palette.boxFill))
                nodeCtx.stroke(shape, with: .color(tint.opacity(0.48)), lineWidth: 1.0)
            }

            // Selection / Marquee / Drop-Target / Arrow-Target / Search Rings rendered directly on GPU Canvas
            if isDropTargetHovered {
                let dropRing = Path(roundedRect: r.insetBy(dx: -4, dy: -4), cornerRadius: effectiveRadius + 4)
                nodeCtx.fill(dropRing, with: .color(Self.selectionSkyBlue.opacity(0.14)))
                nodeCtx.stroke(
                    dropRing,
                    with: .color(Self.selectionSkyBlue),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round, dash: [6, 4])
                )
            } else if isArrowTargetHovered {
                let hoverRing = Path(roundedRect: r.insetBy(dx: -3.5, dy: -3.5), cornerRadius: effectiveRadius + 3.5)
                nodeCtx.fill(hoverRing, with: .color(Color.orange.opacity(0.14)))
                nodeCtx.stroke(hoverRing, with: .color(Color.orange), lineWidth: 2.4)
            } else if isMatched {
                let matchRing = Path(roundedRect: r.insetBy(dx: -3.5, dy: -3.5), cornerRadius: effectiveRadius + 3.5)
                nodeCtx.fill(matchRing, with: .color(Color.orange.opacity(isActiveMatch ? 0.16 : 0.08)))
                nodeCtx.stroke(matchRing, with: .color(Color.orange), lineWidth: isActiveMatch ? 2.6 : 1.7)
            } else if isPrimarySelected || isHighlighted {
                let ring = Path(roundedRect: r.insetBy(dx: -3, dy: -3), cornerRadius: effectiveRadius + 3)
                if isHighlighted && !isPrimarySelected {
                    nodeCtx.fill(ring, with: .color(Self.selectionSkyBlue.opacity(0.08)))
                }
                nodeCtx.stroke(ring, with: .color(Self.selectionSkyBlue), lineWidth: 2.2)
            }

            if isMaskedByRecall {
                let veilRect = r.insetBy(dx: 5, dy: 4)
                let veilPath = Path(roundedRect: veilRect, cornerRadius: max(5, effectiveRadius - 3))
                nodeCtx.fill(veilPath, with: .color((palette.isDark ? Color.white : Color.black).opacity(0.065)))
                let veilLabel = nodeCtx.resolve(
                    Text("••• 点击揭晓")
                        .font(.system(size: min(style.fontSize * 0.85, 12.5), weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.secondaryText)
                )
                nodeCtx.draw(veilLabel, at: CGPoint(x: r.midX, y: r.midY), anchor: .center)
                if let node {
                    drawCardBadge(nodeCtx, node: node, level: level, nodeRect: r)
                }
                continue
            }

            var cursorX = r.minX + style.padding.width
            let contentTop = r.minY + style.padding.height
            let contentMaxX = r.maxX - style.padding.width

            if style.isTodo {
                let boxRect = CGRect(x: cursorX, y: contentTop + 2, width: 14, height: 14)
                let boxPath = Path(roundedRect: boxRect, cornerRadius: 3.5)
                if style.isDone {
                    nodeCtx.fill(boxPath, with: .color(.green))
                    var tick = Path()
                    tick.move(to: CGPoint(x: boxRect.minX + 3.2, y: boxRect.midY + 0.3))
                    tick.addLine(to: CGPoint(x: boxRect.minX + 5.8, y: boxRect.maxY - 3.5))
                    tick.addLine(to: CGPoint(x: boxRect.maxX - 3.0, y: boxRect.minY + 3.8))
                    nodeCtx.stroke(tick, with: .color(.white), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                } else {
                    nodeCtx.stroke(
                        boxPath,
                        with: .color(isRoot ? palette.rootText.opacity(0.8) : palette.branchColor(frame.branchIndex)),
                        lineWidth: 1.45
                    )
                }
                cursorX += 18
            } else if style.isDone {
                let check = nodeCtx.resolve(Image(systemName: "checkmark.circle.fill"))
                var checkCopy = check
                checkCopy.shading = .color(.green)
                nodeCtx.draw(checkCopy, in: CGRect(x: cursorX, y: contentTop + 2, width: 14, height: 14))
                cursorX += 18
            }

            let isLowDetailLOD = zoomScale < 0.34
            if !isLowDetailLOD, let markers = node?.markerList, !markers.isEmpty {
                for marker in markers {
                    drawMarkerBadge(nodeCtx, marker: marker, at: CGPoint(x: cursorX, y: contentTop + 1.5), size: 15.5)
                    cursorX += 18
                }
                cursorX += 2
            }

            let defaultNodeTextColor: Color = if isRoot {
                palette.rootText
            } else if let rainbowResolved {
                rainbowResolved.text
            } else {
                palette.text
            }

            if let prefix = style.numberPrefix, !prefix.isEmpty {
                let prefixColor: Color = if isRoot {
                    palette.rootText.opacity(0.9)
                } else if rainbowResolved != nil && branchColorMode == .tinted && frame.depth == 1 {
                    defaultNodeTextColor.opacity(0.92)
                } else {
                    branch
                }
                let resolvedPrefix = nodeCtx.resolve(
                    Text(prefix)
                        .font(.system(size: style.fontSize * 0.92, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(prefixColor)
                )
                let pSize = resolvedPrefix.measure(in: CGSize(width: 120, height: 40))
                nodeCtx.draw(resolvedPrefix, at: CGPoint(x: cursorX, y: contentTop + 1), anchor: .topLeading)
                cursorX += ceil(pSize.width) + 5
            }

            let rawNodeContent = (isRoot && root == nil)
                ? rootTitle
                : MathAndMediaFormatter.stripImageMarkdown(node?.content ?? (id.map(label) ?? rootTitle))
            let titleString = (isRoot && root == nil) ? rootTitle : (id.map(label) ?? rootTitle)
            let baseTextColor = node?.textColor?.color ?? defaultNodeTextColor
            let effectiveTextColor = style.isDone ? baseTextColor.opacity(0.55) : baseTextColor
            var titleText: Text
            if InlineRichText.containsInlineMarkup(rawNodeContent) {
                let baseTag: Int = node?.textColor?.rawValue.hashValue ?? (isRoot ? 1 : (rainbowResolved != nil ? (frame.branchIndex ?? 0) + 100 : 0))
                let colorTag = baseTag ^ (style.isDone ? 0x55AA : 0)
                let attr = MindMapAttributedTextCache.shared.attributedString(
                    for: rawNodeContent,
                    fontSize: style.fontSize,
                    isBold: style.isBold,
                    isSemibold: style.isSemibold,
                    isItalic: style.textStyle.contains(.italic),
                    isUnderline: style.textStyle.contains(.underline),
                    isStrike: style.textStyle.contains(.strikethrough) || style.isDone,
                    baseColor: effectiveTextColor,
                    colorHash: colorTag,
                    isDark: palette.isDark
                )
                titleText = Text(attr)
            } else {
                titleText = Text(titleString)
                    .font(style.font)
                    .foregroundStyle(effectiveTextColor)
                if style.textStyle.contains(.underline) { titleText = titleText.underline() }
                if style.textStyle.contains(.strikethrough) || style.isDone { titleText = titleText.strikethrough() }
            }

            let availTitleWidth = max(24, contentMaxX - cursorX - style.trailingAccessoryWidth)
            let resolvedTitle = nodeCtx.resolve(titleText)
            let titleMeasured = resolvedTitle.measure(in: CGSize(width: availTitleWidth, height: r.height))

            if let h = node?.highlight {
                let hRect = CGRect(x: cursorX - 2, y: contentTop - 1, width: min(titleMeasured.width + 4, availTitleWidth + 4), height: titleMeasured.height + 2)
                nodeCtx.fill(Path(roundedRect: hRect, cornerRadius: 4), with: .color(h.highlightColor))
            }
            nodeCtx.draw(
                resolvedTitle,
                in: CGRect(x: cursorX, y: contentTop, width: availTitleWidth, height: ceil(titleMeasured.height) + 4)
            )

            let isNodeBeingEdited = (key != nil) && (key == editing || key == noteEditing)
            if style.hasNoteBadge && !isNodeBeingEdited {
                let badgeRect = Self.noteBadgeRect(nodeRect: r, style: style)
                let noteTint = Color(hex: 0x10B981)
                let badgeShape = Path(roundedRect: badgeRect, cornerRadius: 4)
                nodeCtx.fill(badgeShape, with: .color(noteTint))
                // Crisp solid white 3-line note motif
                var motif = Path()
                motif.move(to: CGPoint(x: badgeRect.minX + 3.8, y: badgeRect.minY + 4.8))
                motif.addLine(to: CGPoint(x: badgeRect.maxX - 3.8, y: badgeRect.minY + 4.8))
                motif.move(to: CGPoint(x: badgeRect.minX + 3.8, y: badgeRect.minY + 8.0))
                motif.addLine(to: CGPoint(x: badgeRect.maxX - 3.8, y: badgeRect.minY + 8.0))
                motif.move(to: CGPoint(x: badgeRect.minX + 3.8, y: badgeRect.minY + 11.2))
                motif.addLine(to: CGPoint(x: badgeRect.maxX - 6.0, y: badgeRect.minY + 11.2))
                nodeCtx.stroke(
                    motif,
                    with: .color(.white),
                    style: StrokeStyle(lineWidth: 1.45, lineCap: .round)
                )
            }

            let titleRowHeight = max(ceil(titleMeasured.height), (style.markerCount > 0 || style.hasNoteBadge) ? 18 : 16)
            var bodyBottomY = contentTop + titleRowHeight

            if let firstImgName = style.imageFilenames.first {
                let imgRect = CGRect(
                    x: r.minX + style.padding.width,
                    y: bodyBottomY + 5,
                    width: max(40, r.width - style.padding.width * 2),
                    height: MapNodeStyle.imageThumbnailHeight
                )
                nodeCtx.fill(
                    Path(roundedRect: imgRect, cornerRadius: 7),
                    with: .color((palette.isDark ? Color.white : Color.black).opacity(0.055))
                )
                let thumb = onImageDecoded != nil
                    ? MediaImageCache.shared.cachedThumbnail(named: firstImgName)
                    : MediaImageCache.shared.platformImage(named: firstImgName)
                if let plat = thumb, plat.size.width > 1, plat.size.height > 1 {
                    let scaleFactor = min(imgRect.width / plat.size.width, imgRect.height / plat.size.height)
                    let drawSize = CGSize(width: plat.size.width * scaleFactor, height: plat.size.height * scaleFactor)
                    let drawRect = CGRect(
                        x: imgRect.midX - drawSize.width / 2,
                        y: imgRect.midY - drawSize.height / 2,
                        width: drawSize.width,
                        height: drawSize.height
                    )
                    nodeCtx.drawLayer { imgLayer in
                        imgLayer.clip(to: Path(roundedRect: drawRect, cornerRadius: 6))
                        #if os(macOS)
                        imgLayer.draw(Image(nsImage: plat), in: drawRect)
                        #else
                        imgLayer.draw(Image(uiImage: plat), in: drawRect)
                        #endif
                    }
                } else {
                    if let onImageDecoded {
                        MediaImageCache.shared.warmThumbnailNearViewport(
                            named: firstImgName,
                            isInteracting: isInteractingWithCamera,
                            onDecoded: onImageDecoded
                        )
                    }
                    var ph = nodeCtx.resolve(Image(systemName: "photo"))
                    ph.shading = .color(palette.secondaryText)
                    nodeCtx.draw(ph, in: CGRect(x: imgRect.midX - 10, y: imgRect.midY - 8, width: 20, height: 16))
                }
                if style.imageFilenames.count > 1 {
                    let badgeText = nodeCtx.resolve(
                        Text("+\(style.imageFilenames.count - 1)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    )
                    let pill = CGRect(x: imgRect.maxX - 26, y: imgRect.maxY - 18, width: 22, height: 14)
                    nodeCtx.fill(Path(roundedRect: pill, cornerRadius: 7), with: .color(.black.opacity(0.62)))
                    nodeCtx.draw(badgeText, at: CGPoint(x: pill.midX, y: pill.midY), anchor: .center)
                }
                bodyBottomY = imgRect.maxY
            }

            if let linkLabel = style.linkDisplayText, !linkLabel.isEmpty {
                let linkTop = bodyBottomY + 5
                let linkMaxW = max(44, r.width - style.padding.width * 2)
                let linkTint = isRoot ? palette.rootText : Color(hex: 0x3B82F6)
                let pillRect = CGRect(
                    x: r.minX + style.padding.width,
                    y: linkTop,
                    width: min(linkMaxW, max(72, CGFloat(linkLabel.count) * 7.0 + 24)),
                    height: MapNodeStyle.linkPillHeight
                )
                nodeCtx.fill(
                    Path(roundedRect: pillRect, cornerRadius: 6),
                    with: .color(linkTint.opacity(palette.isDark ? 0.22 : 0.11))
                )
                var linkSym = nodeCtx.resolve(Image(systemName: "link"))
                linkSym.shading = .color(linkTint)
                nodeCtx.draw(linkSym, in: CGRect(x: pillRect.minX + 5, y: pillRect.midY - 5, width: 10, height: 10))
                let resolvedLink = nodeCtx.resolve(
                    Text(linkLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(linkTint)
                        .underline()
                )
                nodeCtx.draw(
                    resolvedLink,
                    in: CGRect(x: pillRect.minX + 18, y: pillRect.minY + 3, width: max(20, pillRect.width - 23), height: pillRect.height - 4)
                )
                bodyBottomY = pillRect.maxY
            }

            if let table = style.nodeTable, !table.isEmpty {
                let tableTop = bodyBottomY + 6
                let tableW = max(80, r.width - style.padding.width * 2)
                let rowH = MapNodeStyle.tableRowHeight
                let tableH = CGFloat(table.rows.count) * rowH
                let tableRect = CGRect(x: r.minX + style.padding.width, y: tableTop, width: tableW, height: tableH)
                let cols = max(1, table.columnCount)
                let colW = tableW / CGFloat(cols)
                let borderCol = (palette.isDark ? Color.white : Color.black).opacity(0.22)
                let headerFill = (palette.isDark ? Color.white : Color.black).opacity(0.08)

                // Header row fill
                nodeCtx.fill(
                    Path(roundedRect: CGRect(x: tableRect.minX, y: tableRect.minY, width: tableW, height: rowH), cornerRadius: 4),
                    with: .color(headerFill)
                )
                // Outer border
                nodeCtx.stroke(Path(roundedRect: tableRect, cornerRadius: 4), with: .color(borderCol), lineWidth: 0.85)
                // Horizontal and vertical grid lines
                var grid = Path()
                for rowIdx in 1..<table.rows.count {
                    let y = tableRect.minY + CGFloat(rowIdx) * rowH
                    grid.move(to: CGPoint(x: tableRect.minX, y: y))
                    grid.addLine(to: CGPoint(x: tableRect.maxX, y: y))
                }
                for colIdx in 1..<cols {
                    let x = tableRect.minX + CGFloat(colIdx) * colW
                    grid.move(to: CGPoint(x: x, y: tableRect.minY))
                    grid.addLine(to: CGPoint(x: x, y: tableRect.maxY))
                }
                nodeCtx.stroke(grid, with: .color(borderCol), lineWidth: 0.7)

                // Cell text (supports inline rich text styling)
                let cellTextColor = isRoot ? palette.rootText : palette.text
                for (rowIdx, row) in table.rows.enumerated() {
                    for colIdx in 0..<cols {
                        let cellVal = colIdx < row.count ? row[colIdx] : ""
                        guard !cellVal.isEmpty else { continue }
                        let cellRect = CGRect(
                            x: tableRect.minX + CGFloat(colIdx) * colW + 4,
                            y: tableRect.minY + CGFloat(rowIdx) * rowH + 3,
                            width: max(8, colW - 8),
                            height: rowH - 4
                        )
                        let resolvedCell: GraphicsContext.ResolvedText
                        if InlineRichText.containsInlineMarkup(cellVal) {
                            let attr = MindMapAttributedTextCache.shared.attributedString(
                                for: cellVal,
                                fontSize: 10.5,
                                isBold: false,
                                isSemibold: rowIdx == 0,
                                isItalic: false,
                                isUnderline: false,
                                isStrike: false,
                                baseColor: cellTextColor,
                                colorHash: (isRoot ? 1 : 2) * 31 + (palette.isDark ? 1 : 0),
                                isDark: palette.isDark
                            )
                            resolvedCell = nodeCtx.resolve(Text(attr))
                        } else {
                            resolvedCell = nodeCtx.resolve(
                                Text(cellVal)
                                    .font(.system(size: 10.5, weight: rowIdx == 0 ? .semibold : .regular))
                                    .foregroundStyle(cellTextColor)
                            )
                        }
                        nodeCtx.draw(resolvedCell, in: cellRect)
                    }
                }
                bodyBottomY = tableRect.maxY
            }

            if let note = style.noteText, !note.isEmpty {
                let noteTop = bodyBottomY + 5
                let noteHeight = min(84, max(18, r.maxY - style.padding.height - noteTop))
                let noteBox = CGRect(
                    x: r.minX + style.padding.width,
                    y: noteTop,
                    width: max(36, r.width - style.padding.width * 2),
                    height: noteHeight
                )
                let useLightOverlay = isRoot || (rainbowResolved != nil && branchColorMode == .tinted && frame.depth == 1)
                let themeAccent = rainbowResolved?.line ?? palette.branchColor(frame.branchIndex)
                let noteFill: Color = useLightOverlay
                    ? Color.white.opacity(0.20)
                    : themeAccent.opacity(palette.isDark ? 0.24 : 0.145)
                let barColor: Color = useLightOverlay
                    ? Color.white.opacity(0.85)
                    : themeAccent.opacity(palette.isDark ? 0.90 : 0.85)
                let notePath = Path(roundedRect: noteBox, cornerRadius: 5.5)
                nodeCtx.fill(notePath, with: .color(noteFill))
                nodeCtx.stroke(
                    notePath,
                    with: .color(useLightOverlay ? Color.white.opacity(0.32) : themeAccent.opacity(palette.isDark ? 0.42 : 0.30)),
                    lineWidth: 0.75
                )
                let barRect = CGRect(x: noteBox.minX + 5, y: noteBox.minY + 4, width: 2.5, height: max(8, noteBox.height - 8))
                nodeCtx.fill(
                    Path(roundedRect: barRect, cornerRadius: 1.25),
                    with: .color(barColor)
                )
                let noteTextColor = isRoot
                    ? palette.rootText.opacity(0.88)
                    : (rainbowResolved?.noteText.opacity(0.92) ?? palette.text.opacity(0.76))
                let resolvedNote: GraphicsContext.ResolvedText
                if InlineRichText.containsInlineMarkup(note) {
                    let attr = MindMapAttributedTextCache.shared.attributedString(
                        for: note,
                        fontSize: 10.5,
                        isBold: false,
                        isSemibold: false,
                        isItalic: false,
                        isUnderline: false,
                        isStrike: false,
                        baseColor: noteTextColor,
                        colorHash: (isRoot ? 5 : 7) * 31 + (palette.isDark ? 1 : 0),
                        isDark: palette.isDark
                    )
                    resolvedNote = nodeCtx.resolve(Text(attr))
                } else {
                    resolvedNote = nodeCtx.resolve(
                        Text(note)
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(noteTextColor)
                    )
                }
                nodeCtx.draw(
                    resolvedNote,
                    in: CGRect(
                        x: noteBox.minX + 11.5,
                        y: noteBox.minY + 4,
                        width: max(20, noteBox.width - 16.5),
                        height: max(12, noteBox.height - 8)
                    )
                )
            }

            if let node, (!isRoot || root != nil) {
                drawCardBadge(nodeCtx, node: node, level: level, nodeRect: r)
            }
        }
    }

    private func drawMarkerBadge(_ ctx: GraphicsContext, marker: NodeMarker, at origin: CGPoint, size: CGFloat) {
        let box = CGRect(origin: origin, size: CGSize(width: size, height: size))
        if let emoji = marker.stickerEmoji {
            let txt = ctx.resolve(Text(emoji).font(.system(size: size * 0.90)))
            ctx.draw(txt, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        } else if marker.isColorDot {
            let dotRect = box.insetBy(dx: size * 0.12, dy: size * 0.12)
            let dot = Path(ellipseIn: dotRect)
            ctx.fill(dot, with: .color(marker.color))
            ctx.stroke(dot, with: .color(.white.opacity(0.7)), lineWidth: 1)
        } else if let p = marker.priorityNumber {
            ctx.fill(Path(roundedRect: box, cornerRadius: size * 0.30), with: .color(marker.color))
            let txt = ctx.resolve(
                Text("\(p)")
                    .font(.system(size: size * 0.68, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white)
            )
            ctx.draw(txt, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        } else if let frac = marker.progressFraction {
            let circle = Path(ellipseIn: box.insetBy(dx: 0.75, dy: 0.75))
            if frac >= 0.99 {
                ctx.fill(circle, with: .color(marker.color))
                var chk = ctx.resolve(Image(systemName: "checkmark"))
                chk.shading = .color(.white)
                ctx.draw(chk, in: box.insetBy(dx: 3.5, dy: 3.5))
            } else {
                ctx.stroke(circle, with: .color(marker.color), lineWidth: 1.5)
                if frac > 0 {
                    var pie = Path()
                    let c = CGPoint(x: box.midX, y: box.midY)
                    pie.move(to: c)
                    pie.addArc(center: c, radius: size / 2 - 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * frac), clockwise: false)
                    pie.closeSubpath()
                    ctx.fill(pie, with: .color(marker.color))
                }
            }
        } else if marker == .progPause || marker == .progCancel || marker == .progReview || marker == .progBlocked {
            let circle = Path(ellipseIn: box.insetBy(dx: 0.5, dy: 0.5))
            ctx.fill(circle, with: .color(marker.color))
            let iconName: String = switch marker {
            case .progPause: "pause.fill"
            case .progReview: "eye.fill"
            case .progBlocked: "exclamationmark"
            default: "xmark"
            }
            var sym = ctx.resolve(Image(systemName: iconName))
            sym.shading = .color(.white)
            ctx.draw(sym, in: box.insetBy(dx: 3.8, dy: 3.8))
        } else {
            var sym = ctx.resolve(Image(systemName: marker.systemImage))
            sym.shading = .color(marker.color)
            ctx.draw(sym, in: box.insetBy(dx: 1, dy: 1))
        }
    }

    /// Deterministic far-right green note badge rect shared 1:1 by canvas drawing and tap hit-testing.
    static func noteBadgeRect(nodeRect r: CGRect, style: MapNodeStyle) -> CGRect {
        let badgeSize: CGFloat = 16
        let badgeX = max(r.minX + style.padding.width, r.maxX - style.padding.width - badgeSize)
        let firstLineH = ceil(style.fontSize * 1.32)
        let contentTop = r.minY + style.padding.height
        // Keep >= 9pt below top edge so it stays cleanly separated from any top-right orange card badge
        let badgeY = max(r.minY + 9, contentTop + max(0, (firstLineH - badgeSize) * 0.5))
        return CGRect(x: badgeX, y: badgeY, width: badgeSize, height: badgeSize)
    }

    static func cardBadgeRect(for node: OutlineNode, nodeRect r: CGRect) -> CGRect? {
        if node.qaCardMode != .none {
            return CGRect(x: r.maxX - 24, y: r.minY - 11, width: 19, height: 15)
        } else if ClozeParser.containsCloze(node.content) {
            return CGRect(x: r.maxX - 22, y: r.minY - 11, width: 16, height: 16)
        }
        return nil
    }

    private func drawCardBadge(_ ctx: GraphicsContext, node: OutlineNode, level: MasteryLevel, nodeRect r: CGRect) {
        let vividCardOrange = Color(hex: 0xFF6B2B)
        let tint: Color = (heatmap && level != .noCards) ? level.color : vividCardOrange
        guard let pillRect = Self.cardBadgeRect(for: node, nodeRect: r) else { return }
        if node.qaCardMode != .none {
            let pill = Path(roundedRect: pillRect, cornerRadius: 7.5)
            ctx.fill(pill, with: .color(tint))
            ctx.stroke(pill, with: .color(Color.white), lineWidth: 1.6)
            var icon = ctx.resolve(Image(systemName: node.isBranchCard ? "rectangle.stack.fill" : "rectangle.on.rectangle.fill"))
            icon.shading = .color(.white)
            ctx.draw(icon, in: pillRect.insetBy(dx: 4.2, dy: 3.0))
        } else if ClozeParser.containsCloze(node.content) {
            let circle = Path(ellipseIn: pillRect)
            ctx.fill(circle, with: .color(heatmap && level != .noCards ? level.color : Color(hex: 0xF59E0B)))
            ctx.stroke(circle, with: .color(Color.white), lineWidth: 1.5)
            var icon = ctx.resolve(Image(systemName: "rectangle.dashed"))
            icon.shading = .color(.white)
            ctx.draw(icon, in: pillRect.insetBy(dx: 3.2, dy: 3.2))
        }
    }

    private func drawCollapsePills(
        _ ctx: GraphicsContext,
        result: MindMapLayout.Result,
        visibleKeys: [MindMapLayout.Key],
        margin m: CGPoint,
        cullRect: CGRect?
    ) {
        for key in visibleKeys {
            guard let id = key, let frame = result.frames[key], frame.depth > 0 else { continue }
            guard tree.hasChildren(id) && frame.hasHiddenChildren else { continue }
            let pt = Self.collapsePillCenter(for: frame, isUnderline: isUnderline(frame, key: id), margin: m)
            if let cullRect, !cullRect.insetBy(dx: -24, dy: -24).contains(pt) { continue }

            let branch = palette.branchColor(frame.branchIndex)
            let countText = "\(tree.subtree(of: id).count - 1)"
            let resolved = ctx.resolve(
                Text(countText)
                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(branch)
            )
            let tSize = resolved.measure(in: CGSize(width: 48, height: 20))
            let w = max(18, ceil(tSize.width) + 8)
            let pillRect = CGRect(x: pt.x - w / 2, y: pt.y - 9, width: w, height: 18)
            let pill = Path(roundedRect: pillRect, cornerRadius: 9)
            ctx.fill(pill, with: .color(palette.canvas))
            ctx.stroke(pill, with: .color(branch), lineWidth: 1.35)
            ctx.draw(resolved, at: pt, anchor: .center)
        }
    }

    private func drawRelations(
        _ ctx: GraphicsContext,
        result: MindMapLayout.Result,
        margin m: CGPoint,
        cullRect: CGRect? = nil,
        drawLabels: Bool = false
    ) {
        for rel in relations {
            guard let a = result.frames[rel.fromNodeID], let b = result.frames[rel.toNodeID] else { continue }
            let ra = a.rect.offsetBy(dx: m.x, dy: m.y)
            let rb = b.rect.offsetBy(dx: m.x, dy: m.y)
            let curve = CubicRelationGeometry.resolve(from: ra, to: rb, relation: rel)
            if let cullRect, !curve.boundingBox.insetBy(dx: -32, dy: -32).intersects(cullRect) { continue }

            let isSelectedRel = (selectedRelationID == rel.id)
            let c = rel.color.color
            drawCubicArrow(ctx, curve: curve, color: c, isSelected: isSelectedRel)

            if drawLabels && !rel.label.isEmpty {
                let resolved = ctx.resolve(
                    Text(rel.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(c)
                )
                let tSize = resolved.measure(in: CGSize(width: 160, height: 24))
                let pillRect = CGRect(
                    x: curve.mid.x - (tSize.width + 14) * 0.5,
                    y: curve.mid.y - 10,
                    width: tSize.width + 14,
                    height: 20
                )
                let pill = Path(roundedRect: pillRect, cornerRadius: 10)
                ctx.fill(pill, with: .color(palette.canvas))
                ctx.stroke(pill, with: .color(c), lineWidth: 1.2)
                ctx.draw(resolved, at: curve.mid, anchor: .center)
            }
        }

        if let sourceID = arrowSourceID,
           let sourceFrame = result.frames[sourceID],
           let hoverPt = arrowHoverPoint {
            let ra = sourceFrame.rect.offsetBy(dx: m.x, dy: m.y)
            let targetRect = hoveredArrowTargetID.flatMap { tid in
                result.frames[tid]?.rect.offsetBy(dx: m.x, dy: m.y)
            }
            let previewCurve = CubicRelationGeometry.preview(from: ra, to: hoverPt, hoveredTargetRect: targetRect)
            if cullRect == nil || previewCurve.boundingBox.insetBy(dx: -32, dy: -32).intersects(cullRect!) {
                drawCubicArrow(ctx, curve: previewCurve, color: .orange, isSelected: false, isPreview: true)
            }
        }
    }

    private func drawCubicArrow(
        _ ctx: GraphicsContext,
        curve: CubicRelationGeometry,
        color c: Color,
        isSelected: Bool,
        isPreview: Bool = false
    ) {
        var path = Path()
        path.move(to: curve.start)
        path.addCurve(to: curve.end, control1: curve.c1, control2: curve.c2)

        if isSelected {
            ctx.stroke(
                path,
                with: .color(c.opacity(0.20)),
                style: StrokeStyle(lineWidth: 6.5, lineCap: .round)
            )
            var guides = Path()
            guides.move(to: curve.start)
            guides.addLine(to: curve.c1)
            guides.move(to: curve.end)
            guides.addLine(to: curve.c2)
            ctx.stroke(
                guides,
                with: .color(Self.selectionSkyBlue.opacity(0.82)),
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round, dash: [4, 3])
            )
        }

        ctx.stroke(
            path,
            with: .color(c.opacity(isPreview ? 0.78 : 0.94)),
            style: StrokeStyle(lineWidth: isSelected ? 2.4 : 2.0, lineCap: .round, dash: [7, 4])
        )

        let dotRect = CGRect(x: curve.start.x - 3.5, y: curve.start.y - 3.5, width: 7, height: 7)
        ctx.fill(Path(ellipseIn: dotRect), with: .color(c))

        let angle = curve.endTangentAngle
        let headLength: CGFloat = isSelected ? 11.5 : 10.5
        let spread: CGFloat = .pi / 6.2
        var arrow = Path()
        arrow.move(to: curve.end)
        arrow.addLine(to: CGPoint(
            x: curve.end.x - headLength * cos(angle - spread),
            y: curve.end.y - headLength * sin(angle - spread)
        ))
        arrow.addLine(to: CGPoint(
            x: curve.end.x - headLength * cos(angle + spread),
            y: curve.end.y - headLength * sin(angle + spread)
        ))
        arrow.closeSubpath()
        ctx.fill(arrow, with: .color(c))
    }
}

// MARK: - Equatable Zero-Redraw GPU Snapshot Surface (`30%` Overscan + Metal `.drawingGroup()`)

/// Renders the mind map stage at a frozen `GestureFrameSnapshot`. While `snapshot` and `renderVisualStamp`
/// remain equal during a 60/120Hz pan or pinch gesture, SwiftUI skips `body` completely (`0ms` CPU redraw)
/// and applies a pure GPU `CGAffineTransform` on the `.drawingGroup()` Metal texture!
private struct EquatableMindMapSnapshotSurface: View, Equatable {
    let snapshot: GestureFrameSnapshot
    let renderVisualStamp: Int
    let stageCanvas: MindMapCanvas
    let layout: MindMapLayout.Result

    nonisolated static func == (lhs: EquatableMindMapSnapshotSurface, rhs: EquatableMindMapSnapshotSurface) -> Bool {
        lhs.snapshot == rhs.snapshot && lhs.renderVisualStamp == rhs.renderVisualStamp
    }

    var body: some View {
        let size = snapshot.canvasPixelSize
        let cull = snapshot.cullStageRect.insetBy(dx: -160, dy: -160)
        Canvas { ctx, _ in
            ctx.translateBy(x: snapshot.overscan + snapshot.tx, y: snapshot.overscan + snapshot.ty)
            ctx.scaleBy(x: snapshot.scale, y: snapshot.scale)
            stageCanvas.drawFullStage(
                in: ctx,
                result: layout,
                margin: .zero,
                cullRect: cull,
                gridBounds: cull,
                drawsStaticBadgesForExport: true
            )
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: - Screen-Space Interactive Cubic Relation Control Points & Midpoint Label

private struct ScreenSpaceRelationOverlay: View {
    let relation: MindMapRelation
    let sourceStageRect: CGRect
    let targetStageRect: CGRect
    let curveStage: CubicRelationGeometry
    let camera: PinchPanCamera
    let isSelected: Bool
    let isEditingLabel: Bool
    let canvasColor: Color
    let onTapPill: () -> Void
    let onRequestEditLabel: () -> Void
    let onLiveUpdate: (MindMapRelation) -> Void
    let onCommit: (MindMapRelation) -> Void

    @State private var draftLabel: String = ""
    @FocusState private var labelFocused: Bool

    var body: some View {
        let midScreen = camera.stageToScreen(curveStage.mid)

        Group {
            if isEditingLabel {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(relation.color.color)
                    TextField("输入连接线文字…", text: $draftLabel)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .frame(minWidth: 96, maxWidth: 180)
                        .focused($labelFocused)
                        .onSubmit {
                            commitLabel()
                        }
                    Button {
                        commitLabel()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(relation.color.color)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(canvasColor))
                .overlay(Capsule().strokeBorder(relation.color.color, lineWidth: 1.6))
                .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                .position(midScreen)
                .onAppear {
                    draftLabel = relation.label
                    DispatchQueue.main.async {
                        labelFocused = true
                    }
                }
            } else if !relation.label.isEmpty || isSelected {
                Button {
                    if isSelected {
                        onRequestEditLabel()
                    } else {
                        onTapPill()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 9, weight: .bold))
                        if !relation.label.isEmpty {
                            Text(relation.label)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        } else {
                            Text("添加文字")
                                .font(.system(size: 10.5, weight: .medium))
                                .opacity(0.82)
                        }
                    }
                    .foregroundStyle(relation.color.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(canvasColor))
                    .overlay(
                        Capsule().strokeBorder(
                            isSelected ? MindMapCanvas.selectionSkyBlue : relation.color.color.opacity(0.88),
                            lineWidth: isSelected ? 1.8 : 1.2
                        )
                    )
                    .shadow(color: .black.opacity(isSelected ? 0.16 : 0.08), radius: isSelected ? 4 : 2, y: 1)
                }
                .buttonStyle(.plain)
                .scaleEffect(max(0.18, camera.scale))
                .position(midScreen)
            }

            if isSelected {
                controlPointHandle(
                    screenPoint: camera.stageToScreen(curveStage.c1),
                    isControl1: true
                )
                controlPointHandle(
                    screenPoint: camera.stageToScreen(curveStage.c2),
                    isControl1: false
                )
            }
        }
    }

    private func controlPointHandle(screenPoint: CGPoint, isControl1: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 13, height: 13)
                .overlay(
                    Circle()
                        .strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 2.6)
                )
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        }
        .frame(width: 30, height: 30)
        .contentShape(Circle())
        .help("拖拽自由调节连接线弧度（双击重置控制点）")
        .onTapGesture(count: 2) {
            var updated = relation
            if isControl1 {
                updated.control1DX = nil
                updated.control1DY = nil
            } else {
                updated.control2DX = nil
                updated.control2DY = nil
            }
            onCommit(updated)
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("mindMapViewportSpace"))
                .onChanged { value in
                    let stagePt = camera.screenToStage(value.location)
                    onLiveUpdate(updatedRelation(draggingTo: stagePt, isControl1: isControl1))
                }
                .onEnded { value in
                    let stagePt = camera.screenToStage(value.location)
                    onCommit(updatedRelation(draggingTo: stagePt, isControl1: isControl1))
                }
        )
        .position(screenPoint)
    }

    private func updatedRelation(draggingTo stagePt: CGPoint, isControl1: Bool) -> MindMapRelation {
        var updated = relation
        if updated.control1DX == nil || updated.control1DY == nil {
            updated.control1DX = Double(curveStage.c1.x - sourceStageRect.midX)
            updated.control1DY = Double(curveStage.c1.y - sourceStageRect.midY)
        }
        if updated.control2DX == nil || updated.control2DY == nil {
            updated.control2DX = Double(curveStage.c2.x - targetStageRect.midX)
            updated.control2DY = Double(curveStage.c2.y - targetStageRect.midY)
        }
        if isControl1 {
            updated.control1DX = Double(stagePt.x - sourceStageRect.midX)
            updated.control1DY = Double(stagePt.y - sourceStageRect.midY)
        } else {
            updated.control2DX = Double(stagePt.x - targetStageRect.midX)
            updated.control2DY = Double(stagePt.y - targetStageRect.midY)
        }
        return updated
    }

    private func commitLabel() {
        var updated = relation
        updated.label = draftLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        onCommit(updated)
    }
}

// MARK: - Interactive Node Width Drag Handle

private struct NodeWidthResizeHandle: View {
    let nodeID: RowID
    let currentWidth: CGFloat
    let hasCustomWidth: Bool
    let zoomScale: CGFloat
    let tint: Color
    let onLiveWidth: (CGFloat?) -> Void
    let onCommitWidth: (Int?) -> Void

    @State private var dragStartWidth: CGFloat?

    var body: some View {
        Capsule()
            .fill(Color.white)
            .frame(width: 7.5, height: 24)
            .overlay(Capsule().strokeBorder(tint, lineWidth: 1.9))
            .shadow(color: .black.opacity(0.16), radius: 2.5)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .help("左右拖拽调整节点宽度（双击恢复自动宽度）")
            .onTapGesture(count: 2) {
                dragStartWidth = nil
                onLiveWidth(nil)
                onCommitWidth(nil)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let base = dragStartWidth ?? currentWidth
                        if dragStartWidth == nil { dragStartWidth = currentWidth }
                        let delta = value.translation.width / max(zoomScale, 0.2)
                        let clamped = min(max(base + delta, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max))
                        onLiveWidth(clamped)
                    }
                    .onEnded { value in
                        let base = dragStartWidth ?? currentWidth
                        let delta = value.translation.width / max(zoomScale, 0.2)
                        let clamped = Int(min(max(base + delta, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)).rounded())
                        dragStartWidth = nil
                        onLiveWidth(nil)
                        onCommitWidth(clamped)
                    }
            )
    }
}

#if os(macOS)
private final class MacContextActionItem: NSMenuItem {
    private let callback: () -> Void

    init(title: String, action callback: @escaping () -> Void) {
        self.callback = callback
        super.init(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invoke(_ sender: Any?) {
        callback()
    }
}
#endif

// MARK: - Interactive Mind Map View (4-Pillar Scene Graph + Zero-Redraw Camera + 3 Floating Toolbars)

private enum CanvasTapTarget: Equatable {
    case node(RowID)
    case virtualRoot
    case relation(String)
    case group(String)
    case emptyCanvas
}

private struct InspectedNodeImage: Identifiable {
    let id = UUID()
    let nodeID: RowID
    let title: String
    let filename: String
    let width: CGFloat
}

struct MindMapView: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: DocumentStore

    private var camera: PinchPanCamera { store.mindMapCamera }
    private var sceneGraph: MindMapSceneGraph { store.mindMapSceneGraph }
    @State private var lastKnownViewportSize: CGSize = CGSize(width: 960, height: 640)
    @State private var asyncImageRevision: Int = 0
    @State private var inspectedImageTarget: InspectedNodeImage?
    @State private var showBacklinksPopover = false
    @State private var visualExportFormat: MindMapVisualExportFormat?
    @State private var activeStyleBrush: MindMapStyleBrush?
    @State private var isPresenting = false
    @State private var presentationIndex = 0
    @State private var isAnnotatingCanvas = false
    @State private var showBookmarksPopover = false
    @State private var bookmarkedNodeIDs: [RowID] = []
    @State private var pendingAnchorPin: (nodeID: RowID, oldScreenOrigin: CGPoint)? = nil
    @State private var springExpandCandidateID: RowID? = nil
    @State private var springExpandTask: Task<Void, Never>? = nil
    @State private var floatingTopics: [MindMapFloatingTopic] = []
    @State private var showTagFilterBar = false
    @State private var showMapReplaceRow = false
    @State private var mapReplaceText = ""
    @State private var activeTagFilter: String? = nil
    @State private var recallWeakOnly = false
    @State private var lastRevealedRecallNodeID: RowID? = nil

    @State private var selected: RowID?
    @State private var isRootSelected = false
    @State private var multiSelected: Set<RowID> = []
    @State private var editing: RowID?
    @State private var isEditingRootTitle = false
    @State private var noteEditing: RowID?
    @State private var inlineNoteDraft: String = ""
    @State private var inlineNoteSelection: NSRange? = nil
    @State private var showNoteWikiLinkPicker = false
    @State private var previewNoteNodeID: RowID?
    @State private var previewCardNodeID: RowID?
    @State private var editingTableNodeID: RowID?
    @State private var inlineTableRows: [[String]] = [["列 1", "列 2"], ["", ""]]
    @State private var inlineTableActiveCell: (row: Int, col: Int) = (0, 0)
    @State private var initialEditSeed: String?
    @State private var liveWidths: [RowID: CGFloat] = [:]

    // Two-stage 0ms tap / double-tap detector
    @State private var lastTapTarget: CanvasTapTarget?
    @State private var lastTapTimestamp: TimeInterval = 0

    // Cubic Bézier Relationship Arrows & Summary Group Selection
    @State private var arrowSourceID: RowID?
    @State private var arrowHoverStagePoint: CGPoint?
    @State private var selectedRelationID: String?
    @State private var editingRelationLabelID: String?
    @State private var liveRelationOverride: MindMapRelation?
    @State private var selectedGroupID: String?

    // Marquee Box-Select & Group Editor
    @State private var isBoxSelecting = false
    @State private var isDirectMarqueeDragging = false
    @State private var marqueeAdditiveBase: Set<RowID> = []
    @State private var marqueeStartStage: CGPoint?
    @State private var marqueeCurrentStage: CGPoint?
    @State private var editingGroupID: String?

    // Live Drag-to-Reparent State
    private enum MindMapDropIntent: Equatable {
        case before(RowID)
        case after(RowID)
        case child(RowID?)
    }

    @State private var draggedNodeID: RowID?
    @State private var dragCursorScreenPoint: CGPoint?
    @State private var dropTargetNodeID: RowID?
    @State private var dropIntent: MindMapDropIntent?

    // Node Image Attachment Picker & Binary Export
    @State private var imageTargetNodeID: RowID?
    @State private var isPickingImage = false
    @State private var exportDocument: BinaryExportDocument?
    @State private var exportContentType: UTType = .png
    @State private var exportFilename: String = "导图.png"
    @State private var isExporting = false
    @FocusState private var focused: Bool
    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.openURL) private var openURL

    private var resolvedPalette: MapPalette {
        store.mapTheme.palette.resolved(
            customBackgroundHex: store.mapBackgroundHex,
            rainbowScheme: store.mapRainbowScheme,
            branchColorMode: store.mapBranchColorMode
        )
    }

    private var isAnyInlineEditorActive: Bool {
        editing != nil || isEditingRootTitle || noteEditing != nil || editingTableNodeID != nil || editingRelationLabelID != nil || editingGroupID != nil
    }

    private func syncSceneLayout() -> MindMapLayout.Result {
        let measurer = MindMapMeasurer.shared
        let cascade = store.styleCascadeConfig
        let tree = store.tree
        let root = store.hoisted
        let title = rootTitle
        let useFastEstimate = tree.nodes.count > 240

        return sceneGraph.sync(
            tree: tree,
            root: root,
            rootTitle: title,
            cascade: cascade,
            groups: store.mapGroups,
            liveWidths: liveWidths,
            noteEditing: noteEditing,
            measureRoot: {
                let rootNode = root.flatMap { tree[$0] }
                let rootStyle = MapNodeStyle(
                    depth: 0,
                    node: rootNode,
                    structure: cascade.structure,
                    theme: cascade.theme,
                    nodeShape: cascade.nodeShape,
                    rainbowScheme: cascade.rainbowScheme,
                    branchColorMode: cascade.branchColorMode,
                    showNotes: cascade.showNotes,
                    compact: cascade.compact,
                    numberPrefix: nil,
                    overrideWidth: root.flatMap { liveWidths[$0] },
                    isEditingNote: root != nil && root == noteEditing
                )
                return measurer.size(title, style: rootStyle)
            },
            measureNode: { id, depth in
                let node = tree[id]
                let style = MapNodeStyle(
                    depth: depth,
                    node: node,
                    structure: cascade.structure,
                    theme: cascade.theme,
                    nodeShape: cascade.nodeShape,
                    rainbowScheme: cascade.rainbowScheme,
                    branchColorMode: cascade.branchColorMode,
                    showNotes: cascade.showNotes,
                    compact: cascade.compact,
                    numberPrefix: depth == 0 ? nil : tree.numberPrefix(for: id),
                    overrideWidth: liveWidths[id],
                    isEditingNote: id == noteEditing
                )
                let plain = MindMapCanvas.nodeLabel(id, in: tree)
                if let node {
                    return measurer.sizeForNode(node, plainLabel: plain, style: style, fastEstimate: useFastEstimate)
                }
                return measurer.size(plain, style: style)
            }
        )
    }

    var body: some View {
        makeBodyContent()
    }

    private func makeBodyContent() -> some View {
        let layout = syncSceneLayout()
        let activePalette = resolvedPalette
        let isDarkCanvas = activePalette.isDark
        let isMarqueeActive = isDirectMarqueeDragging || isBoxSelecting
        let liveMarqueeHits = isMarqueeActive
            ? marqueeAdditiveBase.union(marqueeSelectedNodes(in: layout, active: isMarqueeActive))
            : []
        let highlightedSet = isMarqueeActive ? liveMarqueeHits : multiSelected

        let effectiveRelations: [MindMapRelation] = if let override = liveRelationOverride {
            store.mapRelations.map { $0.id == override.id ? override : $0 }
        } else {
            store.mapRelations
        }
        let hoveredTargetID = arrowSourceID != nil
            ? hitNodeAtStage(arrowHoverStagePoint, in: layout, excluding: arrowSourceID)
            : nil

        let searchQueryTrimmed = store.mapSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchMatchesList = store.mapSearchMatches

        // Keep editing bar accessible even when editing node text/note (hidden only when locked)
        let showEditingBar = !store.isLocked
            && (selected != nil || isRootSelected || !multiSelected.isEmpty || isBoxSelecting || arrowSourceID != nil || editing != nil || noteEditing != nil)
        let safeBottomForPopovers: CGFloat = showEditingBar ? 132 : 56

        let tagFilteredMatches: Set<RowID> = {
            guard let tag = activeTagFilter, !tag.isEmpty else { return [] }
            var matched = Set<RowID>()
            for (nid, node) in store.tree.nodes {
                let tags = InlineRichText.extractHashtags(node.content + "\n" + (node.note ?? ""))
                if tags.contains(tag) { matched.insert(nid) }
            }
            return matched
        }()
        let isTagFilterActive = (activeTagFilter != nil) && !store.isSearchingMap

        let stageCanvas = MindMapCanvas(
            tree: store.tree,
            root: store.hoisted,
            rootTitle: rootTitle,
            structure: store.mapStructure,
            theme: store.mapTheme,
            nodeShape: store.mapNodeShape,
            edgeStyle: store.mapEdge,
            lineFinish: store.mapLineFinish,
            rainbowScheme: store.mapRainbowScheme,
            branchColorMode: store.mapBranchColorMode,
            layoutMode: store.mapLayoutMode,
            customBackgroundHex: store.mapBackgroundHex,
            showNotes: store.mapShowNotes,
            uniformWidth: store.mapUniformWidth,
            compact: store.mapCompact,
            relations: effectiveRelations,
            groups: store.mapGroups,
            liveWidths: liveWidths,
            mastery: store.mastery,
            heatmap: store.heatmap,
            showGrid: false,
            selected: nil,
            isRootSelected: false,
            highlight: [],
            isSearchActive: (store.isSearchingMap && !searchQueryTrimmed.isEmpty) || isTagFilterActive,
            searchMatches: isTagFilterActive ? tagFilteredMatches : Set(searchMatchesList),
            activeSearchMatch: store.currentSearchMatchID,
            isRecallMode: store.isRecallMode,
            recallWeakOnly: recallWeakOnly,
            revealedRecallNodes: store.revealedRecallNodes,
            editing: nil,
            isEditingRootTitle: false,
            noteEditing: nil,
            selectedRelationID: selectedRelationID,
            editingRelationLabelID: editingRelationLabelID,
            arrowSourceID: arrowSourceID,
            arrowHoverPoint: arrowHoverStagePoint,
            hoveredArrowTargetID: hoveredTargetID,
            dropTargetNodeID: dropTargetNodeID,
            isInteractingWithCamera: camera.isGestureActive,
            precomputedLayout: layout,
            drawsBackground: false,
            canvasMargin: .zero,
            onImageDecoded: {
                asyncImageRevision &+= 1
            }
        )

        let visualStamp = computeVisualStamp(
            hoveredTargetID: hoveredTargetID,
            searchQueryTrimmed: searchQueryTrimmed
        )

        let baseViewport = GeometryReader { geo in
            let vpSize = CGSize(width: max(1, geo.size.width), height: max(1, geo.size.height))
            viewportWithHUDAndObservers(
                layout: layout,
                stageCanvas: stageCanvas,
                effectiveRelations: effectiveRelations,
                activePalette: activePalette,
                highlightedSet: highlightedSet,
                isMarqueeActive: isMarqueeActive,
                visualStamp: visualStamp,
                searchMatchesList: searchMatchesList,
                showEditingBar: showEditingBar,
                safeBottomForPopovers: safeBottomForPopovers,
                vpSize: vpSize
            )
        }

        return applyOuterDocumentModifiers(to: baseViewport, layout: layout, isDarkCanvas: isDarkCanvas)
    }

    private func computeVisualStamp(
        hoveredTargetID: RowID?,
        searchQueryTrimmed: String
    ) -> Int {
        var visualHasher = Hasher()
        visualHasher.combine(sceneGraph.layoutGeneration)
        visualHasher.combine(sceneGraph.paintGeneration)
        visualHasher.combine(asyncImageRevision)
        visualHasher.combine(selectedRelationID)
        visualHasher.combine(liveRelationOverride)
        visualHasher.combine(arrowSourceID)
        visualHasher.combine(arrowHoverStagePoint.map { Int($0.x.rounded()) })
        visualHasher.combine(arrowHoverStagePoint.map { Int($0.y.rounded()) })
        visualHasher.combine(hoveredTargetID)
        visualHasher.combine(dropTargetNodeID)
        visualHasher.combine(store.heatmap)
        visualHasher.combine(store.mastery.count)
        visualHasher.combine(app.preferences.showCanvasGrid)
        visualHasher.combine(store.isSearchingMap)
        visualHasher.combine(searchQueryTrimmed)
        visualHasher.combine(store.currentSearchMatchID)
        visualHasher.combine(store.isRecallMode)
        visualHasher.combine(recallWeakOnly)
        visualHasher.combine(activeTagFilter)
        visualHasher.combine(store.revealedRecallNodes)
        visualHasher.combine(store.mapRelations)
        visualHasher.combine(store.mapGroups)
        return visualHasher.finalize()
    }

    private func resolveActiveSnapshot(for vpSize: CGSize) -> GestureFrameSnapshot {
        if let snap = camera.snapshot,
           snap.NumericMatches(
               camera: camera,
               viewportSize: vpSize,
               layoutGeneration: sceneGraph.layoutGeneration,
               paintGeneration: sceneGraph.paintGeneration
           ) {
            return snap
        }
        return GestureFrameSnapshot(
            scale: camera.scale,
            tx: camera.tx,
            ty: camera.ty,
            viewportSize: CGSize(width: round(vpSize.width), height: round(vpSize.height)),
            overscan: PinchPanCamera.computeOverscan(for: vpSize, isGestureActive: camera.isGestureActive),
            layoutGeneration: sceneGraph.layoutGeneration,
            paintGeneration: sceneGraph.paintGeneration
        )
    }

    private func viewportStageStack(
        layout: MindMapLayout.Result,
        stageCanvas: MindMapCanvas,
        effectiveRelations: [MindMapRelation],
        activePalette: MapPalette,
        highlightedSet: Set<RowID>,
        isMarqueeActive: Bool,
        visualStamp: Int,
        safeBottomForPopovers: CGFloat,
        vpSize: CGSize,
        activeSnapshot: GestureFrameSnapshot,
        visibleStage: CGRect
    ) -> some View {
        let gpuDelta = camera.deltaTransform(for: activeSnapshot)
        let isDarkCanvas = activePalette.isDark

        return ZStack(alignment: .topLeading) {
            activePalette.canvas
                .ignoresSafeArea()

            EquatableMindMapSnapshotSurface(
                snapshot: activeSnapshot,
                renderVisualStamp: visualStamp,
                stageCanvas: stageCanvas,
                layout: layout
            )
            .equatable()
            .drawingGroup(opaque: false)
            .transformEffect(gpuDelta)
            .frame(width: vpSize.width, height: vpSize.height, alignment: .topLeading)
            .transaction { $0.animation = nil }
            .allowsHitTesting(false)

            // Zero-re-rasterization 120Hz selection ring overlay: tapping or entering inline edit
            // never invalidates the Metal-backed base map raster surface above.
            if selected != nil || isRootSelected || !highlightedSet.isEmpty {
                selectionRingScreenOverlay(
                    layout: layout,
                    stageCanvas: stageCanvas,
                    highlightedSet: highlightedSet,
                    vpSize: vpSize
                )
                .allowsHitTesting(false)
            }

            directGestureSurface(
                layout: layout,
                relations: effectiveRelations,
                viewportSize: vpSize
            )
            .frame(width: vpSize.width, height: vpSize.height)

            if !camera.isGestureActive || isAnyInlineEditorActive {
                screenSpaceCanvasAttachments(
                    layout: layout,
                    stageCanvas: stageCanvas,
                    relations: effectiveRelations,
                    visibleStage: visibleStage,
                    activePalette: activePalette
                )
            }

            marqueeAndDragGhostLayer(isMarqueeActive: isMarqueeActive, layout: layout)

            if isAnnotatingCanvas {
                MindMapFreehandAnnotationLayer(
                    documentID: store.documentID,
                    isDrawingEnabled: isAnnotatingCanvas
                )
                .frame(width: vpSize.width, height: vpSize.height)
            }

            if camera.isGestureActive {
                hudScrollIndicators(layoutBounds: layout.bounds, visibleStage: visibleStage, viewportSize: vpSize, isDark: isDarkCanvas)
                    .allowsHitTesting(false)
            } else {
                contextualFloatingPopovers(
                    layout: layout,
                    relations: effectiveRelations,
                    viewportSize: vpSize,
                    safeBottom: safeBottomForPopovers,
                    isDarkCanvas: isDarkCanvas
                )
            }

            if !floatingTopics.isEmpty {
                FloatingTopicsCanvasLayer(
                    topics: $floatingTopics,
                    documentID: store.documentID,
                    cameraScale: camera.scale,
                    stageToScreen: { camera.stageToScreen($0) },
                    isLocked: store.isLocked,
                    isDarkCanvas: isDarkCanvas
                )
                .frame(width: vpSize.width, height: vpSize.height)
            }

            if showTagFilterBar {
                let allTags: [String] = {
                    var set = Set<String>()
                    for node in store.tree.nodes.values {
                        for t in InlineRichText.extractHashtags(node.content + "\n" + (node.note ?? "")) {
                            set.insert(t)
                        }
                    }
                    return set.sorted()
                }()
                VStack {
                    MindMapTagFilterBar(
                        availableTags: allTags,
                        activeTag: $activeTagFilter,
                        hasSelectedNode: selected != nil && !store.isLocked,
                        onQuickAppendTag: { tag in
                            if let sel = selected, let node = store.tree[sel] {
                                let suffix = " #\(tag)"
                                if !node.content.contains("#\(tag)") {
                                    store.setContent(sel, node.content + suffix)
                                    activeTagFilter = tag
                                }
                            }
                        },
                        onClose: {
                            showTagFilterBar = false
                            activeTagFilter = nil
                        }
                    )
                    .padding(.top, app.openDocumentTabIDs.count > 1 ? 56 : 14)
                    Spacer()
                }
                .frame(width: vpSize.width, height: vpSize.height)
            }

            if store.isRecallMode,
               let revealedID = lastRevealedRecallNodeID,
               store.revealedRecallNodes.contains(revealedID),
               let revFrame = layout.frames[revealedID] {
                let sRect = camera.stageToScreen(revFrame.rect)
                MindMapRecallInlineGradePill { rating in
                    gradeRecallNodeInline(revealedID, rating: rating)
                }
                .position(
                    x: min(max(sRect.midX, 92), max(92, vpSize.width - 92)),
                    y: min(sRect.maxY + 24, max(44, vpSize.height - safeBottomForPopovers - 28))
                )
            }

            if isPresenting {
                let ordered = store.tree.visibleRows(hoisted: store.hoisted).map(\.id)
                let curID = ordered.indices.contains(presentationIndex) ? ordered[presentationIndex] : ordered.first
                let curTitle = curID.map { MindMapCanvas.nodeLabel($0, in: store.tree) } ?? rootTitle
                let curNote = curID.flatMap { store.tree[$0]?.note }
                VStack {
                    Spacer()
                    MindMapPresentationBar(
                        orderedNodeIDs: ordered,
                        currentIndex: $presentationIndex,
                        currentTitle: curTitle,
                        currentNote: curNote,
                        onFocusIndex: { idx in
                            guard ordered.indices.contains(idx) else { return }
                            let target = ordered[idx]
                            selectNodeInstant(target)
                            scrollNodeIntoComfortZone(target, in: layout, viewportSize: vpSize, centerAlways: true)
                        },
                        onExit: { isPresenting = false }
                    )
                    .padding(.bottom, 76)
                }
                .frame(width: vpSize.width, height: vpSize.height)
            }
        }
        .frame(width: vpSize.width, height: vpSize.height, alignment: .topLeading)
        .clipped()
        .coordinateSpace(name: "mindMapViewportSpace")
    }

    @ViewBuilder
    private func marqueeAndDragGhostLayer(isMarqueeActive: Bool, layout: MindMapLayout.Result) -> some View {
        if isMarqueeActive, let stageRect = marqueeStageRect {
            let screenRect = camera.stageToScreen(stageRect)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(MindMapCanvas.selectionSkyBlue.opacity(0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 1.5)
                )
                .frame(width: max(1, screenRect.width), height: max(1, screenRect.height))
                .position(x: screenRect.midX, y: screenRect.midY)
                .allowsHitTesting(false)
        }

        if let dragID = draggedNodeID, let cursorPt = dragCursorScreenPoint {
            // Live drop-zone indicator (horizontal sibling insertion line OR parent child attachment preview)
            if let intent = dropIntent {
                switch intent {
                case .before(let tid):
                    if let targetFrame = layout.frames[tid] {
                        let sr = camera.stageToScreen(targetFrame.rect)
                        let lineY = sr.minY - max(4, 6 * camera.scale)
                        let lineW = max(sr.width, 92)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(MindMapCanvas.selectionSkyBlue)
                                .frame(width: lineW, height: 3.5)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 2.4))
                                .offset(x: -4)
                        }
                        .position(x: sr.minX + lineW * 0.5, y: lineY)
                        .allowsHitTesting(false)
                    }
                case .after(let tid):
                    if let targetFrame = layout.frames[tid] {
                        let sr = camera.stageToScreen(targetFrame.rect)
                        let lineY = sr.maxY + max(4, 6 * camera.scale)
                        let lineW = max(sr.width, 92)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(MindMapCanvas.selectionSkyBlue)
                                .frame(width: lineW, height: 3.5)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 2.4))
                                .offset(x: -4)
                        }
                        .position(x: sr.minX + lineW * 0.5, y: lineY)
                        .allowsHitTesting(false)
                    }
                case .child(let tid):
                    if let targetFrame = layout.frames[tid] {
                        let sr = camera.stageToScreen(targetFrame.rect)
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(MindMapCanvas.selectionSkyBlue.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 2.2)
                            )
                            .frame(width: sr.width + 8, height: sr.height + 8)
                            .position(x: sr.midX, y: sr.midY)
                            .allowsHitTesting(false)

                        Path { p in
                            let anchor = CGPoint(x: sr.maxX, y: sr.midY)
                            p.move(to: anchor)
                            let midX = (anchor.x + cursorPt.x) * 0.5
                            p.addCurve(
                                to: CGPoint(x: cursorPt.x, y: cursorPt.y - 20),
                                control1: CGPoint(x: midX, y: anchor.y),
                                control2: CGPoint(x: midX, y: cursorPt.y - 20)
                            )
                        }
                        .stroke(
                            MindMapCanvas.selectionSkyBlue,
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 4])
                        )
                        .allowsHitTesting(false)
                    }
                }
            }

            let actionHint: String = {
                switch dropIntent {
                case .before: return "插入上方"
                case .after: return "插入下方"
                case .child: return "设为子级"
                case nil: return "拖动排序"
                }
            }()

            HStack(spacing: 6) {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 10.5, weight: .bold))
                Text(MindMapCanvas.nodeLabel(dragID, in: store.tree))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .frame(maxWidth: 160, alignment: .leading)
                Text(actionHint)
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.22), in: Capsule())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(MindMapCanvas.selectionSkyBlue))
            .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
            .position(x: cursorPt.x, y: cursorPt.y - 24)
            .allowsHitTesting(false)
        }
    }

    private func selectionRingScreenOverlay(
        layout: MindMapLayout.Result,
        stageCanvas: MindMapCanvas,
        highlightedSet: Set<RowID>,
        vpSize: CGSize
    ) -> some View {
        let primaryID: RowID? = multiSelected.count > 1 ? nil : selected
        let rootSelected: Bool = isRootSelected && multiSelected.isEmpty && selected == nil
        let s = camera.scale
        let strokeColor = MindMapCanvas.selectionSkyBlue
        let ringWidth = max(1.8, 2.2 * s)
        let inset = -3.0 * s

        return Canvas { ctx, _ in
            if rootSelected, let f = layout.frames[nil] {
                let r = camera.stageToScreen(f.rect)
                let style = stageCanvas.style(for: nil, depth: f.depth)
                let cr = (style.fullCapsule ? min(f.rect.height * 0.5, 42) : style.cornerRadius) * s
                let ring = Path(roundedRect: r.insetBy(dx: inset, dy: inset), cornerRadius: cr + 3 * s)
                ctx.stroke(ring, with: .color(strokeColor), lineWidth: ringWidth)
            }

            if let primaryID, let f = layout.frames[primaryID] {
                let r = camera.stageToScreen(f.rect)
                let style = stageCanvas.style(for: primaryID, depth: f.depth)
                let cr = (style.fullCapsule ? min(f.rect.height * 0.5, 42) : style.cornerRadius) * s
                let ring = Path(roundedRect: r.insetBy(dx: inset, dy: inset), cornerRadius: cr + 3 * s)
                ctx.stroke(ring, with: .color(strokeColor), lineWidth: ringWidth)
            }

            if !highlightedSet.isEmpty {
                for id in highlightedSet where id != primaryID {
                    guard let f = layout.frames[id] else { continue }
                    let r = camera.stageToScreen(f.rect)
                    let style = stageCanvas.style(for: id, depth: f.depth)
                    let cr = (style.fullCapsule ? min(f.rect.height * 0.5, 42) : style.cornerRadius) * s
                    let ring = Path(roundedRect: r.insetBy(dx: inset, dy: inset), cornerRadius: cr + 3 * s)
                    ctx.fill(ring, with: .color(strokeColor.opacity(0.08)))
                    ctx.stroke(ring, with: .color(strokeColor), lineWidth: ringWidth)
                }
            }
        }
        .frame(width: vpSize.width, height: vpSize.height, alignment: .topLeading)
        .transaction { $0.animation = nil }
    }

    private func viewportWithHUDAndObservers(
        layout: MindMapLayout.Result,
        stageCanvas: MindMapCanvas,
        effectiveRelations: [MindMapRelation],
        activePalette: MapPalette,
        highlightedSet: Set<RowID>,
        isMarqueeActive: Bool,
        visualStamp: Int,
        searchMatchesList: [RowID],
        showEditingBar: Bool,
        safeBottomForPopovers: CGFloat,
        vpSize: CGSize
    ) -> some View {
        let activeSnapshot = resolveActiveSnapshot(for: vpSize)
        let visibleStage = camera.visibleStageRect(viewportSize: vpSize)
        let isDarkCanvas = activePalette.isDark

        let withHUD = viewportStageStack(
            layout: layout,
            stageCanvas: stageCanvas,
            effectiveRelations: effectiveRelations,
            activePalette: activePalette,
            highlightedSet: highlightedSet,
            isMarqueeActive: isMarqueeActive,
            visualStamp: visualStamp,
            safeBottomForPopovers: safeBottomForPopovers,
            vpSize: vpSize,
            activeSnapshot: activeSnapshot,
            visibleStage: visibleStage
        )
        .overlay(alignment: .top) {
            topModeBannerOverlay(searchMatchesList: searchMatchesList, isDarkCanvas: isDarkCanvas)
        }
        .overlay(alignment: .bottomTrailing) {
            bottomTrailingControlOverlay(
                layout: layout,
                visibleStage: visibleStage,
                viewportSize: vpSize,
                isDarkCanvas: isDarkCanvas,
                showEditingBar: showEditingBar
            )
        }
        .overlay(alignment: .bottom) {
            bottomDockOverlay(isDarkCanvas: isDarkCanvas, showEditingBar: showEditingBar)
        }

        let withFocusObservers = applyViewportAndFocusObservers(
            to: withHUD,
            layout: layout,
            visualStamp: visualStamp,
            vpSize: vpSize
        )
        return applyViewportCommandObservers(to: withFocusObservers, layout: layout, vpSize: vpSize)
    }

    private func applyViewportAndFocusObservers<Content: View>(
        to content: Content,
        layout: MindMapLayout.Result,
        visualStamp: Int,
        vpSize: CGSize
    ) -> some View {
        content
            .onAppear {
                handleViewportAppear(layout: layout, vpSize: vpSize)
            }
            .onChange(of: vpSize) { oldVP, newVP in
                handleViewportResize(oldVP: oldVP, newVP: newVP, layout: layout)
            }
            .onChange(of: visualStamp) { _, _ in
                _ = camera.ensureValidSnapshot(
                    viewportSize: vpSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            }
            .onChange(of: store.focusRequest) { _, req in
                handleFocusRequest(req, layout: layout, vpSize: vpSize)
            }
            .onChange(of: store.focusedNodeID) { _, id in
                guard store.viewMode == .split, let id, id != selected else { return }
                isRootSelected = false
                selectedGroupID = nil
                selected = id
                camera.armPopoverFilter()
                scrollNodeIntoComfortZone(id, in: layout, viewportSize: vpSize, centerAlways: false)
            }
            .onChange(of: store.scrollToNodeToken) { _, id in
                guard let id else { return }
                isRootSelected = false
                selectedRelationID = nil
                selectedGroupID = nil
                multiSelected.removeAll()
                selected = id
                camera.armPopoverFilter()
                scrollNodeIntoComfortZone(id, in: layout, viewportSize: vpSize, centerAlways: true)
            }
    }

    private func applyViewportCommandObservers<Content: View>(
        to content: Content,
        layout: MindMapLayout.Result,
        vpSize: CGSize
    ) -> some View {
        content
            .onChange(of: store.isSearchingMap) { _, active in
                if active {
                    focused = false
                    DispatchQueue.main.async {
                        isSearchFieldFocused = true
                    }
                } else if !isAnyInlineEditorActive {
                    focused = true
                }
            }
            .onChange(of: store.mapStructure) { _, _ in
                centerRootNode(in: syncSceneLayout(), viewportSize: vpSize)
            }
            .onChange(of: store.centerRootToken) { _, _ in
                centerRootNode(in: layout, viewportSize: vpSize)
            }
            .onChange(of: store.fitViewportToken) { _, _ in
                fitToViewport(viewportSize: vpSize, layoutBounds: layout.bounds)
            }
            .onChange(of: store.zoomTrigger) { _, _ in
                let centerAnchor = CGPoint(x: vpSize.width * 0.5, y: vpSize.height * 0.5)
                if store.zoomByToken <= 0 {
                    resetZoom(anchorInViewport: centerAnchor, viewportSize: vpSize)
                } else {
                    applyButtonFocalZoom(factor: store.zoomByToken, anchorInViewport: centerAnchor, viewportSize: vpSize)
                }
            }
            .onChange(of: store.exportPNGToken) { _, _ in
                exportPNG(layout: layout)
            }
            .onChange(of: store.exportPDFToken) { _, _ in
                exportPDF(layout: layout)
            }
            .onChange(of: store.sharePNGToken) { _, _ in
                sharePNG(layout: layout)
            }
            .onChange(of: sceneGraph.layoutGeneration) { _, _ in
                if let pin = pendingAnchorPin, let newRect = layout.frames[pin.nodeID]?.rect {
                    let newScreen = camera.stageToScreen(newRect.origin)
                    camera.tx += pin.oldScreenOrigin.x - newScreen.x
                    camera.ty += pin.oldScreenOrigin.y - newScreen.y
                    pendingAnchorPin = nil
                }
            }
            .onAppear {
                floatingTopics = FloatingTopicStore.load(documentID: store.documentID)
            }
            .onChange(of: store.documentID) { _, newDocID in
                floatingTopics = FloatingTopicStore.load(documentID: newDocID)
                activeTagFilter = nil
                lastRevealedRecallNodeID = nil
            }
    }

    private func applyOuterDocumentModifiers<Content: View>(
        to content: Content,
        layout: MindMapLayout.Result,
        isDarkCanvas: Bool
    ) -> some View {
        content
            .fileImporter(
                isPresented: $isPickingImage,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false,
                onCompletion: handleImageImporterResult
            )
            .sheet(isPresented: $showNoteWikiLinkPicker) {
                if let database = app.database {
                    WikiLinkPickerSheet(database: database, excludeNodeID: noteEditing) { candidate in
                        let token = InlineRichText.makeWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                        if let r = inlineNoteSelection,
                           r.location >= 0,
                           r.location + r.length <= (inlineNoteDraft as NSString).length {
                            inlineNoteDraft = (inlineNoteDraft as NSString).replacingCharacters(in: r, with: token)
                        } else {
                            inlineNoteDraft += (inlineNoteDraft.isEmpty || inlineNoteDraft.hasSuffix(" ") ? "" : " ") + token
                        }
                    }
                }
            }
            .sheet(item: $inspectedImageTarget) { target in
                NodeImageInspectorSheet(
                    nodeID: target.nodeID,
                    nodeTitle: target.title,
                    imageFilename: target.filename,
                    initialNodeWidth: target.width,
                    onApplyNodeWidth: { newW in
                        store.setCustomWidth(Int(newW.rounded()), ids: [target.nodeID])
                    },
                    onCreateOcclusionCard: { occPayload in
                        let cardPayload = StandaloneCardPayload(
                            kind: .imageOcclusion,
                            prompt: target.title.isEmpty ? "导图图片遮挡" : target.title,
                            occlusion: occPayload
                        )
                        do {
                            let docTitle = store.document?.title ?? ""
                            let res = try app.outline.createStandaloneCard(
                                deckID: nil,
                                newDeckTitle: docTitle.isEmpty ? "导图遮挡卡" : "\(docTitle) · 遮挡卡",
                                folderID: store.document?.folderID,
                                payload: cardPayload
                            )
                            app.info("已生成图片遮挡卡至「\(res.deck.title)」")
                        } catch {
                            app.show(error)
                        }
                    }
                )
            }
            .sheet(item: $visualExportFormat) { fmt in
                let selTitle = selected.map { MindMapCanvas.nodeLabel($0, in: store.tree) }
                MindMapVisualExportSheet(
                    initialFormat: fmt,
                    selectedBranchTitle: selTitle
                ) { cfg in
                    executeVisualExport(cfg, fullLayout: layout)
                }
            }
            .background(resolvedPalette.canvas.ignoresSafeArea())
            .environment(\.colorScheme, isDarkCanvas ? .dark : .light)
            .focusable(store.viewMode != .outline && !isAnyInlineEditorActive && !store.isSearchingMap)
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat]) { press in
                guard store.viewMode != .outline else { return .ignored }
                return handleKey(press, layout: layout)
            }
            .onChange(of: store.viewMode) { _, mode in
                if mode == .outline {
                    focused = false
                } else if !isAnyInlineEditorActive && !store.isSearchingMap {
                    if let fid = store.focusedNodeID, store.tree[fid] != nil {
                        selected = fid
                    }
                    focused = true
                }
            }
            .onAppear {
                if store.viewMode != .outline && !isAnyInlineEditorActive && !store.isSearchingMap {
                    focused = true
                }
            }
            .fileExporter(
                isPresented: $isExporting,
                document: exportDocument,
                contentType: exportContentType,
                defaultFilename: exportFilename
            ) { result in
                if case .failure(let error) = result { store.reportError(error) }
            }
    }

    private func handleViewportAppear(layout: MindMapLayout.Result, vpSize: CGSize) {
        lastKnownViewportSize = vpSize
        if !store.hasInitialMindMapFrame && vpSize.width > 40 && vpSize.height > 40 {
            let savedScale = PinchPanCamera.clampScale(store.mapZoomScale)
            camera.scale = savedScale
            store.hasInitialMindMapFrame = true
            frameInitialViewport(layout: layout, viewportSize: vpSize)
        } else {
            _ = camera.ensureValidSnapshot(
                viewportSize: vpSize,
                layoutGeneration: sceneGraph.layoutGeneration,
                paintGeneration: sceneGraph.paintGeneration
            )
        }
    }

    private func handleViewportResize(oldVP: CGSize, newVP: CGSize, layout: MindMapLayout.Result) {
        guard newVP.width > 40, newVP.height > 40 else { return }
        lastKnownViewportSize = newVP
        if !store.hasInitialMindMapFrame {
            store.hasInitialMindMapFrame = true
            frameInitialViewport(layout: layout, viewportSize: newVP)
        } else {
            camera.tx += (newVP.width - oldVP.width) * 0.5
            camera.ty += (newVP.height - oldVP.height) * 0.5
            camera.performCrispSettle(
                viewportSize: newVP,
                layoutGeneration: sceneGraph.layoutGeneration,
                paintGeneration: sceneGraph.paintGeneration
            )
        }
    }

    private func handleFocusRequest(_ req: FocusRequest?, layout: MindMapLayout.Result, vpSize: CGSize) {
        guard let req else { return }
        isRootSelected = false
        isEditingRootTitle = false
        selectedRelationID = nil
        editingRelationLabelID = nil
        selectedGroupID = nil
        multiSelected.removeAll()
        selected = req.nodeID
        camera.armPopoverFilter()
        if store.viewMode == .mindMap {
            if req.editNote {
                beginInlineNoteEditing(req.nodeID)
            } else {
                beginEditing(req.nodeID)
            }
        }
        scrollNodeIntoComfortZone(req.nodeID, in: layout, viewportSize: vpSize, centerAlways: true)
    }

    private func handleImageImporterResult(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first, let targetID = imageTargetNodeID ?? selected else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                store.attachImageData(data, preferredExtension: url.pathExtension, to: targetID)
            } catch {
                store.reportError(error)
            }
        case .failure(let error):
            store.reportError(error)
        }
    }

    // MARK: - Direct Native Gesture Surface Wiring

    @ViewBuilder
    private func directGestureSurface(
        layout: MindMapLayout.Result,
        relations: [MindMapRelation],
        viewportSize: CGSize
    ) -> some View {
        #if os(macOS)
        MacDirectCanvasGestureSurface(
            isActive: store.viewMode != .outline,
            isEditingText: isAnyInlineEditorActive || store.isSearchingMap,
            isLinkingArrow: arrowSourceID != nil,
            isBoxSelectingMode: isBoxSelecting,
            hitTestableNodeAtScreen: { screenPt in
                let stagePt = camera.screenToStage(screenPt)
                return hitReparentableNodeAtStage(stagePt, in: layout)
            },
            canStartMarqueeAtScreen: { screenPt in
                let stagePt = camera.screenToStage(screenPt)
                return canStartDirectMarquee(at: stagePt, in: layout, relations: relations)
            },
            onTapScreen: { screenPt, modifiers in
                let stagePt = camera.screenToStage(screenPt)
                let isMultiMod = !modifiers.intersection([.command, .shift]).isEmpty
                handleCanvasSpatialTap(at: stagePt, in: layout, relations: relations, isMultiSelectModifier: isMultiMod)
            },
            onRightClickNode: { nodeID, screenPt in
                presentMacNodeContextMenu(for: nodeID, at: screenPt)
            },
            onPanDelta: { dx, dy in
                camera.applyPan(dx: dx, dy: dy)
                _ = camera.ensureValidSnapshot(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onFocalZoomFactor: { factor, anchor in
                camera.zoomBy(factor: factor, anchorInViewport: anchor)
                store.mapZoomScale = camera.scale
                _ = camera.ensureValidSnapshot(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onGestureBegan: {
                camera.beginInteractiveGesture(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onGestureEnded: {
                store.mapZoomScale = camera.scale
                camera.endInteractiveGesture(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onMarqueeChangedScreen: { originScreen, curScreen, additive in
                beginOrUpdateMarquee(
                    originStage: camera.screenToStage(originScreen),
                    currentStage: camera.screenToStage(curScreen),
                    additive: additive
                )
            },
            onMarqueeEndedScreen: { originScreen, curScreen, additive in
                finishMarquee(
                    originStage: camera.screenToStage(originScreen),
                    currentStage: camera.screenToStage(curScreen),
                    in: layout,
                    additive: additive
                )
            },
            onNodeDragChangedScreen: { nodeID, curScreen in
                updateNodeReparentDrag(nodeID: nodeID, screenPoint: curScreen, in: layout)
            },
            onNodeDragEndedScreen: { nodeID, curScreen in
                commitNodeReparentDrag(nodeID: nodeID, screenPoint: curScreen, in: layout)
            },
            onArrowHoverScreen: { curScreen in
                arrowHoverStagePoint = camera.screenToStage(curScreen)
            },
            onDeleteKeyPressed: {
                handleDeleteSelection()
            }
        )
        #else
        IOSDirectCanvasGestureSurface(
            isActive: store.viewMode != .outline,
            isLinkingArrow: arrowSourceID != nil,
            isBoxSelectingMode: isBoxSelecting,
            hitTestableNodeAtScreen: { screenPt in
                let stagePt = camera.screenToStage(screenPt)
                return hitReparentableNodeAtStage(stagePt, in: layout)
            },
            onTapScreen: { screenPt in
                let stagePt = camera.screenToStage(screenPt)
                handleCanvasSpatialTap(at: stagePt, in: layout, relations: relations, isMultiSelectModifier: false)
            },
            onPanDelta: { dx, dy in
                camera.applyPan(dx: dx, dy: dy)
                _ = camera.ensureValidSnapshot(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onSimultaneousPinchAndPan: { factor, prevCentroid, curCentroid in
                camera.applySimultaneousPinchAndPan(
                    scaleFactor: factor,
                    previousCentroid: prevCentroid,
                    currentCentroid: curCentroid
                )
                store.mapZoomScale = camera.scale
                _ = camera.ensureValidSnapshot(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onGestureBegan: {
                camera.beginInteractiveGesture(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onGestureEnded: {
                store.mapZoomScale = camera.scale
                camera.endInteractiveGesture(
                    viewportSize: viewportSize,
                    layoutGeneration: sceneGraph.layoutGeneration,
                    paintGeneration: sceneGraph.paintGeneration
                )
            },
            onMarqueeChangedScreen: { originScreen, curScreen in
                beginOrUpdateMarquee(
                    originStage: camera.screenToStage(originScreen),
                    currentStage: camera.screenToStage(curScreen),
                    additive: false
                )
            },
            onMarqueeEndedScreen: { originScreen, curScreen in
                isBoxSelecting = false
                finishMarquee(
                    originStage: camera.screenToStage(originScreen),
                    currentStage: camera.screenToStage(curScreen),
                    in: layout,
                    additive: false
                )
            },
            onArrowDragChangedScreen: { curScreen in
                arrowHoverStagePoint = camera.screenToStage(curScreen)
            },
            onArrowDragEndedScreen: { curScreen in
                let endStage = camera.screenToStage(curScreen)
                if let source = arrowSourceID,
                   let targetID = hitNodeAtStage(endStage, in: layout, excluding: source) {
                    completeArrowLink(from: source, to: targetID)
                } else {
                    arrowHoverStagePoint = nil
                }
            },
            onNodeDragChangedScreen: { nodeID, curScreen in
                if draggedNodeID == nil {
                    Haptics.selection(enabled: app.preferences.enableHaptics)
                }
                updateNodeReparentDrag(nodeID: nodeID, screenPoint: curScreen, in: layout)
            },
            onNodeDragEndedScreen: { nodeID, curScreen in
                commitNodeReparentDrag(nodeID: nodeID, screenPoint: curScreen, in: layout)
            }
        )
        #endif
    }

    // MARK: - Screen-Space Canvas Attachments & 3 Contextual Floating Toolbars

    @ViewBuilder
    private func screenSpaceCanvasAttachments(
        layout: MindMapLayout.Result,
        stageCanvas: MindMapCanvas,
        relations: [MindMapRelation],
        visibleStage: CGRect,
        activePalette: MapPalette
    ) -> some View {
        let s = camera.scale
        let cullStage = visibleStage.insetBy(dx: -160, dy: -160)

        // 1. Summary & Boundary Interactive Hit-Targets (visuals are baked into 120Hz GPU Canvas snapshot!)
        ForEach(store.mapGroups) { group in
            if let box = MindMapCanvas.groupBoundingRect(group, tree: store.tree, result: layout, margin: .zero),
               box.insetBy(dx: -180, dy: -60).intersects(cullStage) {
                let isLeft = MindMapCanvas.groupIsLeftBranch(group, result: layout)
                let isSummary = group.kind == .summary
                let isGroupSelected = (selectedGroupID == group.id)

                if isSummary {
                    if isGroupSelected {
                        let screenBox = camera.stageToScreen(box)
                        RoundedRectangle(cornerRadius: max(4, 6 * s), style: .continuous)
                            .strokeBorder(Color(hex: 0x5B6BF0).opacity(0.85), lineWidth: 1.5)
                            .frame(width: max(8, screenBox.width), height: max(8, screenBox.height))
                            .position(x: screenBox.midX, y: screenBox.midY)
                            .allowsHitTesting(false)
                    }

                    let tipStageX: CGFloat = isLeft ? (box.minX - 15) : (box.maxX + 15)
                    let displayText = group.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let estW = max(56, min(180, CGFloat((displayText.isEmpty ? 2 : displayText.count)) * 12 + 24))
                    let centerStageX = isLeft ? (tipStageX - 8 - estW * 0.5) : (tipStageX + 8 + estW * 0.5)
                    let screenCenter = camera.stageToScreen(CGPoint(x: centerStageX, y: box.midY))

                    Color.clear
                        .frame(width: max(48, estW * s), height: max(30, 34 * s))
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .position(screenCenter)
                        .onTapGesture(count: 2) {
                            guard !store.isLocked else { return }
                            selectGroup(group)
                            editingGroupID = group.id
                            focused = false
                        }
                        .onTapGesture {
                            selectGroup(group)
                        }
                } else {
                    let title = group.title.isEmpty ? "外框分组" : group.title
                    let estW = max(68, min(180, CGFloat(title.count) * 10 + 24))
                    let screenCenter = camera.stageToScreen(CGPoint(x: box.minX + 10 + estW * 0.5, y: box.minY + 14))
                    Button {
                        selectGroup(group)
                    } label: {
                        Color.clear
                            .frame(width: max(56, estW * s), height: max(24, 24 * s))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .position(screenCenter)
                }
            }
        }

        // 2. Relationship Curve Midpoint Pills & Draggable Cubic Control Points (P1 & P2)
        ForEach(relations) { rel in
            if let a = layout.frames[rel.fromNodeID], let b = layout.frames[rel.toNodeID] {
                let curve = CubicRelationGeometry.resolve(from: a.rect, to: b.rect, relation: rel)
                let isSelectedRel = (selectedRelationID == rel.id)
                if isSelectedRel || curve.boundingBox.insetBy(dx: -90, dy: -90).intersects(cullStage) {
                    ScreenSpaceRelationOverlay(
                        relation: rel,
                        sourceStageRect: a.rect,
                        targetStageRect: b.rect,
                        curveStage: curve,
                        camera: camera,
                        isSelected: isSelectedRel,
                        isEditingLabel: editingRelationLabelID == rel.id,
                        canvasColor: activePalette.canvas,
                        onTapPill: { selectRelation(rel) },
                        onRequestEditLabel: {
                            isRootSelected = false
                            selected = nil
                            selectedGroupID = nil
                            multiSelected.removeAll()
                            selectedRelationID = rel.id
                            editingRelationLabelID = rel.id
                            focused = false
                        },
                        onLiveUpdate: { liveRelationOverride = $0 },
                        onCommit: { committed in
                            liveRelationOverride = nil
                            store.upsertRelation(committed)
                            if editingRelationLabelID == committed.id {
                                editingRelationLabelID = nil
                                focused = true
                            }
                        }
                    )
                }
            }
        }

        // 3. Selected Node Trailing Width Resize Handle
        if !store.isLocked,
           !camera.isGestureActive,
           !isAnyInlineEditorActive,
           multiSelected.count <= 1,
           let selID = selected,
           let selFrame = layout.frames[selID] {
            let screenRect = camera.stageToScreen(selFrame.rect)
            let resizeTargetIDs: [RowID] = {
                guard store.mapUniformWidth else { return [selID] }
                let sibs = store.tree.children(of: store.tree[selID]?.parentID)
                return sibs.isEmpty ? [selID] : sibs
            }()
            NodeWidthResizeHandle(
                nodeID: selID,
                currentWidth: selFrame.rect.width,
                hasCustomWidth: store.tree[selID]?.customWidth != nil,
                zoomScale: s,
                tint: MindMapCanvas.selectionSkyBlue,
                onLiveWidth: { width in
                    if let width {
                        for tid in resizeTargetIDs { liveWidths[tid] = width }
                    } else {
                        for tid in resizeTargetIDs { liveWidths.removeValue(forKey: tid) }
                    }
                },
                onCommitWidth: { width in
                    for tid in resizeTargetIDs { liveWidths.removeValue(forKey: tid) }
                    store.setCustomWidth(width, ids: resizeTargetIDs)
                }
            )
            .position(x: screenRect.maxX + 1.5, y: screenRect.midY)
        }

        // 4. Quick `+` Child Handle in Screen Space (sibling `+` removed for a cleaner canvas)
        if !store.isLocked,
           !camera.isGestureActive,
           !isAnyInlineEditorActive,
           !store.isRecallMode,
           multiSelected.count <= 1,
           draggedNodeID == nil {
            if isRootSelected, store.hoisted == nil, let rootFrame = layout.frames[nil] {
                let childStage = MindMapCanvas.rootQuickAddChildCenter(frame: rootFrame, structure: store.mapStructure, margin: .zero)
                quickPlusCircleButton(help: "添加一级主题 (Tab)") {
                    quickAddRootChildNode()
                }
                .position(camera.stageToScreen(childStage))
            } else if let selID = selected, let selFrame = layout.frames[selID] {
                let screenRect = camera.stageToScreen(selFrame.rect)
                let hasHiddenCountPill = selFrame.hasHiddenChildren
                let under = stageCanvas.isUnderline(selFrame, key: selID)
                let anchorY = under ? screenRect.maxY : screenRect.midY
                let childScreenPt: CGPoint = {
                    switch selFrame.direction {
                    case .left, .indentLeft:
                        let dx = hasHiddenCountPill ? max(48, 12 * s + 34) : max(26, 24 * s)
                        return CGPoint(x: screenRect.minX - dx, y: anchorY)
                    case .down:
                        let dy = hasHiddenCountPill ? max(42, 12 * s + 30) : max(24, 22 * s)
                        return CGPoint(x: screenRect.midX, y: screenRect.maxY + dy)
                    case .up:
                        let dy = hasHiddenCountPill ? max(42, 12 * s + 30) : max(24, 22 * s)
                        return CGPoint(x: screenRect.midX, y: screenRect.minY - dy)
                    case .right, .indent:
                        let dx = hasHiddenCountPill ? max(48, 12 * s + 34) : max(26, 24 * s)
                        return CGPoint(x: screenRect.maxX + dx, y: anchorY)
                    }
                }()
                quickPlusCircleButton(help: "添加子主题 (Tab)") {
                    quickAddChildNode(under: selID)
                }
                .position(childScreenPt)
            }
        }

        // 4b. Note badge taps are handled directly and deterministically in `handleCanvasSpatialTap`
        // using `MindMapCanvas.noteBadgeRect` (zero SwiftUI/AppKit gesture race or double-toggling).

        // 4c. Clickable Todo Checkboxes & Link Pills (suppressed mid-gesture for zero-lag panning/zooming)
        if !camera.isGestureActive && !isAnyInlineEditorActive && !store.isRecallMode {
            ForEach(Array(layout.frames.keys.compactMap { $0 }), id: \.self) { nid in
                if let node = store.tree[nid], (node.isTodo || node.linkURL != nil), let frame = layout.frames[nid],
                   frame.rect.insetBy(dx: -30, dy: -30).intersects(cullStage) {
                    let screenRect = camera.stageToScreen(frame.rect)
                    if node.isTodo && !store.isLocked {
                        let hitSize = max(20, 22 * s)
                        Button {
                            store.toggleNodeTodoDone(nid)
                        } label: {
                            Color.clear
                                .frame(width: hitSize, height: hitSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .position(
                            x: screenRect.minX + max(13, 18 * s),
                            y: screenRect.minY + min(screenRect.height * 0.5, max(14, 16 * s))
                        )
                        .help(node.isDone ? "标记待办未完成" : "勾选完成待办")
                    }
                    if let rawURL = node.linkURL,
                       let url = URL(string: rawURL.contains("://") ? rawURL : "https://\(rawURL)") {
                        Button {
                            openURL(url)
                        } label: {
                            Color.clear
                                .frame(width: max(56, screenRect.width - 16), height: max(18, 22 * s))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .position(
                            x: screenRect.midX,
                            y: screenRect.maxY - max(14, 16 * s)
                        )
                        .help("打开链接：\(rawURL)")
                    }
                }
            }
        }

        // 5. Single Screen-Space Native Text Editor Overlay (Mounted ONLY during active editing)
        if isEditingRootTitle, store.hoisted == nil, let rootFrame = layout.frames[nil] {
            activeRootEditorScreenOverlay(frame: rootFrame, stageCanvas: stageCanvas, palette: activePalette)
        } else if let editID = editing ?? noteEditing ?? editingTableNodeID, let frame = layout.frames[editID] {
            activeNodeEditorScreenOverlay(id: editID, frame: frame, stageCanvas: stageCanvas, palette: activePalette)
        }
    }

    @ViewBuilder
    private func contextualFloatingPopovers(
        layout: MindMapLayout.Result,
        relations: [MindMapRelation],
        viewportSize: CGSize,
        safeBottom: CGFloat,
        isDarkCanvas: Bool
    ) -> some View {
        let basePopoverReady = !camera.isPopoverSuppressedByGesture
            && !isBoxSelecting
            && !isDirectMarqueeDragging
            && arrowSourceID == nil
            && draggedNodeID == nil
            && !store.isRecallMode

        // 0a. Click-to-Preview Note Popover when inline notes are hidden
        if basePopoverReady,
           let previewID = previewNoteNodeID,
           let previewNode = store.tree[previewID],
           let noteText = previewNode.note?.trimmingCharacters(in: .whitespacesAndNewlines),
           !noteText.isEmpty,
           let previewFrame = layout.frames[previewID] {
            let screenRect = camera.stageToScreen(previewFrame.rect)
            if screenRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                MindMapNotePreviewPopover(
                    noteText: noteText,
                    isLocked: store.isLocked,
                    triggerScreenRect: screenRect,
                    viewportSize: viewportSize,
                    safeBottom: safeBottom,
                    isDarkCanvas: isDarkCanvas,
                    onEdit: {
                        previewNoteNodeID = nil
                        beginInlineNoteEditing(previewID)
                    },
                    onClose: {
                        previewNoteNodeID = nil
                    }
                )
            }
        }

        // 0a-2. Click-to-Preview Flashcard Popover when tapping Orange Card Badge
        if basePopoverReady,
           let cardNodeID = previewCardNodeID,
           let cardNode = store.tree[cardNodeID],
           let cardFrame = layout.frames[cardNodeID] {
            let screenRect = camera.stageToScreen(cardFrame.rect)
            if screenRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                let front = InlineRichText.plainDisplayText(cardNode.content)
                let (branchItems, _) = CardProjection.branch(of: cardNodeID, in: store.tree, limit: 80)
                let notePart = cardNode.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                MindMapCardPreviewPopover(
                    frontText: front,
                    frontMarkers: cardNode.markerList,
                    branchItems: branchItems,
                    noteText: notePart,
                    isBranchCard: cardNode.isBranchCard || !branchItems.isEmpty,
                    masteryLevel: store.mastery[cardNodeID] ?? .fresh,
                    triggerScreenRect: screenRect,
                    viewportSize: viewportSize,
                    safeBottom: safeBottom,
                    isDarkCanvas: isDarkCanvas,
                    onClose: {
                        previewCardNodeID = nil
                    }
                )
            }
        }

        // 0b. Active Inline Text Editing Floating Format Bar (`T / B / I / U / S / 颜色`)
        if !store.isLocked,
           let editID = editing,
           let editFrame = layout.frames[editID] {
            let screenRect = camera.stageToScreen(editFrame.rect)
            if screenRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                MindMapTextFormatFloatingBar(
                    store: store,
                    nodeIDs: [editID],
                    triggerScreenRect: screenRect,
                    viewportSize: viewportSize,
                    safeBottom: safeBottom,
                    preferredPlacement: .top,
                    isDarkCanvas: isDarkCanvas
                )
            }
        }

        // 0c. Active Inline Note Editing Floating Rich-Format Strip (outside node frame so never clipped)
        if !store.isLocked,
           let noteEditID = noteEditing,
           let noteFrame = layout.frames[noteEditID] {
            let screenRect = camera.stageToScreen(noteFrame.rect)
            if screenRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                MindMapAnchoredFloatingCallout(
                    triggerScreenRect: screenRect,
                    viewportSize: viewportSize,
                    safeBottom: safeBottom,
                    preferredPlacement: .top,
                    isDarkCanvas: isDarkCanvas,
                    cornerRadius: 12
                ) {
                    MindMapInlineRichFormatStrip(
                        draftText: $inlineNoteDraft,
                        selectionRange: inlineNoteSelection,
                        onOpenWikiLinkPicker: { showNoteWikiLinkPicker = true },
                        onAppliedCloze: {}
                    )
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                }
            }
        }

        // 0d. Active Inline Table Editing Floating Controls Bar (row/col + cell styling + done)
        if !store.isLocked,
           let tableEditID = editingTableNodeID,
           let tableFrame = layout.frames[tableEditID] {
            let screenRect = camera.stageToScreen(tableFrame.rect)
            if screenRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                MindMapAnchoredFloatingCallout(
                    triggerScreenRect: screenRect,
                    viewportSize: viewportSize,
                    safeBottom: safeBottom,
                    preferredPlacement: .top,
                    isDarkCanvas: isDarkCanvas,
                    cornerRadius: 12
                ) {
                    inlineTableFloatingToolbar(for: tableEditID)
                }
            }
        }

        let canShowPopover = (!isAnyInlineEditorActive || editingGroupID != nil) && basePopoverReady && !store.isLocked && previewNoteNodeID == nil && previewCardNodeID == nil

        if canShowPopover {
            // 1. Summary Brace / Boundary Inline Floating Toolbar & In-Place Editor
            if let gid = selectedGroupID,
               let grp = store.mapGroups.first(where: { $0.id == gid }),
               let stageBox = MindMapCanvas.groupBoundingRect(grp, tree: store.tree, result: layout, margin: .zero) {
                let isLeft = MindMapCanvas.groupIsLeftBranch(grp, result: layout)
                let badgeStage = MindMapCanvas.groupBadgeCenter(grp, box: stageBox, isLeft: isLeft)
                let badgeScreen = camera.stageToScreen(badgeStage)
                let triggerRect = CGRect(x: badgeScreen.x - 42, y: badgeScreen.y - 14, width: 84, height: 28)
                if triggerRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                    MindMapSummaryFloatingToolbar(
                        group: grp,
                        isEditingInline: editingGroupID == grp.id,
                        triggerScreenRect: triggerRect,
                        viewportSize: viewportSize,
                        safeBottom: safeBottom,
                        isDarkCanvas: isDarkCanvas,
                        onToggleInlineEdit: { active in
                            editingGroupID = active ? grp.id : nil
                            focused = !active
                        },
                        onUpdateGroup: { updated in
                            store.upsertGroup(updated)
                        },
                        onDelete: {
                            selectedGroupID = nil
                            editingGroupID = nil
                            store.deleteGroup(id: grp.id)
                            focused = true
                        }
                    )
                }
            }
            // 2. Free Connection Line Floating Toolbar
            else if let relID = selectedRelationID,
                    let rel = relations.first(where: { $0.id == relID }),
                    let fa = layout.frames[rel.fromNodeID],
                    let fb = layout.frames[rel.toNodeID] {
                let curve = CubicRelationGeometry.resolve(from: fa.rect, to: fb.rect, relation: rel)
                let midScreen = camera.stageToScreen(curve.mid)
                let triggerRect = CGRect(x: midScreen.x - 36, y: midScreen.y - 14, width: 72, height: 28)
                if triggerRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                    MindMapConnectionFloatingToolbar(
                        relation: rel,
                        triggerScreenRect: triggerRect,
                        viewportSize: viewportSize,
                        safeBottom: safeBottom,
                        isDarkCanvas: isDarkCanvas,
                        onEditLabel: {
                            editingRelationLabelID = rel.id
                            focused = false
                        },
                        onResetCurve: {
                            var updated = rel
                            updated.resetControlPoints()
                            store.upsertRelation(updated)
                        },
                        onChangeColor: { newColor in
                            var updated = rel
                            updated.color = newColor
                            store.upsertRelation(updated)
                        },
                        onDelete: {
                            selectedRelationID = nil
                            editingRelationLabelID = nil
                            store.deleteRelation(id: rel.id)
                        }
                    )
                }
            }
            // 3. Topic Node / Central Root Floating Toolbar (`收起 / 展开 / 进入主题 / 编辑 / 备注 / •••`)
            else if multiSelected.count <= 1 {
                if isRootSelected, store.hoisted == nil, let rootFrame = layout.frames[nil] {
                    let screenRect = camera.stageToScreen(rootFrame.rect)
                    if screenRect.intersects(CGRect(origin: .zero, size: viewportSize)) {
                        MindMapTopicFloatingToolbar(
                            store: store,
                            nodeID: nil,
                            isVirtualRoot: true,
                            triggerScreenRect: screenRect,
                            viewportSize: viewportSize,
                            safeBottom: safeBottom,
                            isDarkCanvas: isDarkCanvas,
                            onEditTitle: {
                                focused = false
                                isEditingRootTitle = true
                            },
                            onEditNote: { _ in },
                            onAddChild: { quickAddRootChildNode() },
                            onAddSiblingBefore: { _ in },
                            onAddSiblingAfter: { _ in },
                            onPickImage: { _ in },
                            onStartArrow: { _ in },
                            onCreateBoundary: { _ in },
                            onCreateSummary: { _ in },
                            onCopyText: { copyStringToPasteboard($0) },
                            onCutBranch: { _ in },
                            onDeleteSingle: { _ in },
                            onDeleteBranch: { _ in }
                        )
                    }
                } else if let selID = selected, let selFrame = layout.frames[selID] {
                    let screenRect = camera.stageToScreen(selFrame.rect)
                    if screenRect.intersects(CGRect(origin: .zero, size: viewportSize)) {
                        MindMapTopicFloatingToolbar(
                            store: store,
                            nodeID: selID,
                            isVirtualRoot: false,
                            triggerScreenRect: screenRect,
                            viewportSize: viewportSize,
                            safeBottom: safeBottom,
                            isDarkCanvas: isDarkCanvas,
                            onEditTitle: { beginEditing(selID) },
                            onEditNote: { beginInlineNoteEditing($0) },
                            onAddChild: { quickAddChildNode(under: selID) },
                            onAddSiblingBefore: { id in
                                Haptics.softTap(enabled: app.preferences.enableHaptics)
                                store.insertSibling(before: id)
                            },
                            onAddSiblingAfter: { id in
                                quickAddSiblingNode(after: id)
                            },
                            onPickImage: { id in
                                imageTargetNodeID = id
                                isPickingImage = true
                            },
                            onStartArrow: { id in
                                startArrowLink(from: id)
                            },
                            onCreateBoundary: { id in
                                createBranchGroup(for: id)
                            },
                            onCreateSummary: { id in
                                createSummaryBrace(for: id)
                            },
                            onCopyText: { copyStringToPasteboard($0) },
                            onCutBranch: { id in
                                if let node = store.tree[id] {
                                    copyStringToPasteboard(ClozeRenderer.plainText(node.content))
                                }
                                deleteNodeBranch(id)
                            },
                            onDeleteSingle: { id in
                                let parent = store.tree.parent(of: id)
                                store.deleteSingleNode(id)
                                selected = parent
                                store.focusedNodeID = parent
                            },
                            onDeleteBranch: { id in
                                deleteNodeBranch(id)
                            }
                        )

                        // Outgoing [[wiki-links]] jump chips & incoming backlinks indicator
                        let selNode = store.tree[selID]
                        let outLinks = selNode.map { InlineRichText.extractWikiLinks($0.content + "\n" + ($0.note ?? "")) } ?? []
                        let backlinks = (try? app.outline.backlinks(toNodeID: selID)) ?? []
                        if !outLinks.isEmpty || !backlinks.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(Array(outLinks.prefix(3).enumerated()), id: \.offset) { _, link in
                                    Button {
                                        if let tid = link.targetNodeID,
                                           let loc = try? app.outline.nodeLocation(nodeID: tid) {
                                            app.open(loc.documentID, revealing: tid)
                                        }
                                    } label: {
                                        Label(String(link.title.prefix(14)), systemImage: "arrow.up.right.square.fill")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color(hex: 0x4F46E5), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .help("跳转至双链节点「\(link.title)」")
                                }
                                if !backlinks.isEmpty {
                                    Button {
                                        showBacklinksPopover.toggle()
                                    } label: {
                                        Label("反链 \(backlinks.count)", systemImage: "arrow.uturn.left.circle.fill")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(Color(hex: 0x4F46E5))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .overlay(Capsule().strokeBorder(Color(hex: 0x4F46E5).opacity(0.45), lineWidth: 0.8))
                                    }
                                    .buttonStyle(.plain)
                                    .popover(isPresented: $showBacklinksPopover) {
                                        NodeBacklinksPopover(backlinks: backlinks) { ref in
                                            showBacklinksPopover = false
                                            app.open(ref.sourceDocumentID, revealing: ref.sourceNodeID)
                                        }
                                    }
                                }
                            }
                            .position(
                                x: min(max(screenRect.midX, 96), max(96, viewportSize.width - 96)),
                                y: min(screenRect.maxY + 20, max(44, viewportSize.height - safeBottom - 24))
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Screen-Space Inline Editor Overlays

    @ViewBuilder
    private func activeRootEditorScreenOverlay(
        frame: MindMapLayout.Frame,
        stageCanvas: MindMapCanvas,
        palette: MapPalette
    ) -> some View {
        let s = camera.scale
        let style = stageCanvas.style(for: nil, depth: 0)
        let screenRect = camera.stageToScreen(frame.rect)
        let cr = (style.fullCapsule ? min(frame.rect.height * 0.5, 42) : min(style.cornerRadius, 22)) * s
        let shape = RoundedRectangle(cornerRadius: cr, style: .continuous)
        let cardWidth = max(screenRect.width, 176 * max(1.0, s))

        InlineNodeEditorView(
            nodeID: -1,
            initialText: rootTitle,
            initialSeed: initialEditSeed,
            fontSize: max(13, style.fontSize * s),
            isBold: true,
            isSemibold: false,
            isItalic: false,
            textColor: palette.rootText,
            onCommit: { _, text, typed in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    store.rename(trimmed, precountedTypedChars: typed)
                }
                isEditingRootTitle = false
                focused = true
            },
            onCancel: {
                isEditingRootTitle = false
                focused = true
            },
            onSwitchToNote: {}
        )
        .padding(.horizontal, max(10, style.padding.width * s))
        .padding(.vertical, max(7, style.padding.height * s))
        .frame(width: cardWidth, alignment: .leading)
        .frame(minHeight: screenRect.height, alignment: .center)
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(shape)
        .background {
            if palette.rootIsUnderline && !(store.mapRainbowScheme != .none && store.mapBranchColorMode == .tinted) {
                shape.fill(palette.canvas)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(palette.text).frame(height: max(2, 2.6 * s))
                    }
            } else if let border = palette.rootBorder {
                shape.fill(palette.rootFill)
                    .overlay(shape.strokeBorder(border, lineWidth: 1.8))
            } else {
                shape.fill(palette.rootFill)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cr + 3, style: .continuous)
                .strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 2.4)
                .padding(-3)
        }
        .shadow(color: .black.opacity(palette.isDark ? 0.34 : 0.16), radius: 10, y: 4)
        .position(x: screenRect.minX + cardWidth * 0.5, y: screenRect.midY)
    }

    @ViewBuilder
    private func activeNodeEditorScreenOverlay(
        id: RowID,
        frame: MindMapLayout.Frame,
        stageCanvas: MindMapCanvas,
        palette: MapPalette
    ) -> some View {
        let s = camera.scale
        let node = store.tree[id]
        let style = stageCanvas.style(for: id, depth: frame.depth)
        let isRoot = frame.depth == 0
        let screenRect = camera.stageToScreen(frame.rect)
        let isEditingTitle = editing == id
        let isEditingNote = noteEditing == id
        let isEditingTable = editingTableNodeID == id
        let branch = palette.branchColor(frame.branchIndex)
        let rainbow = (!isRoot && store.mapRainbowScheme != .none)
            ? palette.rainbowNodeColors(depth: frame.depth, branchIndex: frame.branchIndex, isUnderline: style.underlineTopic)
            : nil
        let cr = (style.fullCapsule ? min(frame.rect.height * 0.5, 42) : min(style.cornerRadius, 18)) * s
        let shape = RoundedRectangle(cornerRadius: cr, style: .continuous)
        let markers = node?.markerList ?? []
        let markerScale = max(0.85, s)
        let markerStripW: CGFloat = markers.isEmpty ? 0 : CGFloat(markers.count) * (18 * markerScale + 4) + 6
        let tableCols = max(2, inlineTableRows.map(\.count).max() ?? 2)
        let minEditW: CGFloat = (isEditingTable ? max(220, CGFloat(tableCols) * 76) : (isEditingNote ? 236 : 168)) * max(1.0, s) + markerStripW
        let cardWidth = max(screenRect.width, minEditW)
        let effectiveEditTextColor: Color = isRoot ? palette.rootText : (rainbow?.text ?? palette.text)

        VStack(alignment: .leading, spacing: max(4, 5 * s)) {
            if isEditingTitle {
                HStack(alignment: .center, spacing: max(4, 5 * s)) {
                    if !markers.isEmpty {
                        HStack(spacing: max(3, 4 * s)) {
                            ForEach(markers, id: \.self) { marker in
                                Button {
                                    store.toggleMarker(marker, ids: [id])
                                } label: {
                                    NodeMarkerBadgeView(marker: marker, size: max(15, 16 * markerScale))
                                }
                                .buttonStyle(.plain)
                                .help("点击或按退格键删除图标「\(marker.title)」")
                            }
                        }
                    }

                    InlineNodeEditorView(
                        nodeID: id,
                        initialText: node?.content ?? "",
                        initialSeed: initialEditSeed,
                        fontSize: max(12.5, style.fontSize * s),
                        isBold: style.isBold,
                        isSemibold: style.isSemibold,
                        isItalic: style.textStyle.contains(.italic),
                        textColor: effectiveEditTextColor,
                        database: app.database,
                        onCommit: commitEdit,
                        onCancel: {
                            initialEditSeed = nil
                            editing = nil
                            focused = true
                        },
                        onSwitchToNote: {
                            DispatchQueue.main.async {
                                beginInlineNoteEditing(id)
                            }
                        },
                        onDeleteAtStart: {
                            if let last = store.tree[id]?.markerList.last {
                                store.toggleMarker(last, ids: [id])
                            }
                        }
                    )
                }
            } else {
                Text(MindMapCanvas.nodeLabel(id, in: store.tree))
                    .font(.system(
                        size: max(12.5, style.fontSize * s),
                        weight: style.isBold ? .bold : (style.isSemibold ? .semibold : .regular),
                        design: .rounded
                    ))
                    .foregroundStyle(node?.textColor?.color ?? effectiveEditTextColor)
                    .lineLimit(3)
            }

            if isEditingTable {
                InlineNodeTableEditorView(
                    rows: $inlineTableRows,
                    activeCell: $inlineTableActiveCell,
                    fontSize: max(10.5, 11.5 * s),
                    isDark: palette.isDark,
                    accentColor: rainbow?.line ?? branch,
                    textColor: effectiveEditTextColor,
                    onLiveChange: {
                        saveInlineTableDraft(for: id)
                    }
                )
            } else if isEditingNote {
                let reservedNoteH = max(56, screenRect.height - max(32, style.fontSize * s * 1.5) - max(12, style.padding.height * s * 2) - 34)
                InlineNoteEditorView(
                    nodeID: id,
                    draft: $inlineNoteDraft,
                    selectionRange: $inlineNoteSelection,
                    fontSize: max(11, MapNodeStyle.noteFontSize * s),
                    maxEditorHeight: reservedNoteH,
                    isRoot: isRoot || (rainbow != nil && store.mapBranchColorMode == .tinted && frame.depth == 1),
                    isDark: palette.isDark,
                    accentColor: rainbow?.line ?? branch,
                    textColor: isRoot ? palette.rootText : (rainbow?.text ?? palette.text),
                    onCommit: commitInlineNoteEdit,
                    onCancel: {
                        noteEditing = nil
                        focused = true
                    },
                    onSwitchToTitle: {
                        DispatchQueue.main.async {
                            beginEditing(id)
                        }
                    }
                )
            } else if store.mapShowNotes,
                      let existingNote = node?.note?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !existingNote.isEmpty {
                let noteAccent = isRoot ? Color.white : (rainbow?.line ?? branch)
                HStack(alignment: .top, spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(noteAccent.opacity(isRoot ? 0.85 : (palette.isDark ? 0.88 : 0.80)))
                        .frame(width: 2.5)
                    Text(
                        MindMapAttributedTextCache.shared.attributedString(
                            for: existingNote,
                            fontSize: max(11, MapNodeStyle.noteFontSize * s),
                            isBold: false,
                            isSemibold: false,
                            isItalic: false,
                            isUnderline: false,
                            isStrike: false,
                            baseColor: effectiveEditTextColor.opacity(0.84),
                            colorHash: palette.isDark ? 1 : 0,
                            isDark: palette.isDark
                        )
                    )
                        .lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxHeight: max(60, 152 * s), alignment: .topLeading)
                .clipped()
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(noteAccent.opacity(isRoot ? 0.14 : (palette.isDark ? 0.14 : 0.08)))
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    beginInlineNoteEditing(id)
                }
            }
        }
        .padding(.horizontal, max(9, style.padding.width * s))
        .padding(.vertical, max(6, style.padding.height * s))
        .frame(width: cardWidth, alignment: .leading)
        .frame(minHeight: screenRect.height, alignment: .center)
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(shape)
        .background {
            if isRoot {
                if palette.rootIsUnderline && !(store.mapRainbowScheme != .none && store.mapBranchColorMode == .tinted) {
                    shape.fill(palette.canvas)
                } else if let border = palette.rootBorder {
                    shape.fill(palette.rootFill)
                        .overlay(shape.strokeBorder(border, lineWidth: 1.8))
                } else {
                    shape.fill(palette.rootFill)
                }
            } else if let rainbow {
                shape.fill(rainbow.fill)
                    .overlay(shape.strokeBorder(rainbow.border.opacity(0.65), lineWidth: 1.2))
            } else if style.depth == 1, let cardFill = palette.primaryCardFill {
                shape.fill(cardFill)
                    .overlay(shape.strokeBorder(branch.opacity(0.55), lineWidth: 1.2))
            } else if style.depth == 1 {
                shape.fill(palette.canvas)
                    .overlay(shape.fill(branch.opacity(palette.topicFillOpacity)))
                    .overlay(shape.strokeBorder(branch.opacity(0.85), lineWidth: 1.2))
            } else if let subFill = palette.subtopicCardFill {
                shape.fill(subFill)
                    .overlay(shape.strokeBorder(branch.opacity(0.42), lineWidth: 1))
            } else {
                shape.fill(palette.boxFill)
                    .overlay(shape.strokeBorder(branch.opacity(0.55), lineWidth: 1))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cr + 3, style: .continuous)
                .strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 2.2)
                .padding(-3)
        }
        .shadow(color: .black.opacity(palette.isDark ? 0.34 : 0.14), radius: 10, y: 4)
        .position(x: screenRect.minX + cardWidth * 0.5, y: screenRect.midY)
    }

    // MARK: - Lightweight HUD Scroll Indicators

    @ViewBuilder
    private func hudScrollIndicators(
        layoutBounds: CGRect,
        visibleStage: CGRect,
        viewportSize: CGSize,
        isDark: Bool
    ) -> some View {
        let world = layoutBounds.insetBy(dx: -240, dy: -240).union(visibleStage)
        let barColor = (isDark ? Color.white : Color.black).opacity(0.24)
        let trackW = max(80, viewportSize.width - 28)
        let trackH = max(80, viewportSize.height - 28)

        let hRatio = min(1.0, max(0.08, visibleStage.width / max(world.width, 1)))
        let hPos = min(1.0, max(0.0, (visibleStage.minX - world.minX) / max(world.width - visibleStage.width, 1)))
        let thumbW = max(32, trackW * hRatio)
        let thumbX = 14 + (trackW - thumbW) * hPos + thumbW * 0.5

        let vRatio = min(1.0, max(0.08, visibleStage.height / max(world.height, 1)))
        let vPos = min(1.0, max(0.0, (visibleStage.minY - world.minY) / max(world.height - visibleStage.height, 1)))
        let thumbH = max(32, trackH * vRatio)
        let thumbY = 14 + (trackH - thumbH) * vPos + thumbH * 0.5

        ZStack {
            if hRatio < 0.99 {
                Capsule()
                    .fill(barColor)
                    .frame(width: thumbW, height: 3.5)
                    .position(x: thumbX, y: viewportSize.height - 6)
            }
            if vRatio < 0.99 {
                Capsule()
                    .fill(barColor)
                    .frame(width: 3.5, height: thumbH)
                    .position(x: viewportSize.width - 6, y: thumbY)
            }
        }
    }

    private func quickPlusCircleButton(help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(MindMapCanvas.quickPlusBlue)
                    .frame(width: 21, height: 21)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                    .shadow(color: MindMapCanvas.quickPlusBlue.opacity(0.32), radius: 3, y: 1.5)
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Quick `+` Child / Sibling / Copy / Reparent / Context Menu Helpers

    private func copyStringToPasteboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    private func deleteNodeBranch(_ id: RowID) {
        let parent = store.tree.parent(of: id)
        editing = nil
        noteEditing = nil
        multiSelected.removeAll()
        store.delete(id)
        selected = parent
        store.focusedNodeID = parent
    }

    private func quickAddRootChildNode() {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        isRootSelected = false
        isEditingRootTitle = false
        selectedGroupID = nil
        multiSelected.removeAll()
        store.insertChild(of: store.hoisted)
    }

    private func quickAddChildNode(under parentID: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        isRootSelected = false
        selectedGroupID = nil
        multiSelected.removeAll()
        store.insertChild(of: parentID)
    }

    private func quickAddSiblingNode(after siblingID: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        isRootSelected = false
        selectedGroupID = nil
        multiSelected.removeAll()
        store.insertSibling(after: siblingID)
    }

    private func startArrowLink(from id: RowID) {
        editing = nil
        isEditingRootTitle = false
        noteEditing = nil
        editingRelationLabelID = nil
        selectedRelationID = nil
        selectedGroupID = nil
        isBoxSelecting = false
        arrowHoverStagePoint = nil
        arrowSourceID = id
    }

    private func completeArrowLink(from source: RowID, to targetID: RowID) {
        arrowSourceID = nil
        arrowHoverStagePoint = nil
        guard targetID != source else { return }
        Haptics.selection(enabled: app.preferences.enableHaptics)
        let rel = MindMapRelation(fromNodeID: source, toNodeID: targetID, label: "", color: .orange)
        store.upsertRelation(rel)
        isRootSelected = false
        selected = nil
        selectedGroupID = nil
        multiSelected.removeAll()
        selectedRelationID = rel.id
        camera.armPopoverFilter()
        editingRelationLabelID = rel.id
        focused = false
    }

    private func enableExplicitBoxSelect() {
        editing = nil
        isEditingRootTitle = false
        noteEditing = nil
        editingRelationLabelID = nil
        selectedRelationID = nil
        selectedGroupID = nil
        arrowSourceID = nil
        arrowHoverStagePoint = nil
        marqueeStartStage = nil
        marqueeCurrentStage = nil
        isBoxSelecting = true
    }

    private func cancelTransientModes(clearMultiSelect: Bool) {
        arrowSourceID = nil
        arrowHoverStagePoint = nil
        isBoxSelecting = false
        isDirectMarqueeDragging = false
        marqueeAdditiveBase = []
        marqueeStartStage = nil
        marqueeCurrentStage = nil
        draggedNodeID = nil
        dragCursorScreenPoint = nil
        dropTargetNodeID = nil
        if clearMultiSelect {
            multiSelected.removeAll()
        }
    }

    private func selectRelation(_ rel: MindMapRelation) {
        Haptics.selection(enabled: app.preferences.enableHaptics)
        editing = nil
        isEditingRootTitle = false
        noteEditing = nil
        isRootSelected = false
        selected = nil
        selectedGroupID = nil
        multiSelected.removeAll()
        if selectedRelationID != rel.id {
            editingRelationLabelID = nil
        }
        selectedRelationID = rel.id
        camera.armPopoverFilter()
        if editingRelationLabelID == nil && !store.isSearchingMap {
            focused = true
        }
    }

    private func selectGroup(_ group: MindMapGroup) {
        Haptics.selection(enabled: app.preferences.enableHaptics)
        editing = nil
        isEditingRootTitle = false
        noteEditing = nil
        isRootSelected = false
        selected = nil
        selectedRelationID = nil
        editingRelationLabelID = nil
        multiSelected.removeAll()
        selectedGroupID = group.id
        camera.armPopoverFilter()
    }

    // MARK: - Drag-to-Reparent Helpers

    private func hitReparentableNodeAtStage(_ stagePt: CGPoint, in layout: MindMapLayout.Result) -> RowID? {
        guard !isAnyInlineEditorActive, !isBoxSelecting, arrowSourceID == nil else { return nil }
        guard case .some(let hitKey) = layout.hitTestKey(at: stagePt, slop: 4),
              let id = hitKey,
              id != store.hoisted else {
            return nil
        }
        return id
    }

    private func resolveDropIntent(nodeID: RowID, stagePt: CGPoint, in layout: MindMapLayout.Result) -> MindMapDropIntent? {
        // 1. Direct node hit: top 28% = insert before, bottom 28% = insert after, middle 44% = child
        if case .some(let targetKey) = layout.hitTestKey(at: stagePt, slop: 10, excluding: nodeID) {
            guard let tid = targetKey else {
                return .child(nil)
            }
            guard !store.tree.isDescendant(tid, of: nodeID) else { return nil }
            guard let frame = layout.frames[tid] else { return .child(tid) }
            let r = frame.rect
            let relY = (stagePt.y - r.minY) / max(r.height, 1)
            if relY <= 0.28 {
                return .before(tid)
            } else if relY >= 0.72 {
                return .after(tid)
            } else {
                return .child(tid)
            }
        }

        // 2. Vertical gap snap between siblings: find closest horizontally aligned node within 34pt vertically
        var bestCandidate: (id: RowID, dist: CGFloat, isAbove: Bool)?
        for (key, frame) in layout.frames {
            guard let tid = key, tid != nodeID, !store.tree.isDescendant(tid, of: nodeID) else { continue }
            let r = frame.rect
            guard stagePt.x >= r.minX - 24 && stagePt.x <= r.maxX + 24 else { continue }
            let distAbove = r.minY - stagePt.y
            let distBelow = stagePt.y - r.maxY
            if distAbove >= 0 && distAbove <= 34 {
                if bestCandidate == nil || distAbove < bestCandidate!.dist {
                    bestCandidate = (tid, distAbove, true)
                }
            } else if distBelow >= 0 && distBelow <= 34 {
                if bestCandidate == nil || distBelow < bestCandidate!.dist {
                    bestCandidate = (tid, distBelow, false)
                }
            }
        }
        if let best = bestCandidate {
            return best.isAbove ? .before(best.id) : .after(best.id)
        }
        return nil
    }

    private func toggleCollapsedPreservingAnchor(_ id: RowID, in layout: MindMapLayout.Result) {
        if let rect = layout.frames[id]?.rect {
            pendingAnchorPin = (id, camera.stageToScreen(rect.origin))
        }
        store.toggleCollapsed(id)
    }

    private func updateNodeReparentDrag(nodeID: RowID, screenPoint: CGPoint, in layout: MindMapLayout.Result) {
        guard !store.isLocked else { return }
        draggedNodeID = nodeID
        dragCursorScreenPoint = screenPoint
        camera.autoPanNearEdge(screenPoint: screenPoint, viewportSize: lastKnownViewportSize)
        let stagePt = camera.screenToStage(screenPoint)
        let intent = resolveDropIntent(nodeID: nodeID, stagePt: stagePt, in: layout)
        dropIntent = intent
        if case .child(let tid) = intent {
            dropTargetNodeID = tid
            if let tid, store.tree[tid]?.isCollapsed == true {
                if springExpandCandidateID != tid {
                    springExpandTask?.cancel()
                    springExpandCandidateID = tid
                    springExpandTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(550))
                        guard !Task.isCancelled, draggedNodeID == nodeID, springExpandCandidateID == tid else { return }
                        toggleCollapsedPreservingAnchor(tid, in: layout)
                        Haptics.softTap(enabled: app.preferences.enableHaptics)
                    }
                }
            } else {
                springExpandTask?.cancel()
                springExpandTask = nil
                springExpandCandidateID = nil
            }
        } else {
            dropTargetNodeID = nil
            springExpandTask?.cancel()
            springExpandTask = nil
            springExpandCandidateID = nil
        }
    }

    private func commitNodeReparentDrag(nodeID: RowID, screenPoint: CGPoint, in layout: MindMapLayout.Result) {
        springExpandTask?.cancel()
        springExpandTask = nil
        springExpandCandidateID = nil
        let stagePt = camera.screenToStage(screenPoint)
        let resolved = resolveDropIntent(nodeID: nodeID, stagePt: stagePt, in: layout) ?? dropIntent
        draggedNodeID = nil
        dragCursorScreenPoint = nil
        dropTargetNodeID = nil
        dropIntent = nil

        guard !store.isLocked, let intent = resolved else { return }
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        switch intent {
        case .before(let tid):
            if tid != nodeID && !store.tree.isDescendant(tid, of: nodeID) {
                store.move(nodeID, to: .before(tid))
                selectNodeInstant(nodeID)
            }
        case .after(let tid):
            if tid != nodeID && !store.tree.isDescendant(tid, of: nodeID) {
                store.move(nodeID, to: .after(tid))
                selectNodeInstant(nodeID)
            }
        case .child(let tid):
            if let tid {
                if !store.tree.isDescendant(tid, of: nodeID) {
                    store.reparent(nodeID, under: tid)
                    selectNodeInstant(nodeID)
                }
            } else {
                store.reparent(nodeID, under: store.hoisted)
                selectNodeInstant(nodeID)
            }
        }
    }

    #if os(macOS)
    private func presentMacNodeContextMenu(for id: RowID, at screenPt: CGPoint) {
        selectNodeInstant(id)
        let menu = NSMenu(title: "主题操作")
        menu.addItem(MacContextActionItem(title: "编辑主题文字") { [self] in
            beginEditing(id)
        })
        menu.addItem(MacContextActionItem(title: "编辑节点备注") { [self] in
            beginInlineNoteEditing(id)
        })
        menu.addItem(.separator())
        menu.addItem(MacContextActionItem(title: "添加子主题 (Tab)") { [self] in
            quickAddChildNode(under: id)
        })
        menu.addItem(MacContextActionItem(title: "在上方插入同级主题") { [self] in
            store.insertSibling(before: id)
        })
        menu.addItem(MacContextActionItem(title: "在下方插入同级主题 (Return)") { [self] in
            quickAddSiblingNode(after: id)
        })
        menu.addItem(.separator())
        menu.addItem(MacContextActionItem(title: "聚焦进入此主题") { [self] in
            store.hoist(id)
        })
        menu.addItem(MacContextActionItem(title: "复制主题文本") { [self] in
            copyStringToPasteboard(ClozeRenderer.plainText(store.tree[id]?.content ?? ""))
        })
        menu.addItem(MacContextActionItem(title: "克隆此分支") { [self] in
            store.duplicate(id)
        })
        menu.addItem(.separator())
        menu.addItem(MacContextActionItem(title: "设为 / 取消导图闪卡") { [self] in
            store.toggleBranchCard(id)
        })
        menu.addItem(MacContextActionItem(title: "引出跨分支连接线…") { [self] in
            startArrowLink(from: id)
        })
        menu.addItem(MacContextActionItem(title: "添加大括号概要") { [self] in
            createSummaryBrace(for: id)
        })
        menu.addItem(MacContextActionItem(title: "添加虚线外框") { [self] in
            createBranchGroup(for: id)
        })
        menu.addItem(.separator())
        if store.tree.hasChildren(id) {
            menu.addItem(MacContextActionItem(title: "仅删除当前节点（保留子级）") { [self] in
                let parent = store.tree.parent(of: id)
                store.deleteSingleNode(id)
                selected = parent
                store.focusedNodeID = parent
            })
        }
        menu.addItem(MacContextActionItem(title: store.tree.hasChildren(id) ? "删除整棵分支" : "删除节点") { [self] in
            deleteNodeBranch(id)
        })
        if let win = NSApp.keyWindow, let contentView = win.contentView {
            let eventLoc = NSPoint(x: screenPt.x, y: contentView.bounds.height - screenPt.y)
            menu.popUp(positioning: nil, at: eventLoc, in: contentView)
        }
    }
    #endif

    // MARK: - Hierarchical O(depth) Spatial Hit-Testing & Marquee Guard

    private func isNodeUnderlineInCurrentTheme(_ frame: MindMapLayout.Frame, id: RowID) -> Bool {
        guard store.mapNodeShape != .capsule else { return false }
        let rainbowTinted = (store.mapRainbowScheme != .none && store.mapBranchColorMode == .tinted)
        let rainbowLine = (store.mapRainbowScheme != .none && store.mapBranchColorMode == .line)
        guard !rainbowTinted else { return false }
        let eligibleDepth = (frame.depth >= 2 && store.mapStructure.usesUnderlineTopics && (rainbowLine || resolvedPalette.subtopicCardFill == nil))
            || ((store.mapTheme.isUnderlineTemplate || rainbowLine) && frame.depth == 1 && store.mapStructure.usesUnderlineTopics)
        guard eligibleDepth else { return false }
        if id == noteEditing { return false }
        if let n = store.tree[id] {
            if store.mapShowNotes && n.hasNote { return false }
            if !MathAndMediaFormatter.extractImageFilenames(n.content).isEmpty { return false }
        }
        return true
    }

    private func hitNodeAtStage(_ stagePt: CGPoint?, in layout: MindMapLayout.Result, excluding excludedID: RowID? = nil) -> RowID? {
        guard let stagePt else { return nil }
        guard case .some(let hitKey) = layout.hitTestKey(at: stagePt, slop: 8, excluding: excludedID) else {
            return nil
        }
        return hitKey
    }

    private func canStartDirectMarquee(
        at pt: CGPoint,
        in layout: MindMapLayout.Result,
        relations: [MindMapRelation]
    ) -> Bool {
        guard !isAnyInlineEditorActive, !isBoxSelecting, arrowSourceID == nil else { return false }

        if let selRelID = selectedRelationID,
           let selRel = relations.first(where: { $0.id == selRelID }),
           let fa = layout.frames[selRel.fromNodeID],
           let fb = layout.frames[selRel.toNodeID] {
            let curve = CubicRelationGeometry.resolve(from: fa.rect, to: fb.rect, relation: selRel)
            if hypot(pt.x - curve.c1.x, pt.y - curve.c1.y) <= 22 { return false }
            if hypot(pt.x - curve.c2.x, pt.y - curve.c2.y) <= 22 { return false }
            let pillArea = CGRect(x: curve.mid.x - 110, y: curve.mid.y - 22, width: 220, height: 76)
            if pillArea.contains(pt) { return false }
        }

        if isRootSelected, store.hoisted == nil, let rootFrame = layout.frames[nil] {
            let plusPt = MindMapCanvas.rootQuickAddChildCenter(frame: rootFrame, structure: store.mapStructure, margin: .zero)
            if hypot(pt.x - plusPt.x, pt.y - plusPt.y) <= 18 { return false }
        }
        if multiSelected.count <= 1, let selID = selected, let selFrame = layout.frames[selID] {
            let under = isNodeUnderlineInCurrentTheme(selFrame, id: selID)
            let childPt = MindMapCanvas.quickAddChildCenter(
                for: selID,
                frame: selFrame,
                tree: store.tree,
                structure: store.mapStructure,
                isUnderline: under,
                margin: .zero
            )
            if hypot(pt.x - childPt.x, pt.y - childPt.y) <= 18 { return false }
            let r = selFrame.rect
            let gripX = r.maxX
            if abs(pt.x - gripX) <= 16 && pt.y >= r.minY - 8 && pt.y <= r.maxY + 8 {
                return false
            }
        }

        if case .some = layout.hitTestKey(at: pt, slop: 8) {
            return false
        }

        for rel in relations {
            guard let fa = layout.frames[rel.fromNodeID], let fb = layout.frames[rel.toNodeID] else { continue }
            let curve = CubicRelationGeometry.resolve(from: fa.rect, to: fb.rect, relation: rel)
            if curve.hitTest(pt, tolerance: 12) { return false }
        }
        return true
    }

    private func handleCanvasSpatialTap(
        at pt: CGPoint,
        in layout: MindMapLayout.Result,
        relations: [MindMapRelation],
        isMultiSelectModifier: Bool
    ) {
        // Immediately settle any active/lingering scroll or momentum gesture on tap so floating
        // action bars, resize handles, and note/card preview popovers ALWAYS appear reliably.
        camera.cancelInertia()
        if camera.isGestureActive {
            camera.performCrispSettle(
                viewportSize: lastKnownViewportSize,
                layoutGeneration: sceneGraph.layoutGeneration,
                paintGeneration: sceneGraph.paintGeneration
            )
        } else {
            camera.armPopoverFilter()
        }

        let now = Date.timeIntervalSinceReferenceDate

        // 0. Quick `+` child circle fallback (sibling `+` removed)
        if !isAnyInlineEditorActive, !store.isRecallMode, multiSelected.count <= 1 {
            if isRootSelected, store.hoisted == nil, let rootFrame = layout.frames[nil] {
                let plusPt = MindMapCanvas.rootQuickAddChildCenter(frame: rootFrame, structure: store.mapStructure, margin: .zero)
                if hypot(pt.x - plusPt.x, pt.y - plusPt.y) <= 18 {
                    quickAddRootChildNode()
                    return
                }
            }
            if let selID = selected, let selFrame = layout.frames[selID] {
                let under = isNodeUnderlineInCurrentTheme(selFrame, id: selID)
                let childPt = MindMapCanvas.quickAddChildCenter(
                    for: selID,
                    frame: selFrame,
                    tree: store.tree,
                    structure: store.mapStructure,
                    isUnderline: under,
                    margin: .zero
                )
                if hypot(pt.x - childPt.x, pt.y - childPt.y) <= 18 {
                    quickAddChildNode(under: selID)
                    return
                }
            }
        }

        // 0b. Check orange flashcard badge taps -> Card Preview Popover
        if !isAnyInlineEditorActive, !store.isRecallMode {
            let badgeProbe = CGRect(x: pt.x - 32, y: pt.y - 32, width: 64, height: 64)
            for key in layout.collectVisibleKeys(intersecting: badgeProbe, forceInclude: selected) {
                guard let id = key, let node = store.tree[id], let frame = layout.frames[key] else { continue }
                if let cardRect = MindMapCanvas.cardBadgeRect(for: node, nodeRect: frame.rect),
                   cardRect.insetBy(dx: -8, dy: -8).contains(pt) {
                    previewNoteNodeID = nil
                    selectNodeInstant(id)
                    withAnimation(.snappy(duration: 0.16)) {
                        previewCardNodeID = (previewCardNodeID == id) ? nil : id
                    }
                    return
                }
            }
        }

        // 0c. Check right-pinned green note badge taps when inline notes are hidden -> Note Preview Popover
        if !isAnyInlineEditorActive, !store.isRecallMode, !store.mapShowNotes {
            let noteProbe = CGRect(x: pt.x - 36, y: pt.y - 36, width: 72, height: 72)
            for key in layout.collectVisibleKeys(intersecting: noteProbe, forceInclude: selected) {
                guard let id = key, let node = store.tree[id], node.hasNote, let frame = layout.frames[key] else { continue }
                let style = MapNodeStyle(
                    depth: frame.depth,
                    node: node,
                    structure: store.mapStructure,
                    theme: store.mapTheme,
                    nodeShape: store.mapNodeShape,
                    rainbowScheme: store.mapRainbowScheme,
                    branchColorMode: store.mapBranchColorMode,
                    showNotes: false,
                    compact: store.mapCompact,
                    numberPrefix: frame.depth == 0 ? nil : store.tree.numberPrefix(for: id)
                )
                let badgeRect = MindMapCanvas.noteBadgeRect(nodeRect: frame.rect, style: style)
                if badgeRect.insetBy(dx: -10, dy: -10).contains(pt) {
                    previewCardNodeID = nil
                    lastTapTarget = .node(id)
                    lastTapTimestamp = now
                    selected = id
                    store.focusedNodeID = id
                    camera.armPopoverFilter()
                    withAnimation(.snappy(duration: 0.16)) {
                        previewNoteNodeID = (previewNoteNodeID == id) ? nil : id
                    }
                    return
                }
            }
        }

        // 1. Check collapsed count pills near `pt` (expanded minus button removed — now in top floating bar)
        let pillProbe = CGRect(x: pt.x - 28, y: pt.y - 28, width: 56, height: 56)
        for key in layout.collectVisibleKeys(intersecting: pillProbe, forceInclude: selected) {
            guard let id = key, let frame = layout.frames[key], frame.depth > 0 else { continue }
            guard store.tree.hasChildren(id) && frame.hasHiddenChildren else { continue }
            let underline = isNodeUnderlineInCurrentTheme(frame, id: id)
            let center = MindMapCanvas.collapsePillCenter(for: frame, isUnderline: underline, margin: .zero)
            if hypot(pt.x - center.x, pt.y - center.y) <= 17 {
                Haptics.softTap(enabled: app.preferences.enableHaptics)
                toggleCollapsedPreservingAnchor(id, in: layout)
                return
            }
        }

        // 2. Hierarchical O(depth) node hit-testing (`hitTestKey`)
        if case .some(let hitKey) = layout.hitTestKey(at: pt, slop: 6),
           let frame = layout.frames[hitKey] {
            let rect = frame.rect
            previewCardNodeID = nil
            guard let id = hitKey else {
                // Virtual Root (`中心主题`)
                if arrowSourceID != nil {
                    arrowSourceID = nil
                    arrowHoverStagePoint = nil
                    return
                }
                let isDoubleTap = (lastTapTarget == .virtualRoot && (now - lastTapTimestamp) < 0.42)
                lastTapTarget = .virtualRoot
                lastTapTimestamp = now

                editing = nil
                noteEditing = nil
                selectedRelationID = nil
                editingRelationLabelID = nil
                selectedGroupID = nil
                multiSelected.removeAll()
                selected = nil
                camera.armPopoverFilter()
                if !isRootSelected {
                    Haptics.selection(enabled: app.preferences.enableHaptics)
                    isRootSelected = true
                }
                if isDoubleTap {
                    focused = false
                    isEditingRootTitle = true
                } else if !store.isSearchingMap {
                    isEditingRootTitle = false
                    focused = true
                }
                return
            }

            if let source = arrowSourceID {
                completeArrowLink(from: source, to: id)
                return
            }

            if isMultiSelectModifier {
                editing = nil
                isEditingRootTitle = false
                noteEditing = nil
                isRootSelected = false
                selectedRelationID = nil
                editingRelationLabelID = nil
                selectedGroupID = nil
                if multiSelected.isEmpty, let prev = selected, prev != id {
                    multiSelected.insert(prev)
                }
                if multiSelected.contains(id) {
                    multiSelected.remove(id)
                } else {
                    multiSelected.insert(id)
                }
                selected = multiSelected.first
                return
            }

            isRootSelected = false
            isEditingRootTitle = false
            selectedRelationID = nil
            editingRelationLabelID = nil
            selectedGroupID = nil
            multiSelected.removeAll()

            if let brush = activeStyleBrush {
                store.setTextColor(brush.textColor, ids: [id])
                store.setHighlight(brush.highlight, ids: [id])
                store.setCustomWidth(brush.customWidth, ids: [id])
                selectNodeInstant(id)
                Haptics.softTap(enabled: app.preferences.enableHaptics)
                return
            }

            if store.isRecallMode, frame.depth > 0 {
                selectNodeInstant(id)
                Haptics.softTap(enabled: app.preferences.enableHaptics)
                store.toggleRecallReveal(id)
                lastRevealedRecallNodeID = store.revealedRecallNodes.contains(id) ? id : nil
                return
            }

            if let node = store.tree[id],
               let table = node.nodeTable,
               !table.isEmpty,
               !store.isLocked,
               pt.y > rect.minY + 30 {
                beginInlineTableEditing(id)
                return
            }

            if let node = store.tree[id],
               let firstImg = MathAndMediaFormatter.extractImageFilenames(node.content).first,
               pt.y > rect.minY + 30,
               pt.y <= rect.minY + 34 + MapNodeStyle.imageThumbnailHeight + 10 {
                selectNodeInstant(id)
                inspectedImageTarget = InspectedNodeImage(
                    nodeID: id,
                    title: MindMapCanvas.nodeLabel(id, in: store.tree),
                    filename: firstImg,
                    width: CGFloat(node.customWidth ?? 220)
                )
                return
            }

            let isDoubleTap = (lastTapTarget == .node(id) && (now - lastTapTimestamp) < 0.42)
            lastTapTarget = .node(id)
            lastTapTimestamp = now

            selectNodeInstant(id)

            if isDoubleTap {
                if let node = store.tree[id], store.mapShowNotes && node.hasNote, pt.y > rect.minY + min(rect.height * 0.54, 44) {
                    beginInlineNoteEditing(id)
                } else {
                    beginEditing(id)
                }
            }
            return
        }

        // 3. Cubic Bézier relationship curves
        for rel in relations.reversed() {
            guard let fa = layout.frames[rel.fromNodeID], let fb = layout.frames[rel.toNodeID] else { continue }
            let curve = CubicRelationGeometry.resolve(from: fa.rect, to: fb.rect, relation: rel)
            if curve.hitTest(pt, tolerance: 13) {
                let isDoubleTap = (lastTapTarget == .relation(rel.id) && (now - lastTapTimestamp) < 0.45)
                lastTapTarget = .relation(rel.id)
                lastTapTimestamp = now
                selectRelation(rel)
                if isDoubleTap {
                    editingRelationLabelID = rel.id
                    focused = false
                }
                return
            }
        }

        // 4. Empty canvas tap: double-tap fits map to screen; single tap clears selection & dismisses popovers
        let isEmptyDoubleTap = (lastTapTarget == .emptyCanvas && (now - lastTapTimestamp) < 0.38)
        lastTapTarget = .emptyCanvas
        lastTapTimestamp = now
        if isEmptyDoubleTap {
            fitToViewport(viewportSize: lastKnownViewportSize, layoutBounds: layout.bounds)
        }
        arrowSourceID = nil
        arrowHoverStagePoint = nil
        isRootSelected = false
        isEditingRootTitle = false
        selectedRelationID = nil
        editingRelationLabelID = nil
        selectedGroupID = nil
        editingGroupID = nil
        previewNoteNodeID = nil
        previewCardNodeID = nil
        multiSelected.removeAll()
        selectNodeInstant(nil)
    }

    private func selectNodeInstant(_ id: RowID?) {
        if editing != nil && editing != id {
            initialEditSeed = nil
            editing = nil
        }
        if noteEditing != nil && noteEditing != id {
            noteEditing = nil
        }
        if editingTableNodeID != nil && editingTableNodeID != id {
            commitInlineTableEdit()
        }
        if previewNoteNodeID != nil && previewNoteNodeID != id {
            previewNoteNodeID = nil
        }
        if previewCardNodeID != nil && previewCardNodeID != id {
            previewCardNodeID = nil
        }
        if id != nil {
            isRootSelected = false
            isEditingRootTitle = false
            selectedRelationID = nil
            editingRelationLabelID = nil
            selectedGroupID = nil
        }
        let changed = (selected != id)
        selected = id
        camera.armPopoverFilter()
        if !isAnyInlineEditorActive && !store.isSearchingMap {
            focused = true
        }
        if let id {
            if changed {
                Haptics.selection(enabled: app.preferences.enableHaptics)
            }
            store.focusedNodeID = id
            if store.viewMode == .split { store.focus(id) }
        }
    }

    private func toggleInlineTitleEditing(_ id: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        if editing == id {
            initialEditSeed = nil
            editing = nil
            focused = true
        } else {
            beginEditing(id)
        }
    }

    private func toggleInlineNoteEditing(_ id: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        if noteEditing == id {
            noteEditing = nil
            focused = true
        } else {
            beginInlineNoteEditing(id)
        }
    }

    private func beginInlineNoteEditing(_ id: RowID) {
        guard let node = store.tree[id] else { return }
        if editingTableNodeID != nil { commitInlineTableEdit() }
        arrowSourceID = nil
        arrowHoverStagePoint = nil
        isBoxSelecting = false
        isRootSelected = false
        isEditingRootTitle = false
        selectedRelationID = nil
        editingRelationLabelID = nil
        selectedGroupID = nil
        previewNoteNodeID = nil
        previewCardNodeID = nil
        multiSelected.removeAll()
        initialEditSeed = nil
        editing = nil
        selected = id
        store.focusedNodeID = id
        focused = false
        inlineNoteDraft = node.note ?? ""
        inlineNoteSelection = nil
        camera.armPopoverFilter()
        noteEditing = id
    }

    private func commitInlineNoteEdit(_ id: RowID, _ newNote: String, _ typedChars: Int) {
        store.setNote(id, newNote, precountedTypedChars: typedChars)
        if noteEditing == id {
            noteEditing = nil
        }
        if !isAnyInlineEditorActive && !store.isSearchingMap {
            focused = true
        }
    }

    private func beginInlineTableEditing(_ id: RowID) {
        guard !store.isLocked, let node = store.tree[id] else { return }
        arrowSourceID = nil
        arrowHoverStagePoint = nil
        isBoxSelecting = false
        isRootSelected = false
        isEditingRootTitle = false
        selectedRelationID = nil
        editingRelationLabelID = nil
        selectedGroupID = nil
        previewNoteNodeID = nil
        previewCardNodeID = nil
        multiSelected.removeAll()
        initialEditSeed = nil
        editing = nil
        noteEditing = nil
        selected = id
        store.focusedNodeID = id
        focused = false
        if let existing = node.nodeTable, !existing.isEmpty {
            inlineTableRows = existing.rows
        } else {
            let initial = [["列 1", "列 2"], ["", ""]]
            inlineTableRows = initial
            store.setNodeTable(id, table: MindMapNodeTable(rows: initial))
        }
        inlineTableActiveCell = (0, 0)
        camera.armPopoverFilter()
        editingTableNodeID = id
    }

    private func saveInlineTableDraft(for id: RowID) {
        let colCount = max(1, inlineTableRows.map(\.count).max() ?? 2)
        let normalized = inlineTableRows.map { row -> [String] in
            var padded = row
            while padded.count < colCount { padded.append("") }
            return padded
        }
        store.setNodeTable(id, table: MindMapNodeTable(rows: normalized))
    }

    private func commitInlineTableEdit() {
        if let tid = editingTableNodeID {
            saveInlineTableDraft(for: tid)
            editingTableNodeID = nil
        }
        if !isAnyInlineEditorActive && !store.isSearchingMap {
            focused = true
        }
    }

    private func applyInlineTableCellStyle(_ style: InlineRichStyleKind, for id: RowID) {
        let r = inlineTableActiveCell.row
        let c = inlineTableActiveCell.col
        guard inlineTableRows.indices.contains(r) else { return }
        while inlineTableRows[r].count <= c { inlineTableRows[r].append("") }
        let cur = inlineTableRows[r][c]
        guard !cur.isEmpty else { return }
        inlineTableRows[r][c] = InlineRichText.applyStyle(style, to: cur, utf16Range: nil).newText
        saveInlineTableDraft(for: id)
    }

    @ViewBuilder
    private func inlineTableFloatingToolbar(for id: RowID) -> some View {
        let colCount = max(1, inlineTableRows.map(\.count).max() ?? 2)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                tableBarBtn("+行") {
                    guard inlineTableRows.count < 10 else { return }
                    inlineTableRows.append(Array(repeating: "", count: colCount))
                    saveInlineTableDraft(for: id)
                }
                tableBarBtn("-行") {
                    guard inlineTableRows.count > 1 else { return }
                    inlineTableRows.removeLast()
                    inlineTableActiveCell.row = min(inlineTableActiveCell.row, inlineTableRows.count - 1)
                    saveInlineTableDraft(for: id)
                }
                tableBarBtn("+列") {
                    guard colCount < 6 else { return }
                    for i in inlineTableRows.indices {
                        inlineTableRows[i].append(i == 0 ? "列 \(colCount + 1)" : "")
                    }
                    saveInlineTableDraft(for: id)
                }
                tableBarBtn("-列") {
                    guard colCount > 1 else { return }
                    for i in inlineTableRows.indices where inlineTableRows[i].count > 1 {
                        inlineTableRows[i].removeLast()
                    }
                    inlineTableActiveCell.col = min(inlineTableActiveCell.col, colCount - 2)
                    saveInlineTableDraft(for: id)
                }
                Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 14)
                tableBarBtn("移除", tint: Color(hex: 0xFB7185)) {
                    editingTableNodeID = nil
                    store.setNodeTable(id, table: nil)
                    focused = true
                }
                Button {
                    commitInlineTableEdit()
                } label: {
                    Text("完成")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.88))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 4) {
                tableBarBtn("B", bold: true) { applyInlineTableCellStyle(.bold, for: id) }
                tableBarBtn("高亮", tint: Color(hex: 0xFBBF24)) { applyInlineTableCellStyle(.highlight, for: id) }
                tableBarBtn("红字", tint: Color(hex: 0xF87171)) { applyInlineTableCellStyle(.color(0xE5484D), for: id) }
                tableBarBtn("蓝字", tint: Color(hex: 0x60A5FA)) { applyInlineTableCellStyle(.color(0x3B82F6), for: id) }
                tableBarBtn("绿字", tint: Color(hex: 0x34D399)) { applyInlineTableCellStyle(.color(0x16A34A), for: id) }
                tableBarBtn("清除", tint: Color.white.opacity(0.7)) {
                    let r = inlineTableActiveCell.row
                    let c = inlineTableActiveCell.col
                    guard inlineTableRows.indices.contains(r), inlineTableRows[r].indices.contains(c) else { return }
                    inlineTableRows[r][c] = InlineRichText.plainDisplayText(inlineTableRows[r][c])
                    saveInlineTableDraft(for: id)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private func tableBarBtn(_ title: String, tint: Color = .white, bold: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: bold ? .heavy : .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3.5)
                .background(Color.white.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func beginEditing(_ id: RowID?, seed: String? = nil) {
        guard !store.isLocked, let id, store.tree[id] != nil else { return }
        if editingTableNodeID != nil { commitInlineTableEdit() }
        arrowSourceID = nil
        arrowHoverStagePoint = nil
        isBoxSelecting = false
        isRootSelected = false
        isEditingRootTitle = false
        selectedRelationID = nil
        editingRelationLabelID = nil
        selectedGroupID = nil
        previewNoteNodeID = nil
        previewCardNodeID = nil
        multiSelected.removeAll()
        noteEditing = nil
        selected = id
        store.focusedNodeID = id
        initialEditSeed = seed
        focused = false
        camera.armPopoverFilter()
        editing = id
    }

    private func commitEdit(_ id: RowID, _ newText: String, _ typedChars: Int) {
        store.setContent(id, newText, precountedTypedChars: typedChars)
        initialEditSeed = nil
        if editing == id {
            editing = nil
        }
        if !isAnyInlineEditorActive && !store.isSearchingMap {
            focused = true
        }
    }

    // MARK: - Camera Framing, Focal Zoom & Minimap Navigation

    private func frameInitialViewport(layout: MindMapLayout.Result, viewportSize: CGSize) {
        if store.tree.nodes.count > 180 {
            camera.fitStageBounds(layout.bounds, viewportSize: viewportSize, padding: 56, maxFitScale: 0.92)
            store.mapZoomScale = camera.scale
        } else {
            let rootRect = layout.frames[store.hoisted]?.rect ?? layout.frames[nil]?.rect ?? layout.bounds
            camera.centerOnStagePoint(CGPoint(x: rootRect.midX, y: rootRect.midY), targetScale: camera.scale, viewportSize: viewportSize)
        }
        camera.performCrispSettle(
            viewportSize: viewportSize,
            layoutGeneration: sceneGraph.layoutGeneration,
            paintGeneration: sceneGraph.paintGeneration
        )
    }

    private func scrollNodeIntoComfortZone(
        _ nodeID: RowID,
        in layout: MindMapLayout.Result,
        viewportSize: CGSize,
        centerAlways: Bool
    ) {
        guard let f = layout.frames[nodeID] else { return }
        let screenRect = camera.stageToScreen(f.rect)
        let comfort = CGRect(origin: .zero, size: viewportSize).insetBy(dx: 60, dy: 80)
        if centerAlways || !comfort.contains(CGPoint(x: screenRect.midX, y: screenRect.midY)) {
            camera.centerOnStagePoint(f.center, viewportSize: viewportSize)
            camera.performCrispSettle(
                viewportSize: viewportSize,
                layoutGeneration: sceneGraph.layoutGeneration,
                paintGeneration: sceneGraph.paintGeneration
            )
        }
    }

    private func applyButtonFocalZoom(factor: CGFloat, anchorInViewport: CGPoint, viewportSize: CGSize) {
        camera.zoomBy(factor: factor, anchorInViewport: anchorInViewport)
        store.mapZoomScale = camera.scale
        camera.performCrispSettle(
            viewportSize: viewportSize,
            layoutGeneration: sceneGraph.layoutGeneration,
            paintGeneration: sceneGraph.paintGeneration
        )
    }

    private func resetZoom(anchorInViewport: CGPoint, viewportSize: CGSize) {
        camera.applyFocalZoom(newScale: 1.0, anchorInViewport: anchorInViewport)
        store.mapZoomScale = camera.scale
        camera.performCrispSettle(
            viewportSize: viewportSize,
            layoutGeneration: sceneGraph.layoutGeneration,
            paintGeneration: sceneGraph.paintGeneration
        )
    }

    private func centerRootNode(in layout: MindMapLayout.Result, viewportSize: CGSize) {
        let rootRect = layout.frames[store.hoisted]?.rect ?? layout.frames[nil]?.rect ?? layout.bounds
        camera.centerOnStagePoint(CGPoint(x: rootRect.midX, y: rootRect.midY), viewportSize: viewportSize)
        camera.performCrispSettle(
            viewportSize: viewportSize,
            layoutGeneration: sceneGraph.layoutGeneration,
            paintGeneration: sceneGraph.paintGeneration
        )
    }

    private func fitToViewport(viewportSize: CGSize, layoutBounds: CGRect) {
        camera.fitStageBounds(layoutBounds, viewportSize: viewportSize, padding: 52, maxFitScale: 1.25)
        store.mapZoomScale = camera.scale
        camera.performCrispSettle(
            viewportSize: viewportSize,
            layoutGeneration: sceneGraph.layoutGeneration,
            paintGeneration: sceneGraph.paintGeneration
        )
    }

    private func jumpFromMinimap(to stagePoint: CGPoint, viewportSize: CGSize) {
        camera.centerOnStagePoint(stagePoint, viewportSize: viewportSize)
        camera.performCrispSettle(
            viewportSize: viewportSize,
            layoutGeneration: sceneGraph.layoutGeneration,
            paintGeneration: sceneGraph.paintGeneration
        )
    }

    // MARK: - Top Mode Banner, Minimap/Zoom Pill & Bottom Dock

    @ViewBuilder
    private func topModeBannerOverlay(searchMatchesList: [RowID], isDarkCanvas: Bool) -> some View {
        if store.isSearchingMap || store.isRecallMode || arrowSourceID != nil || isBoxSelecting {
            NativeGlassContainer(spacing: 8) {
                VStack(spacing: 8) {
                    if store.isSearchingMap {
                        mapSearchOverlay(matches: searchMatchesList, isDarkCanvas: isDarkCanvas)
                    }
                    if store.isRecallMode {
                        recallModeBanner(isDarkCanvas: isDarkCanvas)
                    }
                    if arrowSourceID != nil || isBoxSelecting {
                        activeModeBanner(isDarkCanvas: isDarkCanvas)
                    }
                }
            }
            .padding(.top, app.openDocumentTabIDs.count > 1 ? 52 : 12)
            .padding(.horizontal, 16)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func bottomTrailingControlOverlay(
        layout: MindMapLayout.Result,
        visibleStage: CGRect,
        viewportSize: CGSize,
        isDarkCanvas: Bool,
        showEditingBar: Bool
    ) -> some View {
        let miniPad = CGPoint(x: 64, y: 64)
        let miniNatural = CGSize(width: layout.bounds.width + miniPad.x * 2, height: layout.bounds.height + miniPad.y * 2)
        let shiftedVis = visibleStage.offsetBy(dx: miniPad.x, dy: miniPad.y)

        return HStack(alignment: .bottom, spacing: 10) {
            if store.showMinimap {
                MindMapMinimapView(
                    layout: layout,
                    naturalSize: miniNatural,
                    margin: miniPad,
                    visibleRect: shiftedVis,
                    palette: resolvedPalette,
                    selected: selected
                ) { tappedPoint in
                    let stagePt = CGPoint(x: tappedPoint.x - miniPad.x, y: tappedPoint.y - miniPad.y)
                    jumpFromMinimap(to: stagePt, viewportSize: viewportSize)
                }
                .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
            }

            NativeGlassContainer(spacing: 6) {
                floatingZoomPill(
                    layout: layout,
                    viewportSize: viewportSize,
                    isDarkCanvas: isDarkCanvas
                )
            }
        }
        .padding(.trailing, 14)
        .padding(.bottom, showEditingBar ? 114 : 18)
        .animation(.snappy(duration: 0.2), value: showEditingBar)
    }

    @ViewBuilder
    private func bottomDockOverlay(isDarkCanvas: Bool, showEditingBar: Bool) -> some View {
        if store.heatmap || showEditingBar {
            NativeGlassContainer(spacing: 8) {
                VStack(spacing: 8) {
                    if store.heatmap {
                        legend(isDarkCanvas: isDarkCanvas)
                    }
                    if showEditingBar {
                        MindMapBottomBar(
                            store: store,
                            selected: selected,
                            isRootSelected: isRootSelected,
                            multiSelected: Array(multiSelected).sorted(),
                            isEditingTitleInline: selected != nil && editing == selected,
                            isEditingNoteInline: selected != nil && noteEditing == selected,
                            isLinkingArrow: arrowSourceID != nil,
                            isBoxSelecting: isBoxSelecting,
                            onAddChild: {
                                if let selected {
                                    quickAddChildNode(under: selected)
                                } else {
                                    quickAddRootChildNode()
                                }
                            },
                            onAddSiblingAfter: {
                                if let selected {
                                    quickAddSiblingNode(after: selected)
                                }
                            },
                            onToggleInlineTitle: toggleInlineTitleEditing,
                            onToggleInlineNote: toggleInlineNoteEditing,
                            onStartArrowLink: { id in
                                startArrowLink(from: id)
                            },
                            onCancelModes: {
                                cancelTransientModes(clearMultiSelect: true)
                            },
                            onToggleBoxSelect: {
                                if isBoxSelecting {
                                    isBoxSelecting = false
                                    marqueeStartStage = nil
                                    marqueeCurrentStage = nil
                                } else {
                                    enableExplicitBoxSelect()
                                }
                            },
                            onGroupCurrentBranch: createBranchGroup,
                            onCreateSummaryBrace: createSummaryBrace,
                            onGroupSelectedNodes: { ids, kind in
                                createGroupForSelectedNodes(ids, kind: kind)
                            },
                            onBatchMakeCardsForSelected: { ids in
                                store.batchMakeCards(nodeIDs: ids)
                            },
                            onDeleteSelectedNodes: { ids in
                                editing = nil
                                noteEditing = nil
                                store.deleteMany(ids)
                                multiSelected.removeAll()
                                selected = nil
                                store.focusedNodeID = nil
                            },
                            onPickImage: { id in
                                imageTargetNodeID = id
                                isPickingImage = true
                            },
                            onEditTable: { id in
                                beginInlineTableEditing(id)
                            },
                            onDelete: { id in
                                deleteNodeBranch(id)
                            }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .animation(.snappy(duration: 0.2), value: showEditingBar)
        }
    }

    private func mapSearchOverlay(matches: [RowID], isDarkCanvas: Bool) -> some View {
        let count = matches.count
        let currentIndex = count == 0 ? 0 : min(store.mapSearchIndex + 1, count)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextField("搜索导图节点或备注…", text: $store.mapSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .frame(minWidth: 120, maxWidth: 210)
                    .focused($isSearchFieldFocused)
                    .onSubmit {
                        store.stepSearchMatch(1)
                    }

                if !store.mapSearchQuery.isEmpty {
                    Text("\(currentIndex)/\(count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(count == 0 ? Color.red : Color.secondary)
                }

                Button {
                    store.stepSearchMatch(-1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(count == 0)
                .help("上一个匹配")

                Button {
                    store.stepSearchMatch(1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(count == 0)
                .help("下一个匹配")

                if !store.isLocked {
                    Button {
                        withAnimation(.snappy(duration: 0.16)) {
                            showMapReplaceRow.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.2.squarepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(showMapReplaceRow ? Color.accentColor : Color.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help("展开/收起批量查找替换")
                }

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showMapReplaceRow = false
                        store.isSearchingMap = false
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("关闭搜索")
            }

            if showMapReplaceRow && !store.isLocked {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    TextField("替换为…", text: $mapReplaceText)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .frame(minWidth: 110, maxWidth: 180)

                    Button("替换全部") {
                        let query = store.mapSearchQuery
                        guard !query.isEmpty, !matches.isEmpty else { return }
                        var totalReplaced = 0
                        var nodesUpdated = 0
                        for nid in matches {
                            guard let node = store.tree[nid] else { continue }
                            let res = InlineRichText.replaceAll(in: node.content, find: query, replaceWith: mapReplaceText)
                            if res.replacements > 0 {
                                store.setContent(nid, res.result)
                                totalReplaced += res.replacements
                                nodesUpdated += 1
                            }
                        }
                        if totalReplaced > 0 {
                            app.info("已在 \(nodesUpdated) 个节点中替换 \(totalReplaced) 处（支持 ⌘Z 撤销）")
                        } else {
                            app.info("当前命中节点正文中无可替换项")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .disabled(store.mapSearchQuery.isEmpty || count == 0)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .nativeGlassSurface(
            in: RoundedRectangle(cornerRadius: showMapReplaceRow ? 16 : 24, style: .continuous),
            interactive: true,
            overDarkCanvas: isDarkCanvas
        )
    }

    private func recallModeBanner(isDarkCanvas: Bool) -> some View {
        let total = store.recallTotalNodeCount
        let revealed = min(store.revealedRecallNodes.count, total)
        return HStack(spacing: 10) {
            Image(systemName: "eye.slash.fill")
                .font(.caption.weight(.bold))
            Text("背诵自测 · 已揭晓 \(revealed)/\(total)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()

            Divider().frame(height: 12)

            Button {
                recallWeakOnly.toggle()
            } label: {
                Text(recallWeakOnly ? "仅遮薄弱 ✓" : "仅遮薄弱")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(recallWeakOnly ? Color.orange : Color.primary)
            }
            .buttonStyle(.plain)
            .help("开启后仅遮挡未掌握/薄弱分支，跳过已掌握节点")

            Button("全部揭晓") {
                store.revealAllRecallNodes()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)

            Button("重新遮盖") {
                lastRevealedRecallNodeID = nil
                store.maskAllRecallNodes()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)

            Button("退出") {
                withAnimation(.easeOut(duration: 0.18)) {
                    lastRevealedRecallNodeID = nil
                    store.isRecallMode = false
                }
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .nativeGlassSurface(in: Capsule(), interactive: true, overDarkCanvas: isDarkCanvas)
    }

    private func gradeRecallNodeInline(_ nodeID: RowID, rating: Rating) {
        guard let db = app.database else { return }
        do {
            var cardID = try ReviewAnalyticsSupport.primaryCardID(database: db, forNodeID: nodeID)
            if cardID == nil {
                store.toggleBranchCard(nodeID)
                cardID = try ReviewAnalyticsSupport.primaryCardID(database: db, forNodeID: nodeID)
            }
            if let cid = cardID {
                let scheduler = FSRSScheduler(parameters: app.settings.fsrsParameters())
                _ = try app.review.grade(cardID: cid, rating: rating, scheduler: scheduler, now: .now)
                let label: String = switch rating {
                case .again, .hard: "困难（稍后重点复测）"
                case .good: "一般（已记入 FSRS 调度）"
                case .easy: "简单（已提升掌握度）"
                }
                app.info("原地评分：\(label)")
                Haptics.softTap(enabled: app.preferences.enableHaptics)
            }
        } catch {
            app.show(error)
        }
        lastRevealedRecallNodeID = nil
    }

    private func activeModeBanner(isDarkCanvas: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: arrowSourceID != nil ? "point.topleft.down.curvedto.point.bottomright.up" : "selection.pin.in.out")
                .font(.caption.weight(.bold))
                .foregroundStyle(arrowSourceID != nil ? .orange : MindMapCanvas.selectionSkyBlue)
            Text(arrowSourceID != nil
                 ? "移动光标预览曲线，点击目标节点完成连接（连接后可拖拽控制点并编辑文字）"
                 : "拖拽蓝色选框圈选多个节点（松开后可添加外框/概要或批量制卡）")
                .font(.caption.weight(.semibold))
            Button("取消") {
                cancelTransientModes(clearMultiSelect: false)
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .nativeGlassSurface(in: Capsule(), interactive: true, overDarkCanvas: isDarkCanvas)
    }

    private func floatingZoomPill(
        layout: MindMapLayout.Result,
        viewportSize: CGSize,
        isDarkCanvas: Bool
    ) -> some View {
        let centerAnchor = CGPoint(x: viewportSize.width * 0.5, y: viewportSize.height * 0.5)
        let maxPillHeight = max(220, viewportSize.height - 210)
        let content = VStack(spacing: 2) {
            Button {
                applyButtonFocalZoom(factor: 1.15, anchorInViewport: centerAnchor, viewportSize: viewportSize)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .keyboardShortcut("=", modifiers: .command)
            .fastHoverTooltip("放大画布 (⌘+)", edge: .leading)

            Button {
                resetZoom(anchorInViewport: centerAnchor, viewportSize: viewportSize)
            } label: {
                Text("\(Int((camera.scale * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.85))
                    .frame(width: 34, height: 22)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut("0", modifiers: .command)
            .fastHoverTooltip("重置 100% 缩放", edge: .leading)

            Button {
                applyButtonFocalZoom(factor: 1 / 1.15, anchorInViewport: centerAnchor, viewportSize: viewportSize)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .keyboardShortcut("-", modifiers: .command)
            .fastHoverTooltip("缩小画布 (⌘-)", edge: .leading)

            Divider().frame(width: 16)

            Button {
                centerRootNode(in: layout, viewportSize: viewportSize)
            } label: {
                Image(systemName: "scope")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("居中中心主题", edge: .leading)

            Button {
                fitToViewport(viewportSize: viewportSize, layoutBounds: layout.bounds)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("适应屏幕显示全部", edge: .leading)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    store.showMinimap.toggle()
                }
            } label: {
                Image(systemName: "map")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(store.showMinimap ? Color.accentColor : Color.primary)
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("全局缩略小地图", edge: .leading)

            Divider().frame(width: 16)

            Button {
                guard !store.isLocked else { return }
                let centerStage = camera.screenToStage(CGPoint(
                    x: viewportSize.width * 0.5 + CGFloat.random(in: -36...36),
                    y: viewportSize.height * 0.42 + CGFloat.random(in: -28...28)
                ))
                let topic = MindMapFloatingTopic(
                    documentID: store.documentID,
                    title: "悬浮主题 \(floatingTopics.count + 1)",
                    stageX: Double(centerStage.x),
                    stageY: Double(centerStage.y)
                )
                floatingTopics.append(topic)
                FloatingTopicStore.save(floatingTopics, documentID: store.documentID)
                app.info("已创建悬浮主题，可自由拖动定位或点击编辑")
            } label: {
                Image(systemName: "pin.circle")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("新建悬浮主题", edge: .leading)

            Button {
                showTagFilterBar.toggle()
                if !showTagFilterBar { activeTagFilter = nil }
            } label: {
                Image(systemName: "number.circle")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(showTagFilterBar || activeTagFilter != nil ? Color(hex: 0x4F46E5) : Color.primary)
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("#标签 筛选高亮", edge: .leading)

            Button {
                bookmarkedNodeIDs = MindMapBookmarkStore.load(documentID: store.documentID)
                showBookmarksPopover.toggle()
            } label: {
                Image(systemName: "bookmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(showBookmarksPopover ? Color.orange : Color.primary)
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("章节书签定位", edge: .leading)
            .popover(isPresented: $showBookmarksPopover) {
                MindMapBookmarksPopover(
                    documentID: store.documentID,
                    tree: store.tree,
                    selectedNodeID: selected,
                    bookmarkedIDs: $bookmarkedNodeIDs
                ) { targetID in
                    showBookmarksPopover = false
                    selectNodeInstant(targetID)
                    scrollNodeIntoComfortZone(targetID, in: layout, viewportSize: viewportSize, centerAlways: true)
                }
            }

            Button {
                if activeStyleBrush != nil {
                    activeStyleBrush = nil
                } else if let sel = selected, let node = store.tree[sel] {
                    activeStyleBrush = MindMapStyleBrush(from: node)
                    app.info("格式刷已启用：点击任意节点刷入样式，再次点击退出")
                } else {
                    app.info("请先选中一个节点以吸取样式")
                }
            } label: {
                Image(systemName: "paintbrush.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(activeStyleBrush != nil ? Color.accentColor : Color.primary)
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("节点格式刷", edge: .leading)

            Button {
                isAnnotatingCanvas.toggle()
            } label: {
                Image(systemName: "pencil.tip.crop.circle")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isAnnotatingCanvas ? Color.orange : Color.primary)
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("手写批注层", edge: .leading)

            Button {
                isPresenting.toggle()
                if isPresenting {
                    presentationIndex = 0
                    let ordered = store.tree.visibleRows(hoisted: store.hoisted).map(\.id)
                    if let first = ordered.first {
                        selectNodeInstant(first)
                        scrollNodeIntoComfortZone(first, in: layout, viewportSize: viewportSize, centerAlways: true)
                    }
                }
            } label: {
                Image(systemName: isPresenting ? "stop.circle.fill" : "play.rectangle")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isPresenting ? Color.red : Color.primary)
                    .frame(width: 30, height: 26)
                    .contentShape(Circle())
            }
            .fastHoverTooltip("导图演说复盘", edge: .leading)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
        .padding(.horizontal, 2)

        return Group {
            if viewportSize.height < 560 {
                ScrollView(.vertical, showsIndicators: false) {
                    content
                }
                .frame(maxHeight: maxPillHeight)
                .fixedSize(horizontal: true, vertical: false)
            } else {
                content
            }
        }
        .nativeGlassSurface(in: Capsule(), interactive: true, overDarkCanvas: isDarkCanvas)
    }

    private var rootTitle: String {
        if let h = store.hoisted, let n = store.tree[h] {
            let t = ClozeRenderer.plainText(n.content)
            return t.isEmpty ? "未命名" : t
        }
        return store.title.isEmpty ? "未命名导图" : store.title
    }

    // MARK: - Marquee & Grouping Helpers

    private var marqueeStageRect: CGRect? {
        guard let s = marqueeStartStage, let c = marqueeCurrentStage else { return nil }
        return CGRect(
            x: min(s.x, c.x),
            y: min(s.y, c.y),
            width: abs(c.x - s.x),
            height: abs(c.y - s.y)
        )
    }

    private func beginOrUpdateMarquee(originStage: CGPoint, currentStage: CGPoint, additive: Bool) {
        if !isDirectMarqueeDragging {
            isDirectMarqueeDragging = true
            isRootSelected = false
            selectedRelationID = nil
            editingRelationLabelID = nil
            selectedGroupID = nil
            if additive {
                var seed = multiSelected
                if seed.isEmpty, let sel = selected { seed.insert(sel) }
                marqueeAdditiveBase = seed
            } else {
                marqueeAdditiveBase = []
            }
        }
        marqueeStartStage = originStage
        marqueeCurrentStage = currentStage
    }

    private func finishMarquee(
        originStage: CGPoint,
        currentStage: CGPoint,
        in layout: MindMapLayout.Result,
        additive: Bool
    ) {
        marqueeStartStage = originStage
        marqueeCurrentStage = currentStage
        let finalSet = marqueeAdditiveBase.union(marqueeSelectedNodes(in: layout, active: true))
        let hits = Array(finalSet).sorted()
        isDirectMarqueeDragging = false
        marqueeAdditiveBase = []
        marqueeStartStage = nil
        marqueeCurrentStage = nil
        commitMarqueeSelection(hits, additive: additive)
    }

    private func marqueeSelectedNodes(in layout: MindMapLayout.Result, active: Bool) -> Set<RowID> {
        guard active, let rect = marqueeStageRect, rect.width > 3 || rect.height > 3 else { return [] }
        var hits = Set<RowID>()
        for key in layout.collectVisibleKeys(intersecting: rect) {
            guard let id = key, let frame = layout.frames[key] else { continue }
            if frame.rect.intersects(rect) {
                hits.insert(id)
            }
        }
        return hits
    }

    private func commitMarqueeSelection(_ hits: [RowID], additive: Bool) {
        if hits.count == 1, let single = hits.first {
            multiSelected.removeAll()
            selectNodeInstant(single)
        } else if hits.count > 1 {
            Haptics.selection(enabled: app.preferences.enableHaptics)
            isRootSelected = false
            selectedRelationID = nil
            editingRelationLabelID = nil
            selectedGroupID = nil
            selected = hits.first
            multiSelected = Set(hits)
            if !isAnyInlineEditorActive && !store.isSearchingMap {
                focused = true
            }
        } else if !additive {
            multiSelected.removeAll()
            selectNodeInstant(nil)
        }
    }

    private func createGroupForSelectedNodes(_ nodeIDs: [RowID], kind: MindMapGroup.Kind) {
        guard !nodeIDs.isEmpty else { return }
        let group = MindMapGroup(
            nodeIDs: nodeIDs,
            includeSubtrees: false,
            title: kind == .summary ? "" : "外框描述",
            color: kind == .summary ? .gray : .blue,
            kind: kind
        )
        store.upsertGroup(group)
        multiSelected.removeAll()
        selected = nil
        isRootSelected = false
        selectedRelationID = nil
        selectedGroupID = group.id
        editingGroupID = group.id
        camera.armPopoverFilter()
    }

    private func createBranchGroup(for id: RowID) {
        let group = MindMapGroup(
            nodeIDs: [id],
            includeSubtrees: true,
            title: "外框描述",
            color: .blue,
            kind: .boundary
        )
        store.upsertGroup(group)
        selected = nil
        isRootSelected = false
        selectedRelationID = nil
        selectedGroupID = group.id
        editingGroupID = group.id
        camera.armPopoverFilter()
    }

    private func createSummaryBrace(for id: RowID) {
        let targets = store.tree.hasChildren(id) ? store.tree.children(of: id) : [id]
        let group = MindMapGroup(
            nodeIDs: targets.isEmpty ? [id] : targets,
            includeSubtrees: true,
            title: "",
            color: .gray,
            kind: .summary
        )
        store.upsertGroup(group)
        selected = nil
        isRootSelected = false
        selectedRelationID = nil
        selectedGroupID = group.id
        editingGroupID = group.id
        camera.armPopoverFilter()
    }

    private func handleDeleteSelection() {
        guard !store.isLocked, !isAnyInlineEditorActive, !store.isSearchingMap else { return }
        if let gid = selectedGroupID {
            selectedGroupID = nil
            editingGroupID = nil
            store.deleteGroup(id: gid)
            return
        }
        if let relID = selectedRelationID {
            selectedRelationID = nil
            editingRelationLabelID = nil
            store.deleteRelation(id: relID)
            return
        }
        if multiSelected.count > 1 {
            store.deleteMany(Array(multiSelected))
            multiSelected.removeAll()
            selected = nil
            store.focusedNodeID = nil
            return
        }
        if let t = selected {
            deleteNodeBranch(t)
        }
    }

    // MARK: - Export (PNG / Vector PDF) & Native Share

    private func makeExportCanvas(
        layout: MindMapLayout.Result,
        exportRoot: RowID? = nil,
        exportTitle: String? = nil,
        transparentBackground: Bool = false
    ) -> MindMapCanvas {
        MindMapCanvas(
            tree: store.tree,
            root: exportRoot ?? store.hoisted,
            rootTitle: exportTitle ?? rootTitle,
            structure: store.mapStructure,
            theme: store.mapTheme,
            nodeShape: store.mapNodeShape,
            edgeStyle: store.mapEdge,
            lineFinish: store.mapLineFinish,
            rainbowScheme: store.mapRainbowScheme,
            branchColorMode: store.mapBranchColorMode,
            layoutMode: store.mapLayoutMode,
            customBackgroundHex: store.mapBackgroundHex,
            showNotes: store.mapShowNotes,
            uniformWidth: store.mapUniformWidth,
            compact: store.mapCompact,
            relations: store.mapRelations,
            groups: store.mapGroups,
            mastery: store.mastery,
            heatmap: store.heatmap,
            showGrid: false,
            precomputedLayout: layout,
            visibleCanvasRect: nil,
            drawsBackground: !transparentBackground,
            canvasMargin: MindMapCanvas.compactMargin
        )
    }

    private func renderPNGData(
        layout: MindMapLayout.Result,
        exportRoot: RowID? = nil,
        exportTitle: String? = nil,
        transparentBackground: Bool = false,
        preferredScale: CGFloat = 2.0
    ) -> Data? {
        let renderer = ImageRenderer(
            content: makeExportCanvas(
                layout: layout,
                exportRoot: exportRoot,
                exportTitle: exportTitle,
                transparentBackground: transparentBackground
            )
        )
        let cm = MindMapCanvas.compactMargin
        let naturalMax = max(
            layout.bounds.width + cm.x * 2,
            layout.bounds.height + cm.y * 2,
            1
        )
        renderer.scale = min(preferredScale, max(0.35, 14_000.0 / naturalMax))
        #if os(macOS)
        return renderer.nsImage.flatMap { image -> Data? in
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .png, properties: [:])
        }
        #else
        return renderer.uiImage?.pngData()
        #endif
    }

    private func renderVectorPDFData(
        layout: MindMapLayout.Result,
        exportRoot: RowID? = nil,
        exportTitle: String? = nil
    ) -> Data? {
        let renderer = ImageRenderer(
            content: makeExportCanvas(
                layout: layout,
                exportRoot: exportRoot,
                exportTitle: exportTitle,
                transparentBackground: false
            )
        )
        let pdfData = NSMutableData()
        renderer.render { size, renderInContext in
            var mediaBox = CGRect(
                origin: .zero,
                size: CGSize(width: max(size.width, 100), height: max(size.height, 100))
            )
            guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
                  let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return }
            pdfContext.beginPDFPage(nil)
            renderInContext(pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
        }
        return pdfData.length > 0 ? (pdfData as Data) : nil
    }

    private func executeVisualExport(_ cfg: MindMapVisualExportConfig, fullLayout: MindMapLayout.Result) {
        let targetRoot: RowID? = (cfg.scope == .selectedBranch) ? selected : store.hoisted
        let targetTitle: String = {
            if cfg.scope == .selectedBranch, let sid = selected {
                let lbl = MindMapCanvas.nodeLabel(sid, in: store.tree).trimmingCharacters(in: .whitespacesAndNewlines)
                return lbl.isEmpty ? rootTitle : lbl
            }
            return rootTitle
        }()
        let targetLayout: MindMapLayout.Result = {
            if cfg.scope == .selectedBranch, let sid = selected {
                return MindMapCanvas.computeLayout(
                    tree: store.tree,
                    root: sid,
                    rootTitle: targetTitle,
                    structure: store.mapStructure,
                    theme: store.mapTheme,
                    nodeShape: store.mapNodeShape,
                    rainbowScheme: store.mapRainbowScheme,
                    branchColorMode: store.mapBranchColorMode,
                    layoutMode: store.mapLayoutMode,
                    groups: store.mapGroups,
                    showNotes: store.mapShowNotes,
                    uniformWidth: store.mapUniformWidth,
                    compact: store.mapCompact
                )
            }
            return fullLayout
        }()

        switch cfg.format {
        case .png:
            guard let data = renderPNGData(
                layout: targetLayout,
                exportRoot: targetRoot,
                exportTitle: targetTitle,
                transparentBackground: cfg.transparentBackground,
                preferredScale: cfg.scale
            ) else { return }
            exportContentType = .png
            exportFilename = "\(TransferController.sanitize(targetTitle)).png"
            exportDocument = BinaryExportDocument(data: data)
            isExporting = true
        case .pdf:
            guard let data = renderVectorPDFData(
                layout: targetLayout,
                exportRoot: targetRoot,
                exportTitle: targetTitle
            ) else { return }
            exportContentType = .pdf
            exportFilename = "\(TransferController.sanitize(targetTitle)).pdf"
            exportDocument = BinaryExportDocument(data: data)
            isExporting = true
        }
    }

    private func exportPNG(layout: MindMapLayout.Result) {
        visualExportFormat = .png
    }

    private func exportPDF(layout: MindMapLayout.Result) {
        visualExportFormat = .pdf
    }

    private func sharePNG(layout: MindMapLayout.Result) {
        guard let data = renderPNGData(layout: layout) else { return }
        let safeName = TransferController.sanitize(rootTitle)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).png")
        do {
            try data.write(to: url, options: .atomic)
            store.sharedPNGURL = url
            #if os(iOS)
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
               var top = scene.keyWindow?.rootViewController {
                while let presented = top.presentedViewController { top = presented }
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                if let pop = activity.popoverPresentationController {
                    pop.sourceView = top.view
                    pop.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
                }
                top.present(activity, animated: true)
            }
            #elseif os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            #endif
        } catch {
            store.reportError(error)
        }
    }

    private func legend(isDarkCanvas: Bool) -> some View {
        HStack(spacing: 12) {
            ForEach([MasteryLevel.fresh, .learning, .weak, .mastered], id: \.self) { level in
                HStack(spacing: 4) {
                    Circle().fill(level.color).frame(width: 7, height: 7)
                    Text(level.label).font(.caption2)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .nativeGlassSurface(in: Capsule(), interactive: false, overDarkCanvas: isDarkCanvas)
    }

    // MARK: - Keyboard Navigation

    private func handleKey(_ press: KeyPress, layout: MindMapLayout.Result) -> KeyPress.Result {
        if isSearchFieldFocused {
            if press.key == .escape {
                isSearchFieldFocused = false
                store.isSearchingMap = false
                focused = true
                return .handled
            }
            return .ignored
        }
        if isAnyInlineEditorActive {
            if press.key == .escape {
                editing = nil
                isEditingRootTitle = false
                noteEditing = nil
                if editingTableNodeID != nil { commitInlineTableEdit() }
                editingRelationLabelID = nil
                editingGroupID = nil
                focused = true
                return .handled
            }
            return .ignored
        }
        if press.key == .escape,
           (arrowSourceID != nil || isBoxSelecting || selectedRelationID != nil || selectedGroupID != nil || isRootSelected || !multiSelected.isEmpty || store.isSearchingMap || store.isRecallMode) {
            cancelTransientModes(clearMultiSelect: true)
            selectedRelationID = nil
            selectedGroupID = nil
            editingGroupID = nil
            isRootSelected = false
            if store.isSearchingMap { store.isSearchingMap = false }
            else if store.isRecallMode { store.isRecallMode = false }
            return .handled
        }

        if let gid = selectedGroupID {
            switch press.key {
            case .delete, .deleteForward:
                selectedGroupID = nil
                editingGroupID = nil
                store.deleteGroup(id: gid)
                return .handled
            case .return, .space:
                editingGroupID = gid
                focused = false
                return .handled
            default:
                break
            }
        }

        if let relID = selectedRelationID {
            switch press.key {
            case .delete, .deleteForward:
                selectedRelationID = nil
                editingRelationLabelID = nil
                store.deleteRelation(id: relID)
                return .handled
            case .return, .space:
                editingRelationLabelID = relID
                focused = false
                return .handled
            default:
                break
            }
        }

        let target = selected
        let command = press.modifiers.contains(.command)
        let option = press.modifiers.contains(.option)

        if command {
            let lower = press.characters.lowercased()
            if lower == "z" {
                guard !store.isLocked else { return .handled }
                if press.modifiers.contains(.shift) {
                    store.redo()
                } else {
                    store.undo()
                }
                return .handled
            }
            if lower == "f" {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.isSearchingMap.toggle()
                }
                return .handled
            }
            if lower == "c", let t = target, let node = store.tree[t] {
                copyStringToPasteboard(InlineRichText.plainDisplayText(node.content))
                app.info("已复制主题内容")
                return .handled
            }
            if lower == "x", let t = target, !store.isLocked {
                if let node = store.tree[t] {
                    copyStringToPasteboard(InlineRichText.plainDisplayText(node.content))
                }
                deleteNodeBranch(t)
                return .handled
            }
            if lower == "v", !store.isLocked {
                #if os(macOS)
                let pasted = NSPasteboard.general.string(forType: .string) ?? ""
                #else
                let pasted = UIPasteboard.general.string ?? ""
                #endif
                let trimmed = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let inserted = (try? ClipboardTreeBuilder.insertParsedText(
                        trimmed,
                        into: app.outline,
                        documentID: store.documentID,
                        parentID: target ?? store.hoisted
                    )) ?? 0
                    if inserted > 0 {
                        app.info("已粘贴生成 \(inserted) 个节点")
                    }
                }
                return .handled
            }
            if lower == "d", let t = target, !store.isLocked {
                store.duplicate(t)
                return .handled
            }
            if lower == "k", let t = target, !store.isLocked {
                store.toggleBranchCard(t)
                return .handled
            }
            if (press.characters == "." || press.characters == "/"), let t = target {
                toggleCollapsedPreservingAnchor(t, in: layout)
                return .handled
            }
        }

        if press.characters == "/", !command, !option, let t = target {
            toggleCollapsedPreservingAnchor(t, in: layout)
            return .handled
        }

        switch press.key {
        case .tab:
            guard !store.isLocked else { return .handled }
            isRootSelected = false
            store.insertChild(of: target ?? store.hoisted)
            return .handled
        case .return:
            guard !store.isLocked else { return .handled }
            if command, let t = target { store.toggleDone(ids: [t]); return .handled }
            if press.modifiers.contains(.shift), let t = target { toggleInlineNoteEditing(t); return .handled }
            isRootSelected = false
            if let t = target { store.insertSibling(after: t) } else { store.insertChild(of: store.hoisted) }
            return .handled
        case .space:
            if store.isRecallMode, let t = target {
                store.toggleRecallReveal(t)
                return .handled
            }
            guard !store.isLocked else { return .handled }
            if isRootSelected && store.hoisted == nil {
                focused = false
                isEditingRootTitle = true
                return .handled
            }
            beginEditing(target)
            return .handled
        case .delete, .deleteForward:
            guard !store.isLocked else { return .handled }
            if multiSelected.count > 1 {
                store.deleteMany(Array(multiSelected))
                multiSelected.removeAll()
                selected = nil
                store.focusedNodeID = nil
            } else if let t = target {
                deleteNodeBranch(t)
            }
            return .handled
        case .leftArrow:
            if let t = target {
                let next = horizontalNeighbour(of: t, towardsRight: false, layout: layout)
                selectNodeInstant(next)
                scrollNodeIntoComfortZone(next, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
            } else if let leftChild = firstRootChild(in: layout, towardsRight: false) {
                isRootSelected = false
                selectNodeInstant(leftChild)
                scrollNodeIntoComfortZone(leftChild, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
            }
            return .handled
        case .rightArrow:
            if let t = target {
                let next = horizontalNeighbour(of: t, towardsRight: true, layout: layout)
                selectNodeInstant(next)
                scrollNodeIntoComfortZone(next, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
            } else if let rightChild = firstRootChild(in: layout, towardsRight: true) ?? store.tree.children(of: store.hoisted).first {
                isRootSelected = false
                selectNodeInstant(rightChild)
                scrollNodeIntoComfortZone(rightChild, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
            }
            return .handled
        case .upArrow:
            if option, !store.isLocked, let t = target, let prev = store.tree.previousSibling(of: t) {
                store.move(t, to: .before(prev))
                scrollNodeIntoComfortZone(t, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
                return .handled
            }
            if let t = target, let next = spatialVerticalNeighbour(of: t, upwards: true, layout: layout) {
                selectNodeInstant(next)
                scrollNodeIntoComfortZone(next, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
            }
            return .handled
        case .downArrow:
            if option, !store.isLocked, let t = target, let nextSib = store.tree.nextSibling(of: t) {
                store.move(t, to: .after(nextSib))
                scrollNodeIntoComfortZone(t, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
                return .handled
            }
            if let t = target, let next = spatialVerticalNeighbour(of: t, upwards: false, layout: layout) {
                selectNodeInstant(next)
                scrollNodeIntoComfortZone(next, in: layout, viewportSize: lastKnownViewportSize, centerAlways: false)
            }
            return .handled
        case .escape:
            isRootSelected = false
            selectedRelationID = nil
            selectedGroupID = nil
            activeStyleBrush = nil
            isPresenting = false
            multiSelected.removeAll()
            selected = nil
            return .handled
        default:
            if !store.isLocked,
               !command,
               !press.modifiers.contains(.control),
               !option,
               !press.characters.isEmpty,
               press.characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
                if let t = target {
                    beginEditing(t, seed: press.characters)
                    return .handled
                }
            }
            break
        }
        return .ignored
    }

    private func firstRootChild(in layout: MindMapLayout.Result, towardsRight: Bool) -> RowID? {
        let topChildren = store.tree.children(of: store.hoisted)
        if let directional = topChildren.first(where: { id in
            let dir = layout.frames[id]?.direction ?? .right
            let isLeft = (dir == .left || dir == .indentLeft)
            return towardsRight ? !isLeft : isLeft
        }) {
            return directional
        }
        return towardsRight ? topChildren.first : topChildren.last
    }

    private func spatialVerticalNeighbour(of id: RowID, upwards: Bool, layout: MindMapLayout.Result) -> RowID? {
        if let sibling = upwards ? store.tree.previousSibling(of: id) : store.tree.nextSibling(of: id) {
            return sibling
        }
        guard let curFrame = layout.frames[id] else { return nil }
        let curCenter = CGPoint(x: curFrame.rect.midX, y: curFrame.rect.midY)
        var bestID: RowID?
        var bestScore: CGFloat = .greatestFiniteMagnitude
        for (optID, frame) in layout.frames {
            guard let cid = optID, cid != id else { continue }
            let dy = frame.rect.midY - curCenter.y
            if upwards ? (dy >= -4) : (dy <= 4) { continue }
            let dx = abs(frame.rect.midX - curCenter.x)
            let score = abs(dy) + dx * 1.35
            if score < bestScore {
                bestScore = score
                bestID = cid
            }
        }
        return bestID
    }

    private func horizontalNeighbour(of id: RowID, towardsRight: Bool, layout: MindMapLayout.Result) -> RowID {
        let direction = layout.frames[id]?.direction ?? .right
        let isLeftward = direction == .left || direction == .indentLeft
        let towardsChildren = isLeftward ? !towardsRight : towardsRight
        if towardsChildren {
            if store.tree[id]?.isCollapsed == true { return id }
            return store.tree.children(of: id).first ?? id
        }
        return store.tree.parent(of: id) ?? id
    }
}

private extension GestureFrameSnapshot {
    @MainActor
    func NumericMatches(
        camera: PinchPanCamera,
        viewportSize: CGSize,
        layoutGeneration: UInt64,
        paintGeneration: UInt64
    ) -> Bool {
        camera.canReuseSnapshot(
            self,
            viewportSize: CGSize(width: round(viewportSize.width), height: round(viewportSize.height)),
            layoutGeneration: layoutGeneration,
            paintGeneration: paintGeneration
        )
    }
}

// MARK: - Interactive Bird's-Eye Corner Minimap

private struct MindMapMinimapView: View {
    let layout: MindMapLayout.Result
    let naturalSize: CGSize
    let margin: CGPoint
    let visibleRect: CGRect
    let palette: MapPalette
    let selected: RowID?
    let onTapCanvasPoint: (CGPoint) -> Void

    private let minimapWidth: CGFloat = 152
    private let minimapHeight: CGFloat = 100
    private let inset: CGFloat = 8

    var body: some View {
        let safeW = max(naturalSize.width, 1)
        let safeH = max(naturalSize.height, 1)
        let innerW = minimapWidth - inset * 2
        let innerH = minimapHeight - inset * 2
        let fit = min(innerW / safeW, innerH / safeH)
        let offsetX = inset + (innerW - safeW * fit) * 0.5
        let offsetY = inset + (innerH - safeH * fit) * 0.5

        Canvas { ctx, _ in
            for key in layout.order {
                guard let frame = layout.frames[key] else { continue }
                let r = frame.rect.offsetBy(dx: margin.x, dy: margin.y)
                let miniRect = CGRect(
                    x: offsetX + r.minX * fit,
                    y: offsetY + r.minY * fit,
                    width: max(2.2, r.width * fit),
                    height: max(1.8, r.height * fit)
                )
                let color: Color = if frame.depth == 0 {
                    palette.rootFill
                } else if key == selected {
                    .orange
                } else {
                    palette.branchColor(frame.branchIndex).opacity(0.75)
                }
                ctx.fill(Path(roundedRect: miniRect, cornerRadius: 1.5), with: .color(color))
            }

            let clampedVis = CGRect(
                x: max(0, min(visibleRect.minX, safeW)),
                y: max(0, min(visibleRect.minY, safeH)),
                width: min(visibleRect.width, safeW),
                height: min(visibleRect.height, safeH)
            )
            let vpRect = CGRect(
                x: offsetX + clampedVis.minX * fit,
                y: offsetY + clampedVis.minY * fit,
                width: max(10, min(innerW, clampedVis.width * fit)),
                height: max(8, min(innerH, clampedVis.height * fit))
            )
            let vpPath = Path(roundedRect: vpRect, cornerRadius: 3)
            ctx.fill(vpPath, with: .color(palette.rootFill.opacity(0.14)))
            ctx.stroke(vpPath, with: .color(palette.rootFill), lineWidth: 1.2)
        }
        .frame(width: minimapWidth, height: minimapHeight)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let cx = (value.location.x - offsetX) / max(fit, 0.0001)
                    let cy = (value.location.y - offsetY) / max(fit, 0.0001)
                    onTapCanvasPoint(CGPoint(x: cx, y: cy))
                }
        )
        .nativeGlassSurface(
            in: RoundedRectangle(cornerRadius: 12, style: .continuous),
            interactive: true,
            overDarkCanvas: palette.isDark
        )
        .help("鸟瞰小地图（点击或拖拽快速定位导图分支）")
    }
}

/// Binary payload (PNG or Vector PDF) for `.fileExporter`.
struct BinaryExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png, .pdf, .data] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

typealias PNGDocument = BinaryExportDocument
