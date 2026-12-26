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

    private struct SizeKey: Hashable {
        var fontSizeTenths: Int
        var isBold: Bool
        var isSemibold: Bool
        var accessoryWidth: Int
        var depth: Int
        var padW: Int
        var padH: Int
        var underlineTopic: Bool
        var fullCapsule: Bool
        var isEditingNote: Bool
        var imageCount: Int
        var linkText: String
        var tableRows: Int
        var tableCols: Int
        var customWidth: Int
        var text: String
        var noteText: String
    }

    static let shared = MindMapMeasurer()
    private var cache: [SizeKey: CGSize] = [:]
    private var fastNodeCache: [NodeFastKey: CGSize] = [:]
    let defaultMaxWidth: CGFloat = 260
    let maxNoteHeight: CGFloat = 72

    func purgeMemoryCaches() {
        cache.removeAll(keepingCapacity: false)
        fastNodeCache.removeAll(keepingCapacity: false)
    }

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
        let accessoryWidth = style.leadingAccessoryWidth + style.trailingAccessoryWidth
        let key = SizeKey(
            fontSizeTenths: Int((style.fontSize * 10).rounded()),
            isBold: style.isBold,
            isSemibold: style.isSemibold,
            accessoryWidth: Int(accessoryWidth.rounded()),
            depth: style.depth,
            padW: Int(style.padding.width.rounded()),
            padH: Int(style.padding.height.rounded()),
            underlineTopic: style.underlineTopic,
            fullCapsule: style.fullCapsule,
            isEditingNote: style.isEditingNote,
            imageCount: style.imageFilenames.count,
            linkText: style.linkDisplayText ?? "",
            tableRows: style.nodeTable?.rows.count ?? 0,
            tableCols: style.nodeTable?.columnCount ?? 0,
            customWidth: style.customWidth.map { Int($0.rounded()) } ?? -1,
            text: text,
            noteText: style.noteText ?? ""
        )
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
            let editorNote = InlineRichText.plainDisplayText(style.noteText ?? "输入备注…")
            let noteAvailWidth = max(176, availableContentWidth - 18)
            let notePara = NSMutableParagraphStyle()
            notePara.lineSpacing = 5.0
            let noteRect = NSAttributedString(
                string: editorNote.isEmpty ? "输入备注…" : editorNote,
                attributes: [
                    .font: MapNodeStyle.notePlatformFont,
                    .paragraphStyle: notePara,
                ]
            ).boundingRect(
                with: CGSize(width: noteAvailWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            contentWidth = max(contentWidth, min(availableContentWidth, max(220, ceil(noteRect.width) + 24)))
            contentHeight += 8 + max(72, min(ceil(noteRect.height) + 46, 1200))
        } else if let note = style.noteText, !note.isEmpty {
            let noteAvailWidth = max(56, availableContentWidth - 16)
            let notePara = NSMutableParagraphStyle()
            notePara.lineSpacing = 5.0
            let noteRect = NSAttributedString(
                string: InlineRichText.plainDisplayText(note),
                attributes: [
                    .font: MapNodeStyle.notePlatformFont,
                    .paragraphStyle: notePara,
                ]
            ).boundingRect(
                with: CGSize(width: noteAvailWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            let noteBoxWidth = ceil(min(noteRect.width, noteAvailWidth)) + 18
            let noteBoxHeight = min(ceil(noteRect.height), 96) + 12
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
        case .right: return CGPoint(x: r.maxX + 18, y: anchorY)
        case .left: return CGPoint(x: r.minX - 18, y: anchorY)
        case .down: return CGPoint(x: r.midX, y: r.maxY + 17)
        case .up: return CGPoint(x: r.midX, y: r.minY - 17)
        case .indent: return CGPoint(x: r.minX - 18, y: r.midY)
        case .indentLeft: return CGPoint(x: r.maxX + 18, y: r.midY)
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
                let noteHeight = min(108, max(20, r.maxY - style.padding.height - noteTop))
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
            let underline = isUnderline(frame, key: id)
            let pt = Self.collapsePillCenter(for: frame, isUnderline: underline, margin: m)
            if let cullRect, !cullRect.insetBy(dx: -32, dy: -32).contains(pt) { continue }

            let branch = palette.branchColor(frame.branchIndex)
            let countText = "\(tree.subtree(of: id).count - 1)"
            let resolved = ctx.resolve(
                Text(countText)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(branch)
            )
            let tSize = resolved.measure(in: CGSize(width: 56, height: 22))
            let pillH: CGFloat = 20
            let pillW = max(22, ceil(tSize.width) + 12)

            // Position the pill so a crisp ~7pt stem line always bridges the node outer edge and the pill border.
            let r = frame.rect.offsetBy(dx: m.x, dy: m.y)
            let anchorY = underline ? r.maxY : r.midY
            let stemLen: CGFloat = 7
            let pillCenter: CGPoint
            let stemStart: CGPoint
            let stemEnd: CGPoint

            switch frame.direction {
            case .right, .indentLeft:
                let startX = r.maxX
                let endX = startX + stemLen
                pillCenter = CGPoint(x: endX + pillW * 0.5, y: anchorY)
                stemStart = CGPoint(x: startX, y: anchorY)
                stemEnd = CGPoint(x: endX + 0.5, y: anchorY)
            case .left, .indent:
                let startX = r.minX
                let endX = startX - stemLen
                pillCenter = CGPoint(x: endX - pillW * 0.5, y: anchorY)
                stemStart = CGPoint(x: startX, y: anchorY)
                stemEnd = CGPoint(x: endX - 0.5, y: anchorY)
            case .down:
                let startY = r.maxY
                let endY = startY + stemLen
                pillCenter = CGPoint(x: r.midX, y: endY + pillH * 0.5)
                stemStart = CGPoint(x: r.midX, y: startY)
                stemEnd = CGPoint(x: r.midX, y: endY + 0.5)
            case .up:
                let startY = r.minY
                let endY = startY - stemLen
                pillCenter = CGPoint(x: r.midX, y: endY - pillH * 0.5)
                stemStart = CGPoint(x: r.midX, y: startY)
                stemEnd = CGPoint(x: r.midX, y: endY - 0.5)
            }

            var stem = Path()
            stem.move(to: stemStart)
            stem.addLine(to: stemEnd)
            ctx.stroke(stem, with: .color(branch.opacity(0.85)), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))

            let pillRect = CGRect(
                x: pillCenter.x - pillW * 0.5,
                y: pillCenter.y - pillH * 0.5,
                width: pillW,
                height: pillH
            )
            let pill = Path(roundedRect: pillRect, cornerRadius: pillH * 0.5)
            ctx.fill(pill, with: .color(palette.canvas))
            ctx.stroke(pill, with: .color(branch), lineWidth: 1.6)
            ctx.draw(resolved, at: pillCenter, anchor: .center)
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
struct EquatableMindMapSnapshotSurface: View, Equatable {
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

