import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import MindAnkiModels

/// Tidy tree layouts for the mind map, based on Reingold–Tilford contour
/// merging adapted to variable-size nodes:
///
/// 1. Post-order: each subtree keeps a per-depth contour (min / max along the
///    *breadth* axis, relative to the subtree root's centre line).
/// 2. Siblings are stacked so that, at *every* shared depth, the next subtree's
///    contour clears the accumulated contour by `siblingGap` (small subtrees
///    tuck under wide neighbours).
/// 3. A parent is centred between its first and last child.
/// 4. Pre-order: absolute coordinates; each depth forms an aligned column (or
///    row), `levelGap` apart.
///
/// Structures:
/// - `.right` / `.left`: logic chart growing to one side.
/// - `.balanced`: root in the centre, top-level branches split between both
///   sides by subtree size (first half right, second half left, both top-down).
/// - `.down`: organisation chart (breadth axis = x).
/// - `.tree`: indented directory tree below the root.
///
/// All output coordinates are normalised so `bounds.origin == .zero`.
public enum MindMapLayout {
    public struct Config: Sendable, Hashable {
        /// Gap between depth columns (horizontal structures).
        public var horizontalGap: CGFloat
        /// Gap between siblings (horizontal structures).
        public var verticalGap: CGFloat
        public var structure: MapStructure
        /// Indentation step of the `.tree` structure.
        public var treeIndent: CGFloat

        public init(
            horizontalGap: CGFloat = 56,
            verticalGap: CGFloat = 14,
            structure: MapStructure = .right,
            treeIndent: CGFloat = 30
        ) {
            self.horizontalGap = horizontalGap
            self.verticalGap = verticalGap
            self.structure = structure
            self.treeIndent = treeIndent
        }

        /// Gaps for the vertical (organisation chart) structure.
        var downLevelGap: CGFloat { max(36, verticalGap * 3) }
        var downSiblingGap: CGFloat { max(16, verticalGap + 4) }
    }

    /// Node key: `nil` = the (virtual) root, e.g. the document title.
    public typealias Key = RowID?

    /// Direction in which a node sits relative to its parent (and in which its
    /// own children grow). The root carries the structure's main direction.
    public enum Direction: Sendable, Hashable {
        case right, left, down, indent
    }

    public struct Frame: Sendable, Equatable {
        public var key: Key
        public var rect: CGRect
        public var depth: Int
        public var hasHiddenChildren: Bool
        public var direction: Direction
        public var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

        /// Index of the top-level branch this node belongs to (`nil` for the root).
        public var branchIndex: Int?
    }

    public struct Edge: Sendable, Hashable {
        public var from: Key
        public var to: Key
    }

    public struct Result: Sendable {
        public var frames: [Key: Frame]
        /// Pre-order, parents before children.
        public var order: [Key]
        public var edges: [Edge]
        public var bounds: CGRect

        public func frame(_ key: Key) -> Frame? { frames[key] }
    }

    // MARK: - Entry point

    /// - Parameters:
    ///   - root: node id to use as root, or `nil` for a virtual root whose
    ///     children are the document's top-level nodes.
    ///   - rootSize: size of the virtual root (ignored when `root` is a node).
    ///   - size: measured size of a node's label.
    public static func layout(
        tree: OutlineTree,
        root: RowID?,
        rootSize: CGSize = CGSize(width: 160, height: 44),
        config: Config = Config(),
        size: (RowID) -> CGSize
    ) -> Result {
        var items: [Item] = []
        func build(_ key: Key, depth: Int, branch: Int?) -> Int {
            let index = items.count
            let s: CGSize = key.map(size) ?? rootSize
            let collapsed = depth > 0 && (key.flatMap { tree[$0]?.isCollapsed } ?? false)
            let kids = tree.children(of: key)
            items.append(Item(key: key, size: s, children: [], depth: depth, hidden: collapsed && !kids.isEmpty, branch: branch))
            if !collapsed {
                var childIdx: [Int] = []
                for (k, kid) in kids.enumerated() {
                    childIdx.append(build(kid, depth: depth + 1, branch: depth == 0 ? k : branch))
                }
                items[index].children = childIdx
            }
            return index
        }
        let rootIndex = build(root, depth: 0, branch: nil)
        var engine = Engine(items: items, config: config)
        let rootKids = engine.items[rootIndex].children

        switch config.structure {
        case .right:
            engine.placeRoot(rootIndex, direction: .right)
            engine.layoutSide(rootIndex, kids: rootKids, direction: .right)
        case .left:
            engine.placeRoot(rootIndex, direction: .left)
            engine.layoutSide(rootIndex, kids: rootKids, direction: .left)
        case .down:
            engine.placeRoot(rootIndex, direction: .down)
            engine.layoutSide(rootIndex, kids: rootKids, direction: .down)
        case .balanced:
            engine.placeRoot(rootIndex, direction: .right)
            let (right, left) = engine.split(rootKids)
            engine.layoutSide(rootIndex, kids: right, direction: .right)
            engine.layoutSide(rootIndex, kids: left, direction: .left)
        case .tree:
            engine.layoutIndented(rootIndex)
        }
        return engine.result(rootIndex: rootIndex)
    }

    // MARK: - Visible structure

    struct Item {
        var key: Key
        var size: CGSize
        var children: [Int]
        var depth: Int
        var hidden: Bool
        var branch: Int?
    }

    // MARK: - Engine

    struct Engine {
        var items: [Item]
        let config: Config
        /// Absolute rects (root centred at the origin before normalisation).
        var rects: [Int: CGRect] = [:]
        var directions: [Int: Direction] = [:]

        init(items: [Item], config: Config) {
            self.items = items
            self.config = config
        }

        mutating func placeRoot(_ i: Int, direction: Direction) {
            let s = items[i].size
            rects[i] = CGRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height)
            directions[i] = direction
        }

        /// Splits top-level branches for the balanced structure: the first
        /// branches (by order) go right until they hold about half the weight.
        func split(_ kids: [Int]) -> (right: [Int], left: [Int]) {
            guard kids.count > 1 else { return (kids, []) }
            let weights = kids.map { extent($0) }
            let total = weights.reduce(0, +)
            var acc: CGFloat = 0
            var cut = kids.count
            for (k, w) in weights.enumerated() {
                // Put branch k on the right if that keeps the right side closer to half.
                if acc + w / 2 > total / 2, k > 0 { cut = k; break }
                acc += w
            }
            cut = min(max(cut, 1), kids.count - 1)
            return (Array(kids[..<cut]), Array(kids[cut...]))
        }

        /// Breadth extent of a subtree (sum of leaf heights; used only for balancing).
        func extent(_ i: Int) -> CGFloat {
            let item = items[i]
            let own = item.size.height + config.verticalGap
            guard !item.children.isEmpty else { return own }
            return max(own, item.children.reduce(0) { $0 + extent($1) })
        }

        // MARK: Tidy (contour) layout for one side

        mutating func layoutSide(_ rootIndex: Int, kids: [Int], direction: Direction) {
            guard !kids.isEmpty else { return }
            let vertical = direction == .down
            let siblingGap = vertical ? config.downSiblingGap : config.verticalGap
            let levelGap = vertical ? config.downLevelGap : config.horizontalGap
            func breadth(_ i: Int) -> CGFloat { vertical ? items[i].size.width : items[i].size.height }
            func depthSize(_ i: Int) -> CGFloat { vertical ? items[i].size.height : items[i].size.width }

            // Collect this side's subtree, column sizes per depth.
            var levelSize: [Int: CGFloat] = [0: depthSize(rootIndex)]
            var stack = kids
            while let i = stack.popLast() {
                levelSize[items[i].depth] = max(levelSize[items[i].depth] ?? 0, depthSize(i))
                stack.append(contentsOf: items[i].children)
            }
            // Distance from the root centre to the near edge of each level.
            var levelStart: [Int: CGFloat] = [:]
            let maxDepth = levelSize.keys.max() ?? 0
            if maxDepth >= 1 {
                levelStart[1] = depthSize(rootIndex) / 2 + levelGap
                if maxDepth >= 2 {
                    for d in 2...maxDepth {
                        levelStart[d] = (levelStart[d - 1] ?? 0) + (levelSize[d - 1] ?? 0) + levelGap
                    }
                }
            }

            // Post-order contour merge; offset[i] = child centre relative to parent centre.
            var offset: [Int: CGFloat] = [:]
            typealias Contour = [(lo: CGFloat, hi: CGFloat)]
            func merge(_ children: [Int]) -> (Contour, [CGFloat]) {
                var acc: Contour = []
                var positions: [CGFloat] = []
                for child in children {
                    let c = contour(child)
                    var y: CGFloat = 0
                    if !acc.isEmpty {
                        y = -CGFloat.infinity
                        for level in 0..<min(acc.count, c.count) {
                            y = max(y, acc[level].hi + siblingGap - c[level].lo)
                        }
                    }
                    positions.append(y)
                    for level in 0..<c.count {
                        let lo = c[level].lo + y, hi = c[level].hi + y
                        if level < acc.count {
                            acc[level] = (min(acc[level].lo, lo), max(acc[level].hi, hi))
                        } else {
                            acc.append((lo, hi))
                        }
                    }
                }
                return (acc, positions)
            }
            func contour(_ i: Int) -> Contour {
                let b = breadth(i)
                var mine: Contour = [(-b / 2, b / 2)]
                let children = items[i].children
                guard !children.isEmpty else { return mine }
                let (acc, positions) = merge(children)
                let mid = ((positions.first ?? 0) + (positions.last ?? 0)) / 2
                for (k, child) in children.enumerated() { offset[child] = positions[k] - mid }
                for level in acc.indices { mine.append((acc[level].lo - mid, acc[level].hi - mid)) }
                return mine
            }
            let (_, positions) = merge(kids)
            let mid = ((positions.first ?? 0) + (positions.last ?? 0)) / 2
            for (k, child) in kids.enumerated() { offset[child] = positions[k] - mid }

            // Pre-order placement.
            func place(_ i: Int, centre: CGFloat) {
                let item = items[i]
                let start = levelStart[item.depth] ?? 0
                let s = item.size
                let rect: CGRect
                switch direction {
                case .right: rect = CGRect(x: start, y: centre - s.height / 2, width: s.width, height: s.height)
                case .left: rect = CGRect(x: -start - s.width, y: centre - s.height / 2, width: s.width, height: s.height)
                case .down: rect = CGRect(x: centre - s.width / 2, y: start, width: s.width, height: s.height)
                case .indent: rect = .zero
                }
                rects[i] = rect
                directions[i] = direction
                for child in item.children { place(child, centre: centre + (offset[child] ?? 0)) }
            }
            for child in kids { place(child, centre: offset[child] ?? 0) }
        }

        // MARK: Indented tree

        mutating func layoutIndented(_ rootIndex: Int) {
            let s = items[rootIndex].size
            rects[rootIndex] = CGRect(origin: .zero, size: s)
            directions[rootIndex] = .indent
            var cursor = s.height + config.verticalGap * 1.5
            func walk(_ i: Int, x: CGFloat) {
                for child in items[i].children {
                    let size = items[child].size
                    rects[child] = CGRect(x: x, y: cursor, width: size.width, height: size.height)
                    directions[child] = .indent
                    cursor += size.height + config.verticalGap * 0.6
                    walk(child, x: x + config.treeIndent)
                }
            }
            walk(rootIndex, x: config.treeIndent)
        }

        // MARK: Output

        func result(rootIndex: Int) -> Result {
            var bounds = CGRect.null
            for r in rects.values { bounds = bounds.union(r) }
            if bounds.isNull { bounds = .zero }
            let dx = -bounds.minX, dy = -bounds.minY

            var frames: [Key: Frame] = [:]
            var order: [Key] = []
            var edges: [Edge] = []
            func emit(_ i: Int) {
                guard let rect = rects[i] else { return }
                let item = items[i]
                frames[item.key] = Frame(
                    key: item.key,
                    rect: rect.offsetBy(dx: dx, dy: dy),
                    depth: item.depth,
                    hasHiddenChildren: item.hidden,
                    direction: directions[i] ?? .right,
                    branchIndex: item.branch
                )
                order.append(item.key)
                for child in item.children where rects[child] != nil {
                    edges.append(Edge(from: item.key, to: items[child].key))
                    emit(child)
                }
            }
            emit(rootIndex)
            return Result(frames: frames, order: order, edges: edges,
                          bounds: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height))
        }
    }
}
