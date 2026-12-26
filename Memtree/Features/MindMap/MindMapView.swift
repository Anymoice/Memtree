import CoreGraphics
import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct MindMapView: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: DocumentStore

    private var camera: PinchPanCamera { store.mindMapCamera }
    private var sceneGraph: MindMapSceneGraph { store.mindMapSceneGraph }
    @State private var lastKnownViewportSize: CGSize = CGSize(width: 960, height: 640)
    @State private var asyncImageRevision: Int = 0
    @State private var inspectedImageTarget: InspectedNodeImage?
    @State private var showBacklinksPopover = false
    @State private var cachedSelectedBacklinks: [BacklinkReference] = []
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

        // Keep bottom fixed control bar accessible whenever unlocked (hosts both node & canvas tools)
        let showEditingBar = !store.isLocked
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
        let gpuDelta = camera.gpuDelta(for: activeSnapshot)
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
            .scaleEffect(gpuDelta.scaleRatio, anchor: .topLeading)
            .offset(x: gpuDelta.offsetX, y: gpuDelta.offsetY)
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
            bottomDockOverlay(
                layout: layout,
                viewportSize: vpSize,
                isDarkCanvas: isDarkCanvas,
                showEditingBar: showEditingBar
            )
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
            .task(id: selected) {
                guard let selID = selected, let db = app.database else {
                    cachedSelectedBacklinks = []
                    return
                }
                let refs = await Task.detached(priority: .utility) {
                    (try? OutlineRepository(db).backlinks(toNodeID: selID)) ?? []
                }.value
                guard !Task.isCancelled, selected == selID else { return }
                cachedSelectedBacklinks = refs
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
                store.scrollToNodeToken = nil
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
                    WikiLinkPickerSheet(database: database, excludeNodeID: editing ?? noteEditing) { candidate in
                        if !ActiveWYSIWYGEditorController.shared.send(
                            .insertWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                        ) {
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

        // 0b. Active Inline Text Editing Floating Format Bar (Single Unified Capsule: T + WYSIWYG B/I/U/S/Color/Cloze/Formula/Link/Clear)
        if !store.isLocked,
           let editID = editing,
           let editFrame = layout.frames[editID] {
            let screenRect = camera.stageToScreen(editFrame.rect)
            if screenRect.intersects(CGRect(origin: .zero, size: viewportSize).insetBy(dx: -40, dy: -40)) {
                let heading = store.tree[editID]?.heading ?? 0
                MindMapAnchoredFloatingCallout(
                    triggerScreenRect: screenRect,
                    viewportSize: viewportSize,
                    safeBottom: safeBottom,
                    preferredPlacement: .top,
                    isDarkCanvas: isDarkCanvas
                ) {
                    HStack(spacing: 2) {
                        Menu {
                            ForEach(Array(NodeHeading.range), id: \.self) { level in
                                Button {
                                    store.setHeading(level, ids: [editID])
                                } label: {
                                    if heading == level {
                                        Label(NodeHeading.title(level), systemImage: "checkmark")
                                    } else {
                                        Text(NodeHeading.title(level))
                                    }
                                }
                            }
                        } label: {
                            Text(heading > 0 ? "H\(heading)" : "T")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(heading > 0 ? Color(hex: 0x38BDF8) : Color.white)
                                .frame(width: 24, height: 24)
                        }
                        .menuIndicator(.hidden)
                        .buttonStyle(.plain)
                        .help("标题字号 (H1-H4 / 正文)")

                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 1, height: 14)
                            .padding(.horizontal, 2)

                        MindMapInlineRichFormatStrip(
                            draftText: Binding(
                                get: { store.tree[editID]?.content ?? "" },
                                set: { store.setContent(editID, $0) }
                            ),
                            selectionRange: nil,
                            embeddedInCallout: true,
                            onOpenWikiLinkPicker: app.database != nil ? { showNoteWikiLinkPicker = true } : nil,
                            onAppliedCloze: {}
                        )
                    }
                }
            }
        }

        // 0c. Active Inline Note Editing Floating Rich-Format Strip (Unified Capsule matching Node Toolbar + Numbering & Icon Insert)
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
                    isDarkCanvas: isDarkCanvas
                ) {
                    MindMapInlineRichFormatStrip(
                        draftText: $inlineNoteDraft,
                        selectionRange: inlineNoteSelection,
                        embeddedInCallout: true,
                        showNoteExtras: true,
                        onOpenWikiLinkPicker: app.database != nil ? { showNoteWikiLinkPicker = true } : nil,
                        onAppliedCloze: {}
                    )
                }
            }
        }

        // 0d. Active Inline Table Editing Floating Controls Bar (Unified Capsule)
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
                    isDarkCanvas: isDarkCanvas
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

                        // Outgoing [[wiki-links]] jump chips & incoming backlinks indicator (zero main-thread DB queries)
                        let selNode = store.tree[selID]
                        let outLinks = selNode.map { InlineRichText.extractWikiLinks($0.content + "\n" + ($0.note ?? "")) } ?? []
                        let backlinks = cachedSelectedBacklinks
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
                                            .foregroundStyle(isDarkCanvas ? Color.black : Color.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(isDarkCanvas ? Color.white : Color(hex: 0x1A1B1F), in: Capsule())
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
                                            .foregroundStyle(Color.primary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.28), lineWidth: 0.8))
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
                        isDark: palette.isDark,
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
                InlineNoteEditorView(
                    nodeID: id,
                    draft: $inlineNoteDraft,
                    selectionRange: $inlineNoteSelection,
                    fontSize: max(11.5, MapNodeStyle.noteFontSize * s),
                    maxEditorHeight: 1200,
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
                            fontSize: max(11.5, MapNodeStyle.noteFontSize * s),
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
                        .lineSpacing(5.0)
                        .lineLimit(nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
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
        .padding(.vertical, max(7, style.padding.height * s))
        .frame(width: cardWidth, alignment: .topLeading)
        .frame(minHeight: screenRect.height, alignment: .topLeading)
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
            if relY <= 0.32 {
                return .before(tid)
            } else if relY >= 0.68 {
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
            if hypot(pt.x - center.x, pt.y - center.y) <= 22 {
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
        ensureNodeVisibleForInlineEdit(id, extraBottomMargin: 190)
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
        ensureNodeVisibleForInlineEdit(id, extraBottomMargin: 210)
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
        ensureNodeVisibleForInlineEdit(id, extraBottomMargin: 150)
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

    private func ensureNodeVisibleForInlineEdit(_ nodeID: RowID, extraBottomMargin: CGFloat) {
        guard let layout = sceneGraph.layoutResult, let f = layout.frames[nodeID] else { return }
        let vp = lastKnownViewportSize
        guard vp.width > 80, vp.height > 80 else { return }
        let screenRect = camera.stageToScreen(f.rect)
        #if os(iOS)
        let bottomReserve = min(vp.height * 0.44, extraBottomMargin + 150)
        #else
        let bottomReserve = min(vp.height * 0.34, extraBottomMargin)
        #endif
        let topReserve: CGFloat = 96
        let sideReserve: CGFloat = 56
        let needsNudge = screenRect.minY < topReserve
            || screenRect.maxY > (vp.height - bottomReserve)
            || screenRect.minX < sideReserve
            || screenRect.maxX > (vp.width - sideReserve)
        if needsNudge {
            let targetScreenY = max(topReserve + screenRect.height * 0.5, (vp.height - bottomReserve) * 0.52)
            let dx = vp.width * 0.5 - screenRect.midX
            let dy = targetScreenY - screenRect.midY
            camera.tx += dx
            camera.ty += dy
            camera.performCrispSettle(
                viewportSize: vp,
                layoutGeneration: sceneGraph.layoutGeneration,
                paintGeneration: sceneGraph.paintGeneration
            )
        }
    }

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
    private func bottomDockOverlay(
        layout: MindMapLayout.Result,
        viewportSize: CGSize,
        isDarkCanvas: Bool,
        showEditingBar: Bool
    ) -> some View {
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
                            },
                            isTagFilterActive: showTagFilterBar || activeTagFilter != nil,
                            isBookmarksPresented: showBookmarksPopover,
                            isStyleBrushActive: activeStyleBrush != nil,
                            isAnnotatingCanvas: isAnnotatingCanvas,
                            isPresenting: isPresenting,
                            onAddFloatingTopic: {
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
                            },
                            onToggleTagFilter: {
                                showTagFilterBar.toggle()
                                if !showTagFilterBar { activeTagFilter = nil }
                            },
                            onToggleBookmarks: {
                                bookmarkedNodeIDs = MindMapBookmarkStore.load(documentID: store.documentID)
                                showBookmarksPopover.toggle()
                            },
                            onToggleStyleBrush: {
                                if activeStyleBrush != nil {
                                    activeStyleBrush = nil
                                } else if let sel = selected, let node = store.tree[sel] {
                                    activeStyleBrush = MindMapStyleBrush(from: node)
                                    app.info("格式刷已启用：点击任意节点刷入样式，再次点击退出")
                                } else {
                                    app.info("请先选中一个节点以吸取样式")
                                }
                            },
                            onToggleAnnotating: {
                                isAnnotatingCanvas.toggle()
                            },
                            onTogglePresenting: {
                                isPresenting.toggle()
                                if isPresenting {
                                    presentationIndex = 0
                                    let ordered = store.tree.visibleRows(hoisted: store.hoisted).map(\.id)
                                    if let first = ordered.first {
                                        selectNodeInstant(first)
                                        scrollNodeIntoComfortZone(first, in: layout, viewportSize: viewportSize, centerAlways: true)
                                    }
                                }
                            }
                        )
                        .popover(isPresented: $showBookmarksPopover, arrowEdge: .bottom) {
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
                            .presentationCompactAdaptation(.popover)
                        }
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
                Image(systemName: store.showMinimap ? "map.fill" : "map")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 30, height: 26)
                    .background(
                        Circle().fill(store.showMinimap ? Color.primary.opacity(0.14) : Color.clear)
                    )
                    .contentShape(Circle())
            }
            .fastHoverTooltip("全局缩略小地图", edge: .leading)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
        .padding(.horizontal, 2)

        return Group {
            if viewportSize.height < 420 {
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

