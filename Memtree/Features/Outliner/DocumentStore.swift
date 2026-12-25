import Foundation
import MindAnkiCore
import Observation
import SwiftUI

/// Where the caret should land when an editor receives focus.
enum CaretPosition: Equatable {
    case start
    case end
    case offset(Int)
}

/// One-shot focus instruction consumed by the matching row editor.
struct FocusRequest: Equatable {
    var nodeID: RowID
    var caret: CaretPosition
    var editNote: Bool = false
    var token = UUID()
}

enum DocumentViewMode: String, CaseIterable, Identifiable {
    case mindMap, outline, split
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .outline: "大纲"
        case .mindMap: "导图"
        case .split: "分屏"
        }
    }
    /// User preference (Settings → 默认视图); the mind map leads by default.
    static let defaultsKey = "document.defaultViewMode"
    static var preferredDefault: DocumentViewMode {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(DocumentViewMode.init(rawValue:)) ?? .mindMap
    }

    var systemImage: String {
        switch self {
        case .outline: "list.bullet"
        case .mindMap: "list.bullet.indent"
        case .split: "rectangle.split.2x1"
        }
    }

    var iconImage: Image {
        switch self {
        case .outline: Image.outlineModeIcon
        case .mindMap: Image.mindMapModeIcon
        case .split: Image(systemName: "rectangle.split.2x1")
        }
    }
}

/// Live state of one open document. The database is the source of truth: this
/// store observes `outline_nodes` + `flashcards` and turns user intents into
/// repository calls; it also maintains a multi-step Undo/Redo transaction stack,
/// in-map search state, bird's-eye minimap toggle, and recall mask mode.
@MainActor
@Observable
final class DocumentStore {
    let documentID: RowID
    @ObservationIgnored private unowned let app: AppModel

    private(set) var document: Document?
    private(set) var tree = OutlineTree(nodes: [])
    private(set) var cardsByNode: [RowID: [Flashcard]] = [:]
    private(set) var mastery: [RowID: MasteryLevel] = [:]
    private(set) var isLoaded = false

    private(set) var visibleRows: [OutlineTree.Row] = []

    var hoisted: RowID? {
        didSet {
            if hoisted != oldValue {
                visibleRows = tree.visibleRows(hoisted: hoisted)
            }
        }
    }
    var viewMode: DocumentViewMode = DocumentViewMode.preferredDefault
    var mapZoomScale: CGFloat = 1.0
    var heatmap = false
    /// Bird's-eye corner minimap overlay in Mind Map view.
    var showMinimap = false
    /// Persistent per-document scene graph & camera for 0ms instant document/tab switching.
    @ObservationIgnored let mindMapCamera = PinchPanCamera()
    @ObservationIgnored let mindMapSceneGraph = MindMapSceneGraph()
    @ObservationIgnored var hasInitialMindMapFrame = false

    // MARK: In-Map Live Search State
    var isSearchingMap = false {
        didSet {
            if !isSearchingMap {
                mapSearchQuery = ""
                mapSearchIndex = 0
            }
        }
    }
    var mapSearchQuery = "" {
        didSet {
            if mapSearchQuery != oldValue {
                mapSearchIndex = 0
                if let first = currentSearchMatchID {
                    revealForSearch(first)
                }
            }
        }
    }
    var mapSearchIndex = 0

    // MARK: Recall Mask Self-Testing Mode ("导图背诵遮罩")
    var isRecallMode = false {
        didSet {
            if !isRecallMode {
                revealedRecallNodes.removeAll()
            }
        }
    }
    var revealedRecallNodes: Set<RowID> = []

    /// Node with keyboard focus in the outline (or selection in the mind map).
    var focusedNodeID: RowID?
    var focusRequest: FocusRequest?
    /// Nodes whose note editor is expanded.
    var expandedNotes: Set<RowID> = []
    /// One-shot triggers for canvas commands from native toolbar menus.
    var exportPNGToken: UUID?
    var exportPDFToken: UUID?
    var sharePNGToken: UUID?
    var sharedPNGURL: URL?
    var centerRootToken: UUID?
    var fitViewportToken: UUID?
    var scrollToNodeToken: RowID?
    var zoomByToken: CGFloat = 1
    var zoomTrigger: UUID?

    // MARK: Multi-Step Undo / Redo Stack
    private(set) var undoStack: [OutlineRepository.DocumentUndoSnapshot] = []
    private(set) var redoStack: [OutlineRepository.DocumentUndoSnapshot] = []
    @ObservationIgnored private var lastTypingCheckpointAt: Date = .distantPast
    @ObservationIgnored private var lastTypingCheckpointNodeID: RowID?
    @ObservationIgnored private static let maxUndoDepth = 45

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    @ObservationIgnored private var task: Task<Void, Never>?

    init(app: AppModel, documentID: RowID) {
        self.app = app
        self.documentID = documentID
        start()
    }

    private struct Snapshot: Sendable, Equatable {
        var document: Document?
        var nodes: [OutlineNode]
        var cards: [Flashcard]
    }

    private func start() {
        guard let db = app.database else { return }
        let id = documentID
        task = Task { [weak self] in
            let stream = db.observe { db in
                Snapshot(
                    document: try OutlineRepository.document(db, id: id),
                    nodes: try OutlineRepository.nodes(db, documentID: id),
                    cards: try ReviewRepository.cards(db, documentID: id)
                )
            }
            do {
                for try await snap in stream {
                    self?.apply(snap)
                }
            } catch {
                self?.app.show(error)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func apply(_ snap: Snapshot) {
        document = snap.document
        let newTree = OutlineTree(nodes: snap.nodes)
        var treeChanged = false
        if newTree != tree {
            tree = newTree
            treeChanged = true
        }
        let grouped = Dictionary(grouping: snap.cards, by: \.nodeID)
        if grouped != cardsByNode { cardsByNode = grouped }
        let m = ReviewRepository.mastery(cards: snap.cards, now: .now, studyDay: app.studyDay)
        if m != mastery { mastery = m }
        if let h = hoisted, tree[h] == nil {
            hoisted = nil
        } else if treeChanged || !isLoaded {
            let rows = tree.visibleRows(hoisted: hoisted)
            if rows != visibleRows { visibleRows = rows }
        }
        isLoaded = true
    }

    // MARK: Undo / Redo Recording & Restoration

    private func recordUndoCheckpoint(coalesceTypingFor nodeID: RowID? = nil) {
        let now = Date()
        if let nodeID,
           lastTypingCheckpointNodeID == nodeID,
           now.timeIntervalSince(lastTypingCheckpointAt) < 1.5 {
            return
        }
        guard let snap = try? repo.captureUndoSnapshot(documentID) else { return }
        if undoStack.last == snap { return }
        undoStack.append(snap)
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
        redoStack.removeAll()
        if let nodeID {
            lastTypingCheckpointNodeID = nodeID
            lastTypingCheckpointAt = now
        } else {
            lastTypingCheckpointNodeID = nil
            lastTypingCheckpointAt = .distantPast
        }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        let current = try? repo.captureUndoSnapshot(documentID)
        if let current {
            redoStack.append(current)
        }
        let targetNodeID = Self.firstChangedNodeID(from: current, to: previous)
        lastTypingCheckpointNodeID = nil
        app.perform {
            try repo.restoreUndoSnapshot(previous)
        }
        if let targetNodeID {
            focusedNodeID = targetNodeID
            scrollToNodeToken = targetNodeID
        }
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        let current = try? repo.captureUndoSnapshot(documentID)
        if let current {
            undoStack.append(current)
        }
        let targetNodeID = Self.firstChangedNodeID(from: current, to: next)
        lastTypingCheckpointNodeID = nil
        app.perform {
            try repo.restoreUndoSnapshot(next)
        }
        if let targetNodeID {
            focusedNodeID = targetNodeID
            scrollToNodeToken = targetNodeID
        }
    }

    private static func firstChangedNodeID(
        from before: OutlineRepository.DocumentUndoSnapshot?,
        to after: OutlineRepository.DocumentUndoSnapshot
    ) -> RowID? {
        guard let before else { return after.nodes.first?.id }
        var beforeMap: [RowID: OutlineNode] = [:]
        beforeMap.reserveCapacity(before.nodes.count)
        for node in before.nodes {
            if let id = node.id {
                beforeMap[id] = node
            }
        }
        for node in after.nodes {
            guard let id = node.id else { continue }
            guard let old = beforeMap[id] else { return id }
            if old.content != node.content || old.note != node.note { return id }
            if old.parentID != node.parentID || old.sortOrder != node.sortOrder { return id }
            if old.textColor != node.textColor || old.highlight != node.highlight { return id }
            if old.markers != node.markers || old.isDone != node.isDone { return id }
        }
        return nil
    }

    // MARK: In-Map Search & Recall Mode Helpers

    var mapSearchMatches: [RowID] {
        let q = mapSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSearchingMap, !q.isEmpty else { return [] }
        var ordered: [RowID] = []
        func walk(_ parent: RowID?) {
            for id in tree.children(of: parent) {
                if let n = tree[id] {
                    let hit = n.content.localizedCaseInsensitiveContains(q)
                        || (n.note?.localizedCaseInsensitiveContains(q) == true)
                    if hit { ordered.append(id) }
                }
                walk(id)
            }
        }
        walk(hoisted)
        return ordered
    }

    var currentSearchMatchID: RowID? {
        let matches = mapSearchMatches
        guard !matches.isEmpty else { return nil }
        let idx = min(max(mapSearchIndex, 0), matches.count - 1)
        return matches[idx]
    }

    func stepSearchMatch(_ delta: Int) {
        let matches = mapSearchMatches
        guard !matches.isEmpty else { return }
        mapSearchIndex = (mapSearchIndex + delta + matches.count) % matches.count
        if let target = currentSearchMatchID {
            revealForSearch(target)
        }
    }

    private func revealForSearch(_ id: RowID) {
        let collapsedAncestors = tree.ancestors(of: id).filter { tree[$0]?.isCollapsed == true }
        if !collapsedAncestors.isEmpty {
            app.perform {
                for a in collapsedAncestors { try repo.setCollapsed(a, false) }
            }
        }
        focusedNodeID = id
        scrollToNodeToken = id
    }

    /// Total non-root nodes under the current view for Recall Mode progress display.
    var recallTotalNodeCount: Int {
        var count = 0
        func walk(_ parent: RowID?) {
            for id in tree.children(of: parent) {
                count += 1
                if tree[id]?.isCollapsed != true {
                    walk(id)
                }
            }
        }
        walk(hoisted)
        return count
    }

    func toggleRecallReveal(_ id: RowID) {
        if revealedRecallNodes.contains(id) {
            revealedRecallNodes.remove(id)
        } else {
            revealedRecallNodes.insert(id)
        }
    }

    func revealAllRecallNodes() {
        var all = Set<RowID>()
        func walk(_ parent: RowID?) {
            for id in tree.children(of: parent) {
                all.insert(id)
                walk(id)
            }
        }
        walk(hoisted)
        revealedRecallNodes = all
    }

    func maskAllRecallNodes() {
        revealedRecallNodes.removeAll()
    }

    // MARK: Derived

    var title: String { document?.title ?? "" }

    var breadcrumb: [(id: RowID, title: String)] {
        guard let h = hoisted else { return [] }
        return (tree.ancestors(of: h) + [h]).compactMap { id in
            tree[id].map { (id, ClozeRenderer.plainText($0.content).isEmpty ? "未命名" : ClozeRenderer.plainText($0.content)) }
        }
    }

    func cards(for nodeID: RowID) -> [Flashcard] { cardsByNode[nodeID] ?? [] }

    /// Card count in a subtree (for "review branch" menus).
    func cardCount(inSubtreeOf nodeID: RowID) -> Int {
        tree.subtree(of: nodeID).reduce(0) { $0 + (cardsByNode[$1]?.count ?? 0) }
    }

    // MARK: Focus

    func focus(_ id: RowID, caret: CaretPosition = .end, note: Bool = false) {
        focusedNodeID = id
        focusRequest = FocusRequest(nodeID: id, caret: caret, editNote: note)
    }

    // MARK: Editing intents

    private var repo: OutlineRepository { app.outline }

    func setContent(_ id: RowID, _ text: String, isPaste: Bool = false, hadIME: Bool = false, precountedTypedChars: Int? = nil) {
        guard !isLocked else { return }
        let old = tree[id]?.content ?? ""
        guard old != text else { return }
        recordUndoCheckpoint(coalesceTypingFor: id)
        if let precountedTypedChars {
            app.recordTypedCount(precountedTypedChars, documentID: documentID)
        } else {
            app.recordTypedDelta(from: old, to: text, documentID: documentID, isExplicitPaste: isPaste, hadMarkedIME: hadIME)
        }
        let wasTodo = tree[id]?.isTodo == true
        let wasDone = tree[id]?.isDone == true
        app.perform { try repo.updateNode(id, content: text) }
        if wasTodo {
            app.syncMindMapTodoNode(
                documentID: documentID,
                nodeID: id,
                title: ClozeRenderer.plainText(text),
                isTodo: true,
                isDone: wasDone
            )
        }
    }

    func setNote(_ id: RowID, _ text: String, isPaste: Bool = false, hadIME: Bool = false, precountedTypedChars: Int? = nil) {
        let old = tree[id]?.note ?? ""
        guard old != text else { return }
        recordUndoCheckpoint(coalesceTypingFor: id)
        if let precountedTypedChars {
            app.recordTypedCount(precountedTypedChars, documentID: documentID)
        } else {
            app.recordTypedDelta(from: old, to: text, documentID: documentID, isExplicitPaste: isPaste, hadMarkedIME: hadIME)
        }
        app.perform { try repo.updateNode(id, note: .some(text.isEmpty ? nil : text)) }
    }

    func batchMoveNodes(_ ids: [RowID], toParentID targetParentID: RowID?) {
        guard !ids.isEmpty else { return }
        recordUndoCheckpoint()
        app.perform { try repo.batchMoveNodes(nodeIDs: ids, toParentID: targetParentID) }
    }

    func attachImageData(_ data: Data, preferredExtension ext: String = "png", to id: RowID) {
        guard let node = tree[id] else { return }
        do {
            let filename = try MediaImageCache.shared.saveImportedImageData(data, preferredExtension: ext)
            recordUndoCheckpoint()
            let separator = node.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " "
            let updated = node.content + "\(separator)![](\(filename))"
            app.perform {
                try repo.updateNode(id, content: updated)
                app.info("已向节点插入图片")
            }
        } catch {
            app.show(error)
        }
    }

    func rename(_ title: String, isPaste: Bool = false, hadIME: Bool = false, precountedTypedChars: Int? = nil) {
        let old = self.title
        guard old != title else { return }
        recordUndoCheckpoint(coalesceTypingFor: -1)
        if let precountedTypedChars {
            app.recordTypedCount(precountedTypedChars, documentID: documentID)
        } else {
            app.recordTypedDelta(from: old, to: title, documentID: documentID, isExplicitPaste: isPaste, hadMarkedIME: hadIME)
        }
        app.perform { try repo.renameDocument(documentID, to: title) }
    }

    /// Return: split at caret (tail becomes a new sibling / first child).
    func split(_ id: RowID, head: String, tail: String) {
        recordUndoCheckpoint()
        app.perform {
            let new = try repo.split(id, headContent: head, tailContent: tail)
            focus(new.id!, caret: .start)
        }
    }

    func insertSibling(before id: RowID, content: String = "") {
        guard let node = tree[id] else { return }
        recordUndoCheckpoint()
        app.perform {
            let new = try repo.insertNode(documentID: node.documentID, .before(id), content: content)
            focus(new.id!, caret: .end)
        }
    }

    func insertSibling(after id: RowID, content: String = "") {
        guard let node = tree[id] else { return }
        recordUndoCheckpoint()
        app.perform {
            let new = try repo.insertNode(documentID: node.documentID, .after(id), content: content)
            focus(new.id!, caret: .end)
        }
    }

    func insertChild(of id: RowID?, content: String = "") {
        recordUndoCheckpoint()
        app.perform {
            let new = try repo.insertNode(documentID: documentID, .lastChild(of: id ?? hoisted), content: content)
            focus(new.id!, caret: .end)
        }
    }

    /// Adds a first node when the (hoisted) view is empty.
    func appendTopLevel() {
        insertChild(of: hoisted)
    }

    func indent(_ id: RowID, caret: Int? = nil) {
        recordUndoCheckpoint()
        app.perform {
            if try repo.indent(id) { focus(id, caret: caret.map(CaretPosition.offset) ?? .end) }
        }
    }

    func outdent(_ id: RowID, caret: Int? = nil) {
        recordUndoCheckpoint()
        app.perform {
            if try repo.outdent(id, boundary: hoisted) { focus(id, caret: caret.map(CaretPosition.offset) ?? .end) }
        }
    }

    func move(_ id: RowID, _ direction: OutlineRepository.Direction, caret: Int? = nil) {
        recordUndoCheckpoint()
        app.perform {
            if try repo.move(id, direction) { focus(id, caret: caret.map(CaretPosition.offset) ?? .end) }
        }
    }

    /// Drag & drop reorder.
    func move(_ id: RowID, to placement: OutlineRepository.Placement) {
        recordUndoCheckpoint()
        app.perform { try repo.move(id, to: placement) }
    }

    /// Backspace on an empty node: delete it and focus the end of the previous row.
    func deleteIfEmpty(_ id: RowID) {
        guard let node = tree[id], node.content.isEmpty, !tree.hasChildren(id) else { return }
        let previous = tree.visiblePredecessor(of: id, hoisted: hoisted)
        if previous == nil && visibleRows.count <= 1 { return }
        recordUndoCheckpoint()
        app.perform {
            try repo.deleteNode(id)
            if let previous { focus(previous, caret: .end) }
            else if let next = visibleRows.first(where: { $0.id != id })?.id { focus(next, caret: .start) }
        }
    }

    /// Backspace at the start of a non-empty node: merge into the previous visible row.
    func mergeWithPrevious(_ id: RowID) {
        guard let node = tree[id], !tree.hasChildren(id),
              let previous = tree.visiblePredecessor(of: id, hoisted: hoisted),
              let prevNode = tree[previous] else { return }
        let caret = prevNode.content.count
        recordUndoCheckpoint()
        app.perform {
            try repo.updateNode(previous, content: prevNode.content + node.content)
            try repo.deleteNode(id)
            focus(previous, caret: .offset(caret))
        }
    }

    func delete(_ id: RowID) {
        let previous = tree.visiblePredecessor(of: id, hoisted: hoisted)
        recordUndoCheckpoint()
        app.perform {
            try repo.deleteNode(id)
            if let previous { focusedNodeID = previous }
        }
    }

    /// Deletes ONLY `id` while promoting its direct children up into `id`'s parent (`仅删除当前节点`).
    func deleteSingleNode(_ id: RowID) {
        guard id != hoisted, tree[id] != nil else { return }
        let fallback = tree.children(of: id).first ?? tree.parent(of: id) ?? tree.visiblePredecessor(of: id, hoisted: hoisted)
        recordUndoCheckpoint()
        app.perform {
            let promoted = try repo.deleteSingleNodePromotingChildren(id)
            focusedNodeID = promoted.first ?? fallback
        }
    }

    func deleteMany(_ ids: [RowID]) {
        let valid = ids.filter { $0 != hoisted && tree[$0] != nil }
        guard !valid.isEmpty else { return }
        recordUndoCheckpoint()
        app.perform {
            try repo.deleteNodes(valid)
        }
    }

    func duplicate(_ id: RowID) {
        recordUndoCheckpoint()
        app.perform { _ = try repo.duplicate(id) }
    }

    /// `Cmd+K`.
    func toggleQA(_ id: RowID) {
        recordUndoCheckpoint()
        app.perform {
            let mode = try repo.toggleQACard(id)
            if mode == .note, !(tree[id]?.hasNote ?? false) {
                expandedNotes.insert(id)
                focus(id, note: true)
            }
        }
    }

    func setQAMode(_ id: RowID, _ mode: QACardMode) {
        recordUndoCheckpoint()
        app.perform { try repo.setQAMode(id, mode) }
    }

    /// Mind-map "制卡": the node plus its whole branch becomes one card (front =
    /// node, back = every descendant). A leaf becomes a note card instead.
    func toggleBranchCard(_ id: RowID) {
        guard let node = tree[id] else { return }
        if node.qaCardMode != .none {
            setQAMode(id, .none)
        } else if tree.hasChildren(id) {
            setQAMode(id, .children)
        } else {
            toggleQA(id)
        }
    }

    /// Batch-creates cards for all parent chapters and note-bearing leaves under `rootNodeID` (or explicit `nodeIDs`).
    func batchMakeCards(under rootNodeID: RowID? = nil, nodeIDs: [RowID]? = nil) {
        recordUndoCheckpoint()
        app.perform {
            let created = try repo.batchMakeCards(
                documentID: documentID,
                rootNodeID: rootNodeID ?? hoisted,
                nodeIDs: nodeIDs
            )
            if created > 0 {
                app.info("已智能批量生成 \(created) 张导图闪卡")
            } else {
                app.info("所选范围内符合条件的节点均已制卡")
            }
        }
    }

    // MARK: Formatting

    /// Nodes a format command applies to: the focused / selected node.
    var formatTargets: [RowID] {
        guard let id = focusedNodeID, tree[id] != nil else { return [] }
        return [id]
    }

    var focusedNode: OutlineNode? { focusedNodeID.flatMap { tree[$0] } }

    func setHeading(_ level: Int, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        recordUndoCheckpoint()
        app.perform { try repo.setHeading(ids, level) }
    }

    func toggleStyle(_ style: NodeTextStyle, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        recordUndoCheckpoint()
        app.perform { try repo.toggleTextStyle(ids, style) }
    }

    func setTextColor(_ color: NodeColor?, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        recordUndoCheckpoint()
        app.perform { try repo.setTextColor(ids, color) }
    }

    func setHighlight(_ color: NodeColor?, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        recordUndoCheckpoint()
        app.perform { try repo.setHighlight(ids, color) }
    }

    func toggleDone(ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        recordUndoCheckpoint()
        app.perform { try repo.toggleDone(ids) }
    }

    func clearFormatting(ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        recordUndoCheckpoint()
        app.perform { try repo.clearFormatting(ids) }
    }

    func setCustomWidth(_ width: Int?, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        guard !ids.isEmpty else { return }
        recordUndoCheckpoint()
        app.perform { try repo.setCustomWidth(ids, width) }
    }

    enum NumberingScope {
        case siblings
        case children
    }

    func applyNumbering(_ numbering: NodeNumbering, target: RowID?, scope: NumberingScope) {
        let ids: [RowID]
        switch scope {
        case .siblings:
            guard let target else {
                ids = tree.children(of: hoisted)
                break
            }
            let sibs = tree.siblings(of: target)
            if numbering == .hierarchical {
                ids = sibs.flatMap { tree.subtree(of: $0) }
            } else {
                ids = sibs
            }
        case .children:
            let kids = tree.children(of: target)
            if numbering == .hierarchical {
                ids = kids.flatMap { tree.subtree(of: $0) }
            } else {
                ids = kids
            }
        }
        guard !ids.isEmpty else { return }
        recordUndoCheckpoint()
        app.perform { try repo.setNumbering(ids, numbering) }
    }

    func toggleMarker(_ marker: NodeMarker, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        guard !ids.isEmpty else { return }
        recordUndoCheckpoint()
        app.perform { try repo.toggleMarker(ids, marker) }
    }

    func clearMarkers(ids: [RowID]? = nil) {
        guard !isLocked else { return }
        let ids = ids ?? formatTargets
        guard !ids.isEmpty else { return }
        recordUndoCheckpoint()
        app.perform { try repo.clearMarkers(ids) }
    }

    // MARK: Read-Only Lock, Node Todo, Link & Inline Table

    var isLocked: Bool { document?.isLocked ?? false }

    func setLocked(_ locked: Bool) {
        app.perform { try repo.setDocumentLocked(documentID, locked: locked) }
        app.info(locked ? "已开启只读锁定" : "已解除只读锁定")
    }

    func toggleLocked() {
        setLocked(!isLocked)
    }

    /// Toggles whether a node is a synced todo item (also syncs with Home Todo list).
    func toggleNodeTodo(_ id: RowID) {
        guard !isLocked, let node = tree[id] else { return }
        let nextTodo = !node.isTodo
        let nextDone = nextTodo ? node.isDone : false
        recordUndoCheckpoint()
        app.perform { try repo.setNodeTodo(id, isTodo: nextTodo, isDone: nextDone) }
        app.syncMindMapTodoNode(
            documentID: documentID,
            nodeID: id,
            title: ClozeRenderer.plainText(node.content),
            isTodo: nextTodo,
            isDone: nextDone
        )
        app.info(nextTodo ? "已添加至待办清单" : "已取消待办")
    }

    /// Toggles completion state of a todo node (syncs back to Home Todo list & Reminders).
    func toggleNodeTodoDone(_ id: RowID) {
        guard !isLocked, let node = tree[id], node.isTodo else { return }
        let nextDone = !node.isDone
        recordUndoCheckpoint()
        app.perform { try repo.setNodeTodo(id, isTodo: true, isDone: nextDone) }
        app.syncMindMapTodoNode(
            documentID: documentID,
            nodeID: id,
            title: ClozeRenderer.plainText(node.content),
            isTodo: true,
            isDone: nextDone
        )
    }

    func setNodeLink(_ id: RowID, url: String?, title: String?) {
        guard !isLocked, tree[id] != nil else { return }
        let cleanedURL = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalURL = (cleanedURL?.isEmpty == false) ? cleanedURL : nil
        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = (cleanedTitle?.isEmpty == false) ? cleanedTitle : nil
        recordUndoCheckpoint()
        app.perform { try repo.setNodeLink(id, url: finalURL, title: finalTitle) }
    }

    func setNodeTable(_ id: RowID, table: MindMapNodeTable?) {
        guard !isLocked, tree[id] != nil else { return }
        recordUndoCheckpoint()
        app.perform { try repo.setNodeTable(id, table: table) }
    }

    // MARK: Map presentation, 5-layer style cascade & no-undo live preview

    struct PreviewStyleOverride: Equatable {
        var theme: MapTheme? = nil
        var rainbowScheme: MapRainbowScheme? = nil
        var branchColorMode: MapBranchColorMode? = nil
        var customBackgroundHex: String?? = nil
    }

    /// Transient live style preview (`setPreviewDocumentStyle` / `clearPreviewDocumentStyle` — never writes to undo stack).
    var previewStyleOverride: PreviewStyleOverride?

    func setPreviewStyle(
        theme: MapTheme? = nil,
        rainbowScheme: MapRainbowScheme? = nil,
        branchColorMode: MapBranchColorMode? = nil,
        customBackgroundHex: String?? = nil
    ) {
        previewStyleOverride = PreviewStyleOverride(
            theme: theme,
            rainbowScheme: rainbowScheme,
            branchColorMode: branchColorMode,
            customBackgroundHex: customBackgroundHex
        )
    }

    func clearPreviewStyle() {
        previewStyleOverride = nil
    }

    /// Trigger token exposed so `DocumentView` can present the `[ 结构 | 配色 ]` style inspector from the bottom dock.
    var isPresentingAppearanceInspector = false

    var mapStructure: MapStructure { document?.mapStructure ?? .balanced }
    var mapTheme: MapTheme { previewStyleOverride?.theme ?? document?.mapTheme ?? .mistSlate }
    var mapEdge: MapEdgeStyle { document?.mapEdge ?? .elbow }
    var mapNodeShape: MapNodeShape { document?.mapNodeShape ?? .roundedRect }
    var mapBackgroundHex: String? {
        if let override = previewStyleOverride?.customBackgroundHex {
            return HexColorValidator.normalize(override)
        }
        return document?.mapBackgroundHex
    }
    var mapShowNotes: Bool { document?.mapShowNotes ?? true }
    var mapRainbowScheme: MapRainbowScheme { previewStyleOverride?.rainbowScheme ?? document?.mapRainbowScheme ?? .none }
    var mapBranchColorMode: MapBranchColorMode { previewStyleOverride?.branchColorMode ?? document?.mapBranchColorMode ?? .tinted }
    var mapLayoutMode: MapLayoutMode { document?.mapLayoutMode ?? .tidy }
    var mapLineFinish: MapLineFinishStyle { document?.mapLineFinish ?? .none }
    var hasDarkCanvas: Bool {
        if let hex = mapBackgroundHex, let customDark = HexColorValidator.isDark(hex) {
            return customDark
        }
        return mapTheme.isDarkTheme
    }
    var mapUniformWidth: Bool { document?.mapUniformWidth ?? false }
    var mapCompact: Bool { document?.mapCompact ?? false }
    var mapRelations: [MindMapRelation] { document?.mapRelations ?? [] }
    var mapGroups: [MindMapGroup] { document?.mapGroups ?? [] }

    var styleCascadeConfig: MindMapStyleCascadeConfig {
        MindMapStyleCascadeConfig(
            theme: mapTheme,
            structure: mapStructure,
            nodeShape: mapNodeShape,
            edgeStyle: mapEdge,
            lineFinish: mapLineFinish,
            layoutMode: mapLayoutMode,
            rainbowScheme: mapRainbowScheme,
            branchColorMode: mapBranchColorMode,
            customBackgroundHex: mapBackgroundHex,
            showNotes: mapShowNotes,
            uniformWidth: mapUniformWidth,
            compact: mapCompact
        )
    }

    var currentStructurePreset: MapStructurePreset {
        MapStructurePreset(structure: mapStructure, nodeShape: mapNodeShape, edgeStyle: mapEdge)
    }

    func setMapStructurePreset(_ preset: MapStructurePreset) {
        recordUndoCheckpoint()
        app.perform {
            try repo.setMapPresentation(
                documentID,
                structure: preset.structure,
                edge: preset.edgeStyle,
                nodeShape: preset.nodeShape
            )
        }
    }

    func applyNamedStructureSetting(_ setting: MapNamedStructureSetting) {
        recordUndoCheckpoint()
        app.perform {
            try repo.setMapPresentation(
                documentID,
                edge: setting.edgeStyle,
                lineFinish: setting.lineFinish
            )
        }
    }

    func setMapStructure(_ structure: MapStructure) {
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, structure: structure) }
    }

    func setMapTheme(_ theme: MapTheme) {
        previewStyleOverride = nil
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, theme: theme) }
    }

    func setMapEdge(_ edge: MapEdgeStyle) {
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, edge: edge) }
    }

    func setMapNodeShape(_ shape: MapNodeShape) {
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, nodeShape: shape) }
    }

    func setMapBackgroundHex(_ hex: String?) {
        previewStyleOverride = nil
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, backgroundHex: .some(hex)) }
    }

    func setMapShowNotes(_ showNotes: Bool) {
        app.perform { try repo.setMapPresentation(documentID, showNotes: showNotes) }
    }

    func setMapUniformWidth(_ uniformWidth: Bool) {
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, uniformWidth: uniformWidth) }
    }

    func setMapCompact(_ compact: Bool) {
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, compact: compact) }
    }

    func setMapRainbowScheme(_ scheme: MapRainbowScheme) {
        previewStyleOverride = nil
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, rainbowScheme: scheme) }
    }

    func setMapBranchColorMode(_ mode: MapBranchColorMode) {
        previewStyleOverride = nil
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, branchColorMode: mode) }
    }

    func setMapLayoutMode(_ mode: MapLayoutMode) {
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, layoutMode: mode) }
    }

    func setMapLineFinish(_ finish: MapLineFinishStyle) {
        recordUndoCheckpoint()
        app.perform { try repo.setMapPresentation(documentID, lineFinish: finish) }
    }

    func upsertRelation(_ relation: MindMapRelation) {
        recordUndoCheckpoint()
        app.perform { try repo.upsertRelation(documentID, relation) }
    }

    func deleteRelation(id: String) {
        recordUndoCheckpoint()
        app.perform { try repo.deleteRelation(documentID, id: id) }
    }

    func upsertGroup(_ group: MindMapGroup) {
        recordUndoCheckpoint()
        app.perform { try repo.upsertGroup(documentID, group) }
    }

    func deleteGroup(id: String) {
        recordUndoCheckpoint()
        app.perform { try repo.deleteGroup(documentID, id: id) }
    }

    /// Shows exactly `level` levels below the current root (hoisted node or document).
    func expand(toLevel level: Int) {
        app.perform { try repo.expand(documentID: documentID, under: hoisted, toLevel: level) }
    }

    /// Drag a node onto another in the mind map: it becomes the target's last child.
    func reparent(_ id: RowID, under target: RowID?) {
        guard id != target else { return }
        if let target, tree.isDescendant(target, of: id) { return }
        if tree.parent(of: id) == target, tree.children(of: target).last == id { return }
        recordUndoCheckpoint()
        app.perform {
            try repo.move(id, to: .lastChild(of: target ?? hoisted))
            if let target, tree[target]?.isCollapsed == true { try repo.setCollapsed(target, false) }
        }
    }

    /// `Cmd+Shift+C`: wraps the selected UTF-16 range in a cloze. Returns the new text and caret.
    func wrapCloze(_ id: RowID, text: String, selection: NSRange, sameCard: Bool = false) -> (String, Int)? {
        guard selection.length > 0, let range = Range(selection, in: text) else { return nil }
        guard let result = ClozeEditor.wrap(text, selection: range, strategy: sameCard ? .reuseLast : .next) else { return nil }
        setContent(id, result.text)
        let caret = result.text.utf16.distance(from: result.text.startIndex, to: result.insertedRange.upperBound)
        return (result.text, caret)
    }

    func toggleCollapsed(_ id: RowID) {
        guard let node = tree[id], tree.hasChildren(id) else { return }
        app.perform { try repo.setCollapsed(id, !node.isCollapsed) }
    }

    func setAllCollapsed(_ collapsed: Bool) {
        app.perform { try repo.setAllCollapsed(documentID: documentID, under: hoisted, collapsed) }
    }

    func toggleNote(_ id: RowID) {
        if expandedNotes.contains(id) {
            expandedNotes.remove(id)
            focus(id)
        } else {
            expandedNotes.insert(id)
            focus(id, note: true)
        }
    }

    func exportApkg() {
        app.transfer.beginExport(documentIDs: [documentID])
    }

    func exportMarkdownText() throws -> String {
        try repo.exportMarkdown(documentID: documentID, rootNodeID: hoisted)
    }

    func exportOPMLText() throws -> String {
        try repo.exportOPML(documentID: documentID, rootNodeID: hoisted)
    }

    func exportFreeMindText() throws -> String {
        try MindMapExporter(database: repo.database).exportFreeMindText(documentID: documentID, rootNodeID: hoisted)
    }

    func exportXMindData() throws -> Data {
        try MindMapExporter(database: repo.database).exportXMindData(documentID: documentID, rootNodeID: hoisted)
    }

    func reportError(_ error: Error) {
        app.show(error)
    }

    func reportInfo(_ message: String) {
        app.info(message)
    }

    // MARK: Hoist

    func hoist(_ id: RowID?) {
        hoisted = id
        if let id, let first = tree.children(of: id).first {
            focus(first)
        } else if let id, tree.children(of: id).isEmpty {
            insertChild(of: id)
        }
    }

    // MARK: Review

    func reviewBranch(_ id: RowID, updatesSchedule: Bool = true) {
        app.startReview(.subtree(id), updatesSchedule: updatesSchedule)
    }

    func reviewDocument() {
        app.startReview(.daily(documentID: documentID))
    }

    /// Reveals a node: expands ancestors, clears an incompatible hoist, focuses it.
    func reveal(_ id: RowID) {
        guard tree[id] != nil else { return }
        if let h = hoisted, h != id, !tree.isDescendant(id, of: h) { hoisted = nil }
        let collapsedAncestors = tree.ancestors(of: id).filter { tree[$0]?.isCollapsed == true }
        app.perform {
            for a in collapsedAncestors { try repo.setCollapsed(a, false) }
        }
        focus(id)
    }
}
