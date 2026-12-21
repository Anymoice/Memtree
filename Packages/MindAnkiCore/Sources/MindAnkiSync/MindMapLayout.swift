import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import MindAnkiModels

/// Tidy horizontal tree layout for the mind map (root on the left, branches
/// growing right), based on Reingold–Tilford contour merging adapted to
/// variable-size nodes:
///
/// 1. Post-order: each subtree keeps a per-depth contour (min top / max bottom
///    relative to the subtree root's centre line).
/// 2. Siblings are stacked so that, at *every* shared depth, the next subtree's
///    top contour clears the accumulated bottom contour by `verticalGap`
///    (this is what lets small subtrees tuck under wide neighbours).
/// 3. A parent is centred between its first and last child.
/// 4. Pre-order: absolute coordinates; column x = max right edge of the
///    previous depth + `horizontalGap` (keeps columns aligned like Mubu).
public enum MindMapLayout {
    public struct Config: Sendable, Hashable {
        public var horizontalGap: CGFloat
        public var verticalGap: CGFloat
        public init(horizontalGap: CGFloat = 56, verticalGap: CGFloat = 14) {
            self.horizontalGap = horizontalGap
            self.verticalGap = verticalGap
        }
    }

    /// Node key: `nil` = the (virtual) root, e.g. the document title.
    public typealias Key = RowID?

    public struct Frame: Sendable, Equatable {
        public var key: Key
        public var rect: CGRect
        public var depth: Int
        public var hasHiddenChildren: Bool
        public var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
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
        // Build visible structure.
        struct Item {
            var key: Key
            var size: CGSize
            var children: [Int]
            var depth: Int
            var hidden: Bool
        }
        var items: [Item] = []
        func build(_ key: Key, depth: Int) -> Int {
            let index = items.count
            let s: CGSize = key.map(size) ?? rootSize
            let collapsed = key.flatMap { tree[$0]?.isCollapsed } ?? false
            let kids = tree.children(of: key)
            items.append(Item(key: key, size: s, children: [], depth: depth, hidden: collapsed && !kids.isEmpty))
            if !collapsed {
                var childIdx: [Int] = []
                for kid in kids { childIdx.append(build(kid, depth: depth + 1)) }
                items[index].children = childIdx
            }
            return index
        }
        let rootIndex = build(root, depth: 0)

        // Column widths per depth.
        var columnWidth: [Int: CGFloat] = [:]
        for item in items { columnWidth[item.depth] = max(columnWidth[item.depth] ?? 0, item.size.width) }
        var columnX: [Int: CGFloat] = [0: 0]
        let maxDepth = columnWidth.keys.max() ?? 0
        if maxDepth > 0 {
            for d in 1...maxDepth {
                columnX[d] = (columnX[d - 1] ?? 0) + (columnWidth[d - 1] ?? 0) + config.horizontalGap
            }
        }

        // Post-order contour merge. offsets[i] = child's centre y relative to parent centre.
        var offset = Array(repeating: CGFloat(0), count: items.count)
        // Contour: per relative depth → (top, bottom) relative to subtree root centre.
        func contour(_ i: Int) -> [(top: CGFloat, bottom: CGFloat)] {
            let item = items[i]
            var mine: [(top: CGFloat, bottom: CGFloat)] = [(-item.size.height / 2, item.size.height / 2)]
            guard !item.children.isEmpty else { return mine }
            var acc: [(top: CGFloat, bottom: CGFloat)] = [] // children block contour (relative to first child centre)
            var positions: [CGFloat] = []
            for child in item.children {
                let c = contour(child)
                var y: CGFloat = 0
                if !acc.isEmpty {
                    y = -CGFloat.infinity
                    for level in 0..<min(acc.count, c.count) {
                        y = max(y, acc[level].bottom + config.verticalGap - c[level].top)
                    }
                }
                positions.append(y)
                for level in 0..<c.count {
                    let t = c[level].top + y, b = c[level].bottom + y
                    if level < acc.count {
                        acc[level] = (min(acc[level].top, t), max(acc[level].bottom, b))
                    } else {
                        acc.append((t, b))
                    }
                }
            }
            let mid = ((positions.first ?? 0) + (positions.last ?? 0)) / 2
            for (k, child) in item.children.enumerated() { offset[child] = positions[k] - mid }
            for level in acc.indices {
                mine.append((acc[level].top - mid, acc[level].bottom - mid))
            }
            return mine
        }
        let rootContour = contour(rootIndex)

        // Pre-order absolute placement.
        var frames: [Key: Frame] = [:]
        var order: [Key] = []
        var edges: [Edge] = []
        let rootTop = rootContour.map(\.top).min() ?? 0
        func place(_ i: Int, centerY: CGFloat) {
            let item = items[i]
            let x = columnX[item.depth] ?? 0
            let rect = CGRect(x: x, y: centerY - item.size.height / 2, width: item.size.width, height: item.size.height)
            frames[item.key] = Frame(key: item.key, rect: rect, depth: item.depth, hasHiddenChildren: item.hidden)
            order.append(item.key)
            for child in item.children {
                edges.append(Edge(from: item.key, to: items[child].key))
                place(child, centerY: centerY + offset[child])
            }
        }
        place(rootIndex, centerY: -rootTop)

        var bounds = CGRect.null
        for f in frames.values { bounds = bounds.union(f.rect) }
        return Result(frames: frames, order: order, edges: edges, bounds: bounds.isNull ? .zero : bounds)
    }
}
