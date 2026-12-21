import Foundation
import MindAnkiModels

/// In-memory index over the flat `outline_nodes` rows of one document.
///
/// Built once per database change (cheap: O(n log n)), then shared by the
/// outliner (flattened visible rows), the mind map (layout input), card
/// projection (children lists, breadcrumbs) and subtree review.
public struct OutlineTree: Sendable, Hashable {
    public private(set) var nodes: [RowID: OutlineNode]
    /// Ordered children per parent; key `nil` = document top level.
    public private(set) var childrenByParent: [RowID?: [RowID]]

    public init(nodes list: [OutlineNode]) {
        var nodes: [RowID: OutlineNode] = [:]
        var children: [RowID?: [OutlineNode]] = [:]
        for node in list {
            guard let id = node.id else { continue }
            nodes[id] = node
        }
        for node in nodes.values {
            // A node whose parent is missing is treated as top level (defensive).
            let parent = node.parentID.flatMap { nodes[$0] == nil ? nil : $0 }
            children[parent, default: []].append(node)
        }
        self.nodes = nodes
        self.childrenByParent = children.mapValues { siblings in
            siblings.sorted { ($0.sortOrder, $0.id ?? 0) < ($1.sortOrder, $1.id ?? 0) }.compactMap(\.id)
        }
    }

    public var roots: [RowID] { childrenByParent[nil] ?? [] }
    public var isEmpty: Bool { nodes.isEmpty }
    public subscript(id: RowID) -> OutlineNode? { nodes[id] }

    public func children(of id: RowID?) -> [RowID] { childrenByParent[id] ?? [] }
    public func hasChildren(_ id: RowID) -> Bool { !(childrenByParent[id]?.isEmpty ?? true) }

    /// Effective parent (nil if top level or orphaned).
    public func parent(of id: RowID) -> RowID? {
        guard let p = nodes[id]?.parentID, nodes[p] != nil else { return nil }
        return p
    }

    /// Ancestors from the root down to (excluding) `id`.
    public func ancestors(of id: RowID) -> [RowID] {
        var chain: [RowID] = []
        var cursor = parent(of: id)
        var guardCount = 0
        while let c = cursor, guardCount < 10_000 {
            chain.append(c)
            cursor = parent(of: c)
            guardCount += 1
        }
        return chain.reversed()
    }

    public func siblings(of id: RowID) -> [RowID] { children(of: parent(of: id)) }

    public func previousSibling(of id: RowID) -> RowID? {
        let s = siblings(of: id)
        guard let i = s.firstIndex(of: id), i > 0 else { return nil }
        return s[i - 1]
    }

    public func nextSibling(of id: RowID) -> RowID? {
        let s = siblings(of: id)
        guard let i = s.firstIndex(of: id), i + 1 < s.count else { return nil }
        return s[i + 1]
    }

    /// Pre-order list of `id` and all descendants.
    public func subtree(of id: RowID) -> [RowID] {
        var result: [RowID] = []
        var stack = [id]
        while let top = stack.popLast() {
            result.append(top)
            stack.append(contentsOf: children(of: top).reversed())
        }
        return result
    }

    public func isDescendant(_ id: RowID, of ancestor: RowID) -> Bool {
        ancestors(of: id).contains(ancestor)
    }

    // MARK: Visible rows

    public struct Row: Sendable, Hashable, Identifiable {
        public var id: RowID
        public var depth: Int
        public var hasChildren: Bool
        public var isCollapsed: Bool
    }

    /// Flattened rows for the outliner, honouring collapse. `hoisted` limits the
    /// view to that node's descendants (the node itself is rendered as a title).
    public func visibleRows(hoisted: RowID? = nil) -> [Row] {
        var rows: [Row] = []
        func walk(_ parent: RowID?, depth: Int) {
            for id in children(of: parent) {
                guard let node = nodes[id] else { continue }
                let kids = hasChildren(id)
                rows.append(Row(id: id, depth: depth, hasChildren: kids, isCollapsed: node.isCollapsed))
                if kids && !node.isCollapsed { walk(id, depth: depth + 1) }
            }
        }
        walk(hoisted, depth: 0)
        return rows
    }

    /// Row preceding `id` in the visible list (used for focus after delete / Up arrow).
    public func visiblePredecessor(of id: RowID, hoisted: RowID? = nil) -> RowID? {
        let rows = visibleRows(hoisted: hoisted)
        guard let i = rows.firstIndex(where: { $0.id == id }), i > 0 else { return nil }
        return rows[i - 1].id
    }

    public func visibleSuccessor(of id: RowID, hoisted: RowID? = nil) -> RowID? {
        let rows = visibleRows(hoisted: hoisted)
        guard let i = rows.firstIndex(where: { $0.id == id }), i + 1 < rows.count else { return nil }
        return rows[i + 1].id
    }

    /// Plain-text breadcrumb titles (clozes revealed, tags kept).
    public func breadcrumb(for id: RowID, includeSelf: Bool = false) -> [String] {
        var ids = ancestors(of: id)
        if includeSelf { ids.append(id) }
        return ids.compactMap { nodes[$0].map { ClozeRenderer.plainText($0.content) } }
    }
}

// MARK: - Card projection

/// Text projection of one flashcard, computed from the live outline.
public struct CardProjection: Sendable, Hashable {
    public var cardType: CardType
    public var clozeIndex: Int
    /// Raw node content (with cloze markup) – used for cloze rendering.
    public var source: String
    public var note: String?
    /// Plain text of the direct children (for `qa_children`).
    public var childItems: [String]
    public var breadcrumb: [String]

    public init(cardType: CardType, clozeIndex: Int, source: String, note: String?, childItems: [String], breadcrumb: [String]) {
        self.cardType = cardType
        self.clozeIndex = clozeIndex
        self.source = source
        self.note = note
        self.childItems = childItems
        self.breadcrumb = breadcrumb
    }

    public init?(card: Flashcard, tree: OutlineTree) {
        guard let node = tree[card.nodeID] else { return nil }
        self.init(
            cardType: card.cardType,
            clozeIndex: card.clozeIndex,
            source: node.content,
            note: node.hasNote ? node.note : nil,
            childItems: tree.children(of: card.nodeID).compactMap { tree[$0].map { ClozeRenderer.plainText($0.content) } },
            breadcrumb: tree.breadcrumb(for: card.nodeID)
        )
    }

    /// Question side as plain text.
    public var frontText: String {
        switch cardType {
        case .cloze: ClozeRenderer.plainText(source, activeIndex: clozeIndex, side: .front)
        case .qaNote, .qaChildren: ClozeRenderer.plainText(source)
        }
    }

    /// Answer side as plain text (lines).
    public var backText: String {
        switch cardType {
        case .cloze:
            return [ClozeRenderer.plainText(source, activeIndex: clozeIndex, side: .back), note].compactMap { $0 }.joined(separator: "\n\n")
        case .qaNote:
            return note ?? ""
        case .qaChildren:
            let list = childItems.map { "• " + $0 }.joined(separator: "\n")
            return [list, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
    }
}
