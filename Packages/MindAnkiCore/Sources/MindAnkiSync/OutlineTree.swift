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

    /// Automatic sequence prefix (`1.`, `1.2`, `①`, `A.`, `Ⅰ.`) for `id`, or `nil` when unnumbered.
    public func numberPrefix(for id: RowID) -> String? {
        guard let node = nodes[id], node.numbering != .none else { return nil }
        let sibs = siblings(of: id)
        let idx = sibs.firstIndex(of: id) ?? 0
        if node.numbering == .hierarchical {
            let chain = ancestors(of: id) + [id]
            // Start from the highest numbered ancestor down to `id`.
            let firstNumbered = chain.firstIndex { nodes[$0]?.numbering != NodeNumbering.none } ?? (chain.count - 1)
            let parts = chain[firstNumbered...].map { cid -> String in
                let s = siblings(of: cid)
                return "\((s.firstIndex(of: cid) ?? 0) + 1)"
            }
            return parts.count == 1 ? "\(parts[0])." : parts.joined(separator: ".")
        }
        return node.numbering.format(index: idx)
    }
}

// MARK: - Card projection

/// One line of a branch card's answer: a descendant of the card node.
public struct BranchItem: Sendable, Hashable {
    /// Plain text (clozes revealed, tags kept).
    public var text: String
    /// 0 = direct child of the card node, 1 = grandchild, …
    public var depth: Int
    /// Plain note of that descendant, if any.
    public var note: String?
    public var isDone: Bool
    /// Stickers, priority badges, symbols, and colour dots attached to this descendant.
    public var markers: [NodeMarker]

    public init(text: String, depth: Int, note: String? = nil, isDone: Bool = false, markers: [NodeMarker] = []) {
        self.text = text
        self.depth = depth
        self.note = note
        self.isDone = isDone
        self.markers = markers
    }
}

/// Text projection of one flashcard, computed from the live outline.
public struct CardProjection: Sendable, Hashable {
    /// Hard cap on answer lines so a card on a huge branch stays reviewable.
    public static let maxBranchItems = 400

    public var cardType: CardType
    public var clozeIndex: Int
    /// Raw node content (with cloze markup) – used for cloze rendering.
    public var source: String
    public var note: String?
    /// Stickers, priority badges, symbols, and colour dots attached to the card's own node.
    public var frontMarkers: [NodeMarker]
    /// Plain text of the direct children.
    public var childItems: [String]
    /// The whole subtree below the card node in pre-order (branch cards & QA nodes with children).
    public var branch: [BranchItem]
    /// `true` when `branch` was cut at `maxBranchItems`.
    public var branchTruncated: Bool
    public var breadcrumb: [String]
    /// Full rendered Anki HTML/CSS when imported from an external styled deck.
    public var richFrontHTML: String?
    public var richBackHTML: String?
    public var richCSS: String?
    /// Structured payload when created via standalone「新建卡片」preset templates.
    public var standalonePayload: StandaloneCardPayload?

    public var hasRichHTML: Bool {
        if let f = richFrontHTML, !f.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if let b = richBackHTML, !b.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return false
    }

    public init(
        cardType: CardType,
        clozeIndex: Int,
        source: String,
        note: String?,
        frontMarkers: [NodeMarker] = [],
        childItems: [String],
        branch: [BranchItem]? = nil,
        branchTruncated: Bool = false,
        breadcrumb: [String],
        richFrontHTML: String? = nil,
        richBackHTML: String? = nil,
        richCSS: String? = nil,
        standalonePayload: StandaloneCardPayload? = nil
    ) {
        self.cardType = cardType
        self.clozeIndex = clozeIndex
        self.source = source
        self.note = note
        self.frontMarkers = frontMarkers
        self.childItems = childItems
        self.branch = branch ?? childItems.map { BranchItem(text: $0, depth: 0) }
        self.branchTruncated = branchTruncated
        self.breadcrumb = breadcrumb
        self.richFrontHTML = richFrontHTML
        self.richBackHTML = richBackHTML
        self.richCSS = richCSS
        self.standalonePayload = standalonePayload
    }

    public init?(card: Flashcard, tree: OutlineTree) {
        guard let node = tree[card.nodeID] else { return nil }
        let (branch, truncated) = Self.branch(of: card.nodeID, in: tree)
        let frontRich: String?
        let backRich: String?
        if card.cardType == .cloze {
            frontRich = node.richFrontHTML.map { ClozeRenderer.renderHTML(in: $0, activeIndex: card.clozeIndex, side: .front) }
            backRich = node.richBackHTML.map { ClozeRenderer.renderHTML(in: $0, activeIndex: card.clozeIndex, side: .back) }
        } else {
            frontRich = node.richFrontHTML
            backRich = node.richBackHTML
        }
        self.init(
            cardType: card.cardType,
            clozeIndex: card.clozeIndex,
            source: node.content,
            note: node.hasNote ? node.note : nil,
            frontMarkers: node.markerList,
            childItems: tree.children(of: card.nodeID).compactMap { tree[$0].map { ClozeRenderer.plainText($0.content) } },
            branch: branch,
            branchTruncated: truncated,
            breadcrumb: tree.breadcrumb(for: card.nodeID),
            richFrontHTML: frontRich,
            richBackHTML: backRich,
            richCSS: node.richCSS,
            standalonePayload: node.standaloneCardPayload
        )
    }

    /// Pre-order descendants of `id` (collapse state is ignored: a card always
    /// shows the full branch including markers, stickers, icons, and notes).
    public static func branch(of id: RowID, in tree: OutlineTree, limit: Int = maxBranchItems) -> ([BranchItem], Bool) {
        var items: [BranchItem] = []
        var truncated = false
        func walk(_ parent: RowID, depth: Int) {
            for child in tree.children(of: parent) {
                guard let n = tree[child] else { continue }
                if items.count >= limit { truncated = true; return }
                items.append(BranchItem(
                    text: ClozeRenderer.plainText(n.content),
                    depth: depth,
                    note: n.hasNote ? n.note : nil,
                    isDone: n.isDone,
                    markers: n.markerList
                ))
                walk(child, depth: depth + 1)
                if truncated { return }
            }
        }
        walk(id, depth: 0)
        return (items, truncated)
    }

    /// Question side as plain text (with any node markers/stickers prefixed).
    public var frontText: String {
        let prefix = NodeMarker.prefixString(for: frontMarkers)
        switch cardType {
        case .cloze: return prefix + ClozeRenderer.plainText(source, activeIndex: clozeIndex, side: .front)
        case .qaNote, .qaChildren: return prefix + ClozeRenderer.plainText(source)
        }
    }

    /// Answer side as plain text (lines). Includes descendant subtree (with markers & child notes)
    /// whenever children exist, plus the node's own note.
    public var backText: String {
        func formattedBranchList() -> String {
            var lines: [String] = []
            for item in branch {
                let indent = String(repeating: "  ", count: item.depth)
                let markerPrefix = NodeMarker.prefixString(for: item.markers)
                lines.append("\(indent)• \(markerPrefix)\(item.text)")
                if let childNote = item.note?.trimmingCharacters(in: .whitespacesAndNewlines), !childNote.isEmpty {
                    lines.append("\(indent)  \(childNote)")
                }
            }
            if branchTruncated { lines.append("…") }
            return lines.joined(separator: "\n")
        }

        switch cardType {
        case .cloze:
            return [ClozeRenderer.plainText(source, activeIndex: clozeIndex, side: .back), note].compactMap { $0 }.joined(separator: "\n\n")
        case .qaNote:
            let list = branch.isEmpty ? nil : formattedBranchList()
            return [note, list].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        case .qaChildren:
            let list = formattedBranchList()
            return [list, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
    }
}
