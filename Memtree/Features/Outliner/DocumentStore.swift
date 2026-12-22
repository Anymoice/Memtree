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
        case .outline: "list.bullet.indent"
        case .mindMap: "point.3.connected.trianglepath.dotted"
        case .split: "rectangle.split.2x1"
        }
    }
}

/// Live state of one open document. The database is the source of truth: this
/// store observes `outline_nodes` + `flashcards` and turns user intents into
/// repository calls; it never mutates its own copy of the tree.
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

    var hoisted: RowID?
    var viewMode: DocumentViewMode = DocumentViewMode.preferredDefault
    var heatmap = false
    /// Node with keyboard focus in the outline (or selection in the mind map).
    var focusedNodeID: RowID?
    var focusRequest: FocusRequest?
    /// Nodes whose note editor is expanded.
    var expandedNotes: Set<RowID> = []
    /// One-shot triggers for canvas commands from native toolbar menus.
    var exportPNGToken: UUID?
    var sharePNGToken: UUID?
    var sharedPNGURL: URL?
    var centerRootToken: UUID?
    var fitViewportToken: UUID?
    var zoomByToken: CGFloat = 1
    var zoomTrigger: UUID?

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

    private func apply(_ snap: Snapshot) {
        document = snap.document
        let newTree = OutlineTree(nodes: snap.nodes)
        if newTree != tree { tree = newTree }
        let grouped = Dictionary(grouping: snap.cards, by: \.nodeID)
        if grouped != cardsByNode { cardsByNode = grouped }
        let m = ReviewRepository.mastery(cards: snap.cards, now: .now, studyDay: app.studyDay)
        if m != mastery { mastery = m }
        if let h = hoisted, tree[h] == nil { hoisted = nil }
        isLoaded = true
    }

    // MARK: Derived

    var title: String { document?.title ?? "" }

    var visibleRows: [OutlineTree.Row] { tree.visibleRows(hoisted: hoisted) }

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
        let old = tree[id]?.content ?? ""
        guard old != text else { return }
        if let precountedTypedChars {
            app.recordTypedCount(precountedTypedChars, documentID: documentID)
        } else {
            app.recordTypedDelta(from: old, to: text, documentID: documentID, isExplicitPaste: isPaste, hadMarkedIME: hadIME)
        }
        app.perform { try repo.updateNode(id, content: text) }
    }

    func setNote(_ id: RowID, _ text: String, isPaste: Bool = false, hadIME: Bool = false, precountedTypedChars: Int? = nil) {
        let old = tree[id]?.note ?? ""
        guard old != text else { return }
        if let precountedTypedChars {
            app.recordTypedCount(precountedTypedChars, documentID: documentID)
        } else {
            app.recordTypedDelta(from: old, to: text, documentID: documentID, isExplicitPaste: isPaste, hadMarkedIME: hadIME)
        }
        app.perform { try repo.updateNode(id, note: .some(text.isEmpty ? nil : text)) }
    }

    func rename(_ title: String, isPaste: Bool = false, hadIME: Bool = false) {
        let old = self.title
        if old != title {
            app.recordTypedDelta(from: old, to: title, documentID: documentID, isExplicitPaste: isPaste, hadMarkedIME: hadIME)
        }
        app.perform { try repo.renameDocument(documentID, to: title) }
    }

    /// Return: split at caret (tail becomes a new sibling / first child).
    func split(_ id: RowID, head: String, tail: String) {
        app.perform {
            let new = try repo.split(id, headContent: head, tailContent: tail)
            focus(new.id!, caret: .start)
        }
    }

    func insertSibling(after id: RowID, content: String = "") {
        guard let node = tree[id] else { return }
        app.perform {
            let new = try repo.insertNode(documentID: node.documentID, .after(id), content: content)
            focus(new.id!, caret: .end)
        }
    }

    func insertChild(of id: RowID?, content: String = "") {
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
        app.perform {
            if try repo.indent(id) { focus(id, caret: caret.map(CaretPosition.offset) ?? .end) }
        }
    }

    func outdent(_ id: RowID, caret: Int? = nil) {
        app.perform {
            if try repo.outdent(id, boundary: hoisted) { focus(id, caret: caret.map(CaretPosition.offset) ?? .end) }
        }
    }

    func move(_ id: RowID, _ direction: OutlineRepository.Direction, caret: Int? = nil) {
        app.perform {
            if try repo.move(id, direction) { focus(id, caret: caret.map(CaretPosition.offset) ?? .end) }
        }
    }

    /// Drag & drop reorder.
    func move(_ id: RowID, to placement: OutlineRepository.Placement) {
        app.perform { try repo.move(id, to: placement) }
    }

    /// Backspace on an empty node: delete it and focus the end of the previous row.
    func deleteIfEmpty(_ id: RowID) {
        guard let node = tree[id], node.content.isEmpty, !tree.hasChildren(id) else { return }
        let previous = tree.visiblePredecessor(of: id, hoisted: hoisted)
        // Keep at least one node in an empty document / hoisted view.
        if previous == nil && visibleRows.count <= 1 { return }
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
        app.perform {
            try repo.updateNode(previous, content: prevNode.content + node.content)
            try repo.deleteNode(id)
            focus(previous, caret: .offset(caret))
        }
    }

    func delete(_ id: RowID) {
        let previous = tree.visiblePredecessor(of: id, hoisted: hoisted)
        app.perform {
            try repo.deleteNode(id)
            if let previous { focusedNodeID = previous }
        }
    }

    func duplicate(_ id: RowID) {
        app.perform { _ = try repo.duplicate(id) }
    }

    /// `Cmd+K`.
    func toggleQA(_ id: RowID) {
        app.perform {
            let mode = try repo.toggleQACard(id)
            if mode == .note, !(tree[id]?.hasNote ?? false) {
                expandedNotes.insert(id)
                focus(id, note: true)
            }
        }
    }

    func setQAMode(_ id: RowID, _ mode: QACardMode) {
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

    // MARK: Formatting

    /// Nodes a format command applies to: the focused / selected node.
    var formatTargets: [RowID] {
        guard let id = focusedNodeID, tree[id] != nil else { return [] }
        return [id]
    }

    var focusedNode: OutlineNode? { focusedNodeID.flatMap { tree[$0] } }

    func setHeading(_ level: Int, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        app.perform { try repo.setHeading(ids, level) }
    }

    func toggleStyle(_ style: NodeTextStyle, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        app.perform { try repo.toggleTextStyle(ids, style) }
    }

    func setTextColor(_ color: NodeColor?, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        app.perform { try repo.setTextColor(ids, color) }
    }

    func setHighlight(_ color: NodeColor?, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        app.perform { try repo.setHighlight(ids, color) }
    }

    func toggleDone(ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        app.perform { try repo.toggleDone(ids) }
    }

    func clearFormatting(ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        app.perform { try repo.clearFormatting(ids) }
    }

    func setCustomWidth(_ width: Int?, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        guard !ids.isEmpty else { return }
        app.perform { try repo.setCustomWidth(ids, width) }
    }

    enum NumberingScope {
        /// Number the target node and all its siblings (`1. 2. 3.`).
        case siblings
        /// Number the direct children (or full subtree for `.hierarchical`) under `parent` (`nil` = top level).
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
        app.perform { try repo.setNumbering(ids, numbering) }
    }

    func toggleMarker(_ marker: NodeMarker, ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        guard !ids.isEmpty else { return }
        app.perform { try repo.toggleMarker(ids, marker) }
    }

    func clearMarkers(ids: [RowID]? = nil) {
        let ids = ids ?? formatTargets
        guard !ids.isEmpty else { return }
        app.perform { try repo.clearMarkers(ids) }
    }

    // MARK: Map presentation & XMind annotations

    var mapStructure: MapStructure { document?.mapStructure ?? .balanced }
    var mapTheme: MapTheme { document?.mapTheme ?? .mist }
    var mapEdge: MapEdgeStyle { document?.mapEdge ?? .curve }
    var mapRelations: [MindMapRelation] { document?.mapRelations ?? [] }
    var mapGroups: [MindMapGroup] { document?.mapGroups ?? [] }

    func setMapStructure(_ structure: MapStructure) {
        app.perform { try repo.setMapPresentation(documentID, structure: structure) }
    }

    func setMapTheme(_ theme: MapTheme) {
        app.perform { try repo.setMapPresentation(documentID, theme: theme) }
    }

    func setMapEdge(_ edge: MapEdgeStyle) {
        app.perform { try repo.setMapPresentation(documentID, edge: edge) }
    }

    func upsertRelation(_ relation: MindMapRelation) {
        app.perform { try repo.upsertRelation(documentID, relation) }
    }

    func deleteRelation(id: String) {
        app.perform { try repo.deleteRelation(documentID, id: id) }
    }

    func upsertGroup(_ group: MindMapGroup) {
        app.perform { try repo.upsertGroup(documentID, group) }
    }

    func deleteGroup(id: String) {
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
        app.perform {
            try repo.move(id, to: .lastChild(of: target ?? hoisted))
            if let target, tree[target]?.isCollapsed == true { try repo.setCollapsed(target, false) }
        }
    }

    /// `Cmd+Shift+C`: wraps the selected UTF-16 range in a cloze. Returns the new text and caret.
    /// `sameCard` (`Cmd+Option+Shift+C`) reuses the last ordinal, like Anki.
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

    func reportError(_ error: Error) {
        app.show(error)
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
