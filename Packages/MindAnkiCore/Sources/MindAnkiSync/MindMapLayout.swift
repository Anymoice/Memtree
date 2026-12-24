import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import MindAnkiModels

/// High-performance, collision-free tidy tree layout for mind maps:
///
/// 1. Per-parent depth positioning: each child sits `levelGap` beyond its own
///    parent's far edge (so a wide node in one branch never forces unrelated
///    narrow branches to stretch huge empty gaps).
/// 2. 2D bucketed spatial contour merging: every subtree tracks its breadth
///    envelope `[lo, hi]` across `12pt` depth-axis buckets covering **both**
///    every node's bounding box and every parent-to-child connector corridor.
///    Siblings are stacked so no node box and no branch connector fan can ever
///    overlap another node box, even with extreme custom widths or tall notes.
/// 3. Parents are centred between their first and last child (`O(N)` total time,
///    < 1 ms for 2,000+ nodes).
///
/// All output coordinates are normalised so `bounds.origin == .zero`.
public enum MindMapLayout {
    public struct Config: Sendable, Hashable {
        /// Gap between parent far edge and child near edge (horizontal structures).
        public var horizontalGap: CGFloat
        /// Minimum vertical gap between sibling boxes / connector corridors.
        public var verticalGap: CGFloat
        public var structure: MapStructure
        /// Indentation step of the `.tree` structure.
        public var treeIndent: CGFloat
        /// When `true`, sibling nodes under the same parent share equal horizontal width.
        public var uniformSiblingWidth: Bool
        /// When `true`, tightens horizontal, vertical, and tree-indentation spacing.
        public var compact: Bool
        /// Dual layout kernel (`tidy` non-layered contour vs `boundingBox` outer box stacking).
        public var layoutMode: MapLayoutMode
        /// Optional explicit primary-branch split index for `.balanced` structure (`nil` = automatic weight balance).
        public var splitIndex: Int?
        /// Nodes carrying summary braces / boundaries requiring trailing depth clearance in tidy contour layout.
        public var summaryAnchoredNodeIDs: Set<RowID>
        public var summaryExtraClearance: CGFloat
        /// Node IDs wrapped by a dashed `.boundary` group — reserves vertical top/bottom clearance even in compact mode.
        public var boundaryAnchoredNodeIDs: Set<RowID>
        public var boundaryTopClearance: CGFloat
        public var boundaryBottomClearance: CGFloat

        public init(
            horizontalGap: CGFloat = 60,
            verticalGap: CGFloat = 16,
            structure: MapStructure = .right,
            treeIndent: CGFloat = 34,
            uniformSiblingWidth: Bool = false,
            compact: Bool = false,
            layoutMode: MapLayoutMode = .tidy,
            splitIndex: Int? = nil,
            summaryAnchoredNodeIDs: Set<RowID> = [],
            summaryExtraClearance: CGFloat = 84,
            boundaryAnchoredNodeIDs: Set<RowID> = [],
            boundaryTopClearance: CGFloat = 44,
            boundaryBottomClearance: CGFloat = 18
        ) {
            self.horizontalGap = compact ? min(horizontalGap, 34) : horizontalGap
            self.verticalGap = compact ? min(verticalGap, 6) : verticalGap
            self.structure = structure
            self.treeIndent = compact ? min(treeIndent, 22) : treeIndent
            self.uniformSiblingWidth = uniformSiblingWidth
            self.compact = compact
            self.layoutMode = layoutMode
            self.splitIndex = splitIndex
            self.summaryAnchoredNodeIDs = summaryAnchoredNodeIDs
            self.summaryExtraClearance = summaryExtraClearance
            self.boundaryAnchoredNodeIDs = boundaryAnchoredNodeIDs
            self.boundaryTopClearance = boundaryTopClearance
            self.boundaryBottomClearance = boundaryBottomClearance
        }

        /// Gaps for the vertical (organisation chart) structure.
        var downLevelGap: CGFloat { compact ? 28 : max(44, verticalGap * 2.8) }
        var downSiblingGap: CGFloat { compact ? 10 : max(18, verticalGap + 4) }
    }

    /// Node key: `nil` = the (virtual) root, e.g. the document title.
    public typealias Key = RowID?

    /// Direction in which a node sits relative to its parent (and in which its
    /// own children grow). The root carries the structure's main direction.
    public enum Direction: Sendable, Hashable {
        case right, left, down, up, indent, indentLeft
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

    public struct Result: Sendable, Equatable {
        public var rootKey: Key
        public var frames: [Key: Frame]
        /// Pre-order, parents before children.
        public var order: [Key]
        public var edges: [Edge]
        public var bounds: CGRect
        /// Direct visible children of each node key in layout order.
        public var childrenByKey: [Key: [Key]]
        /// Merged bounding box of each branch's entire visible subtree (for O(1) viewport culling & hit-testing).
        public var subtreeBounds: [Key: CGRect]

        public init(
            rootKey: Key = nil,
            frames: [Key: Frame],
            order: [Key],
            edges: [Edge],
            bounds: CGRect,
            childrenByKey: [Key: [Key]] = [:],
            subtreeBounds: [Key: CGRect] = [:]
        ) {
            self.rootKey = rootKey
            self.frames = frames
            self.order = order
            self.edges = edges
            self.bounds = bounds
            self.childrenByKey = childrenByKey
            self.subtreeBounds = subtreeBounds
        }

        public func frame(_ key: Key) -> Frame? { frames[key] }

        /// O(1)-per-pruned-branch hierarchical viewport culling (`BranchView.prePaint` equivalent).
        /// Skips entire off-screen subtrees in a single bounding-box intersection check.
        public func collectVisibleKeys(intersecting cullRect: CGRect?, forceInclude forcedKey: Key? = nil) -> [Key] {
            guard let cullRect else { return order }
            guard !subtreeBounds.isEmpty else {
                return order.filter { key in
                    if let forcedKey, key == forcedKey { return true }
                    return frames[key]?.rect.intersects(cullRect) ?? false
                }
            }
            var out: [Key] = []
            out.reserveCapacity(min(order.count, 256))
            func visit(_ key: Key) {
                if let sub = subtreeBounds[key], !sub.intersects(cullRect) {
                    if let forcedKey, let forcedRect = frames[forcedKey]?.rect, sub.intersects(forcedRect) {
                        // Descend only down the branch containing `forcedKey`.
                    } else {
                        return
                    }
                }
                if let f = frames[key], (f.rect.insetBy(dx: -24, dy: -24).intersects(cullRect) || (forcedKey != nil && key == forcedKey)) {
                    out.append(key)
                }
                if let kids = childrenByKey[key] {
                    for kid in kids {
                        visit(kid)
                    }
                }
            }
            visit(rootKey)
            return out
        }

        /// Hierarchical O(depth) spatial node hit-testing using precomputed `subtreeBounds`.
        /// Returns `.some(key)` when `point` hits a node (where `key == nil` means the virtual root), or `nil` when hitting empty canvas.
        public func hitTestKey(at point: CGPoint, slop: CGFloat = 6, excluding excludedID: RowID? = nil) -> Key? {
            guard !subtreeBounds.isEmpty else {
                for key in order.reversed() {
                    if let id = key, id == excludedID { continue }
                    if let f = frames[key], f.rect.insetBy(dx: -slop, dy: -slop).contains(point) {
                        return .some(key)
                    }
                }
                return nil
            }
            func search(_ key: Key) -> Key? {
                if let sub = subtreeBounds[key], !sub.insetBy(dx: -slop - 8, dy: -slop - 8).contains(point) {
                    return nil
                }
                if let kids = childrenByKey[key] {
                    for kid in kids.reversed() {
                        if case .some(let hit) = search(kid) {
                            return .some(hit)
                        }
                    }
                }
                if let id = key, id == excludedID { return nil }
                if let f = frames[key], f.rect.insetBy(dx: -slop, dy: -slop).contains(point) {
                    return .some(key)
                }
                return nil
            }
            return search(rootKey)
        }
    }

    // MARK: - Entry point

    public static func layout(
        tree: OutlineTree,
        root: RowID?,
        rootSize: CGSize = CGSize(width: 160, height: 44),
        config: Config = Config(),
        size: (RowID) -> CGSize
    ) -> Result {
        var items: [Item] = []
        items.reserveCapacity(min(tree.nodes.count + 1, 8192))

        func build(_ key: Key, depth: Int, branch: Int?) -> Int {
            let index = items.count
            let s: CGSize = key.map(size) ?? rootSize
            let collapsed = depth > 0 && (key.flatMap { tree[$0]?.isCollapsed } ?? false)
            let kids = tree.children(of: key)
            items.append(Item(
                key: key,
                size: s,
                children: [],
                depth: depth,
                hidden: collapsed && !kids.isEmpty,
                branch: branch
            ))
            if !collapsed && !kids.isEmpty {
                var childIdx: [Int] = []
                childIdx.reserveCapacity(kids.count)
                for (k, kid) in kids.enumerated() {
                    childIdx.append(build(kid, depth: depth + 1, branch: depth == 0 ? k : branch))
                }
                if config.uniformSiblingWidth && childIdx.count > 1 && !(config.structure == .balanced && depth == 0) {
                    let maxW = childIdx.map { items[$0].size.width }.max() ?? 0
                    for ci in childIdx {
                        items[ci].size.width = maxW
                    }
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
        case .up:
            engine.placeRoot(rootIndex, direction: .up)
            engine.layoutSide(rootIndex, kids: rootKids, direction: .up)
        case .balanced:
            engine.placeRoot(rootIndex, direction: .right)
            let (right, left) = engine.split(rootKids)
            if config.uniformSiblingWidth {
                if right.count > 1 {
                    let maxRightW = right.map { engine.items[$0].size.width }.max() ?? 0
                    for ci in right { engine.items[ci].size.width = maxRightW }
                }
                if left.count > 1 {
                    let maxLeftW = left.map { engine.items[$0].size.width }.max() ?? 0
                    for ci in left { engine.items[ci].size.width = maxLeftW }
                }
            }
            engine.layoutSide(rootIndex, kids: right, direction: .right)
            engine.layoutSide(rootIndex, kids: left, direction: .left)
        case .timelineHorizontal:
            engine.layoutTimelineHorizontal(rootIndex)
        case .timelineVertical:
            engine.layoutTimelineVertical(rootIndex)
        case .tree:
            engine.layoutIndented(rootIndex, leftward: false)
        case .treeLeft:
            engine.layoutIndented(rootIndex, leftward: true)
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
        private static let bucketStep: CGFloat = 12

        var items: [Item]
        let config: Config
        /// Absolute rects (root centred at the origin before normalisation).
        var rects: [Int: CGRect] = [:]
        var directions: [Int: Direction] = [:]

        init(items: [Item], config: Config) {
            self.items = items
            self.config = config
            rects.reserveCapacity(items.count)
            directions.reserveCapacity(items.count)
        }

        mutating func placeRoot(_ i: Int, direction: Direction) {
            let s = items[i].size
            rects[i] = CGRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height)
            directions[i] = direction
        }

        /// Splits top-level branches for the balanced structure: honours explicit `splitIndex`
        /// when provided, otherwise assigns the first branches right until they hold ~half the weight.
        func split(_ kids: [Int]) -> (right: [Int], left: [Int]) {
            guard kids.count > 1 else { return (kids, []) }
            if let explicit = config.splitIndex {
                let clamped = min(max(explicit, 0), kids.count)
                return (Array(kids[..<clamped]), Array(kids[clamped...]))
            }
            let weights = kids.map { extent($0) }
            let total = weights.reduce(0, +)
            var acc: CGFloat = 0
            var cut = kids.count
            for (k, w) in weights.enumerated() {
                if acc + w / 2 > total / 2, k > 0 { cut = k; break }
                acc += w
            }
            cut = min(max(cut, 1), kids.count - 1)
            return (Array(kids[..<cut]), Array(kids[cut...]))
        }

        func extent(_ i: Int) -> CGFloat {
            let item = items[i]
            let own = item.size.height + config.verticalGap
            guard !item.children.isEmpty else { return own }
            return max(own, item.children.reduce(0) { $0 + extent($1) })
        }

        // MARK: 2D Spatial-Envelope Tidy Layout + Classic BoundingBox Stacking

        /// Dense bucketed envelope along the depth axis (`startBucket + index`).
        private struct SpatialContour {
            var startBucket: Int
            /// Each entry holds `(lo, hi)` along the breadth axis, or `nil` if empty in that bucket.
            var slots: [(lo: CGFloat, hi: CGFloat)?]

            init(startBucket: Int = 0, slots: [(lo: CGFloat, hi: CGFloat)?] = []) {
                self.startBucket = startBucket
                self.slots = slots
            }

            mutating func insert(dMin: CGFloat, dMax: CGFloat, lo: CGFloat, hi: CGFloat) {
                guard dMax > dMin else { return }
                let b0 = Int(floor(dMin / Engine.bucketStep))
                let b1 = Int(floor(max(dMin, dMax - 0.01) / Engine.bucketStep))
                if slots.isEmpty {
                    startBucket = b0
                    slots = Array(repeating: (lo, hi), count: b1 - b0 + 1)
                    return
                }
                if b0 < startBucket {
                    slots.insert(contentsOf: Array(repeating: nil, count: startBucket - b0), at: 0)
                    startBucket = b0
                }
                let needed = (b1 - startBucket + 1) - slots.count
                if needed > 0 {
                    slots.append(contentsOf: Array(repeating: nil, count: needed))
                }
                for b in b0...b1 {
                    let idx = b - startBucket
                    if let cur = slots[idx] {
                        slots[idx] = (min(cur.lo, lo), max(cur.hi, hi))
                    } else {
                        slots[idx] = (lo, hi)
                    }
                }
            }

            func shifted(by delta: CGFloat) -> SpatialContour {
                var copy = self
                for idx in copy.slots.indices {
                    if let s = copy.slots[idx] {
                        copy.slots[idx] = (s.lo + delta, s.hi + delta)
                    }
                }
                return copy
            }

            mutating func formUnion(with other: SpatialContour, shift: CGFloat) {
                guard !other.slots.isEmpty else { return }
                for (i, slot) in other.slots.enumerated() {
                    guard let s = slot else { continue }
                    let bucket = other.startBucket + i
                    let dMin = CGFloat(bucket) * Engine.bucketStep
                    insert(dMin: dMin, dMax: dMin + Engine.bucketStep, lo: s.lo + shift, hi: s.hi + shift)
                }
            }

            /// Minimum shift `y` for `other` so that at every overlapping depth bucket,
            /// `other.lo + y >= self.hi + gap`.
            func requiredShift(for other: SpatialContour, gap: CGFloat) -> CGFloat {
                guard !slots.isEmpty, !other.slots.isEmpty else { return 0 }
                let overlapStart = max(startBucket, other.startBucket)
                let overlapEnd = min(startBucket + slots.count - 1, other.startBucket + other.slots.count - 1)
                guard overlapStart <= overlapEnd else { return 0 }
                var y = -CGFloat.infinity
                var matched = false
                for b in overlapStart...overlapEnd {
                    if let a = slots[b - startBucket], let c = other.slots[b - other.startBucket] {
                        y = max(y, a.hi + gap - c.lo)
                        matched = true
                    }
                }
                return matched ? y : 0
            }
        }

        mutating func layoutSide(_ rootIndex: Int, kids: [Int], direction: Direction) {
            guard !kids.isEmpty else { return }
            let vertical = (direction == .down || direction == .up)
            let siblingGap = vertical ? config.downSiblingGap : config.verticalGap
            let levelGap = vertical ? config.downLevelGap : config.horizontalGap
            func breadth(_ i: Int) -> CGFloat { vertical ? items[i].size.width : items[i].size.height }
            func depthSize(_ i: Int) -> CGFloat { vertical ? items[i].size.height : items[i].size.width }

            // 1. Pre-order: compute per-parent depth start & end coordinates relative to root centre.
            var dStart = Array(repeating: CGFloat(0), count: items.count)
            var dEnd = Array(repeating: CGFloat(0), count: items.count)
            let rootHalf = depthSize(rootIndex) / 2
            dStart[rootIndex] = -rootHalf
            dEnd[rootIndex] = rootHalf

            func assignDepthSpan(_ parent: Int, children: [Int]) {
                let start = dEnd[parent] + levelGap
                for child in children {
                    dStart[child] = start
                    dEnd[child] = start + depthSize(child)
                    if !items[child].children.isEmpty {
                        assignDepthSpan(child, children: items[child].children)
                    }
                }
            }
            assignDepthSpan(rootIndex, children: kids)

            // 2. Post-order sibling stacking: either O(N) non-layered Tidy Contour or classic BoundingBox stacking.
            var offset = Array(repeating: CGFloat(0), count: items.count)

            if config.layoutMode == .boundingBox {
                func computeBoundingBoxSpan(_ i: Int) -> (lo: CGFloat, hi: CGFloat) {
                    let b = breadth(i)
                    let hasBoundary = !vertical && (items[i].key.map { config.boundaryAnchoredNodeIDs.contains($0) } ?? false)
                    let bTop: CGFloat = hasBoundary ? config.boundaryTopClearance : 0
                    let bBot: CGFloat = hasBoundary ? config.boundaryBottomClearance : 0
                    let children = items[i].children
                    guard !children.isEmpty else {
                        return (-b / 2 - bTop, b / 2 + bBot)
                    }
                    var childSpans: [(lo: CGFloat, hi: CGFloat)] = []
                    childSpans.reserveCapacity(children.count)
                    var positions: [CGFloat] = []
                    positions.reserveCapacity(children.count)
                    for (idx, child) in children.enumerated() {
                        let span = computeBoundingBoxSpan(child)
                        childSpans.append(span)
                        if idx == 0 {
                            positions.append(0)
                        } else {
                            let prev = positions[idx - 1] + childSpans[idx - 1].hi
                            positions.append(prev + siblingGap - span.lo)
                        }
                    }
                    let mid = ((positions.first ?? 0) + (positions.last ?? 0)) / 2
                    var minLo = -b / 2
                    var maxHi = b / 2
                    for (k, child) in children.enumerated() {
                        let rel = positions[k] - mid
                        offset[child] = rel
                        minLo = min(minLo, rel + childSpans[k].lo)
                        maxHi = max(maxHi, rel + childSpans[k].hi)
                    }
                    return (minLo - bTop, maxHi + bBot)
                }

                var rootSpans: [(lo: CGFloat, hi: CGFloat)] = []
                var rootPositions: [CGFloat] = []
                for (idx, child) in kids.enumerated() {
                    let span = computeBoundingBoxSpan(child)
                    rootSpans.append(span)
                    if idx == 0 {
                        rootPositions.append(0)
                    } else {
                        let prev = rootPositions[idx - 1] + rootSpans[idx - 1].hi
                        rootPositions.append(prev + siblingGap - span.lo)
                    }
                }
                let mid = ((rootPositions.first ?? 0) + (rootPositions.last ?? 0)) / 2
                for (k, child) in kids.enumerated() {
                    offset[child] = rootPositions[k] - mid
                }
            } else {
                func merge(_ children: [Int]) -> (SpatialContour, [CGFloat]) {
                    var acc = SpatialContour()
                    var positions: [CGFloat] = []
                    positions.reserveCapacity(children.count)
                    for (idx, child) in children.enumerated() {
                        let c = contour(child)
                        let y: CGFloat
                        if idx == 0 {
                            y = 0
                        } else {
                            let shift = acc.requiredShift(for: c, gap: siblingGap)
                            let prevPos = positions[idx - 1]
                            let minOrderY = prevPos + (breadth(children[idx - 1]) + breadth(child)) / 2 + siblingGap
                            y = max(shift, acc.slots.isEmpty ? minOrderY : shift)
                        }
                        positions.append(y)
                        acc.formUnion(with: c, shift: y)
                    }
                    return (acc, positions)
                }

                func contour(_ i: Int) -> SpatialContour {
                    let b = breadth(i)
                    var env = SpatialContour()
                    let pillExtra: CGFloat = items[i].hidden ? 14 : 0
                    let hasSummary = items[i].key.map { config.summaryAnchoredNodeIDs.contains($0) } ?? false
                    let summaryExtra: CGFloat = hasSummary ? config.summaryExtraClearance : 0
                    let hasBoundary = !vertical && (items[i].key.map { config.boundaryAnchoredNodeIDs.contains($0) } ?? false)
                    let bTop: CGFloat = hasBoundary ? config.boundaryTopClearance : 0
                    let bBot: CGFloat = hasBoundary ? config.boundaryBottomClearance : 0
                    env.insert(dMin: dStart[i], dMax: dEnd[i] + pillExtra + summaryExtra, lo: -b / 2 - bTop, hi: b / 2 + bBot)

                    let children = items[i].children
                    guard !children.isEmpty else { return env }

                    let (childAcc, positions) = merge(children)
                    let mid = ((positions.first ?? 0) + (positions.last ?? 0)) / 2
                    for (k, child) in children.enumerated() {
                        offset[child] = positions[k] - mid
                    }

                    env.formUnion(with: childAcc, shift: -mid)
                    if hasBoundary {
                        for idx in env.slots.indices {
                            if let span = env.slots[idx] {
                                env.slots[idx] = (lo: span.lo - bTop, hi: span.hi + bBot)
                            }
                        }
                    }

                    let corridorStart = (ceil(dEnd[i] / Self.bucketStep) + 1) * Self.bucketStep
                    let corridorEnd = dStart[children[0]]
                    if corridorEnd > corridorStart {
                        let firstRel = (positions.first ?? 0) - mid
                        let lastRel = (positions.last ?? 0) - mid
                        let fanLo = min(-b / 2, firstRel - breadth(children.first!) * 0.25)
                        let fanHi = max(b / 2, lastRel + breadth(children.last!) * 0.25)
                        let span = max(corridorEnd - dEnd[i], 1)
                        var x = corridorStart
                        while x < corridorEnd {
                            let nextX = min(x + Self.bucketStep, corridorEnd)
                            let t = min(max((nextX - dEnd[i]) / span, 0), 1)
                            let curLo = (-b / 2) + (fanLo - (-b / 2)) * t
                            let curHi = (b / 2) + (fanHi - (b / 2)) * t
                            env.insert(dMin: x, dMax: nextX, lo: curLo, hi: curHi)
                            x = nextX
                        }
                    }
                    return env
                }

                let (_, positions) = merge(kids)
                let mid = ((positions.first ?? 0) + (positions.last ?? 0)) / 2
                for (k, child) in kids.enumerated() {
                    offset[child] = positions[k] - mid
                }
            }

            // 3. Pre-order placement.
            func place(_ i: Int, centre: CGFloat) {
                let item = items[i]
                let start = dStart[i]
                let s = item.size
                let rect: CGRect
                switch direction {
                case .right:
                    rect = CGRect(x: start, y: centre - s.height / 2, width: s.width, height: s.height)
                case .left:
                    rect = CGRect(x: -start - s.width, y: centre - s.height / 2, width: s.width, height: s.height)
                case .down:
                    rect = CGRect(x: centre - s.width / 2, y: start, width: s.width, height: s.height)
                case .up:
                    rect = CGRect(x: centre - s.width / 2, y: -start - s.height, width: s.width, height: s.height)
                case .indent, .indentLeft:
                    rect = .zero
                }
                rects[i] = rect
                directions[i] = direction
                for child in item.children {
                    place(child, centre: centre + offset[child])
                }
            }
            for child in kids {
                place(child, centre: offset[child])
            }
        }

        // MARK: Subtree helpers for Timelines

        private func subtreeBounds(_ i: Int) -> CGRect {
            var b = rects[i] ?? .null
            for child in items[i].children {
                let cb = subtreeBounds(child)
                if !cb.isNull {
                    b = b.isNull ? cb : b.union(cb)
                }
            }
            return b
        }

        private mutating func shiftSubtree(_ i: Int, dx: CGFloat, dy: CGFloat) {
            if let r = rects[i] {
                rects[i] = r.offsetBy(dx: dx, dy: dy)
            }
            for child in items[i].children {
                shiftSubtree(child, dx: dx, dy: dy)
            }
        }

        // MARK: Horizontal Alternating Timeline

        mutating func layoutTimelineHorizontal(_ rootIndex: Int) {
            placeRoot(rootIndex, direction: .right)
            let rootRect = rects[rootIndex] ?? .zero
            let milestones = items[rootIndex].children
            guard !milestones.isEmpty else { return }

            let armGap: CGFloat = config.compact ? 18 : max(26, config.verticalGap * 1.55)
            let stepGap: CGFloat = config.compact ? 24 : max(38, config.horizontalGap * 0.72)
            var topRightEdge = rootRect.maxX + stepGap * 0.85
            var bottomRightEdge = rootRect.maxX + stepGap * 0.85
            var minSpineX = rootRect.maxX + stepGap * 0.65

            for (idx, ms) in milestones.enumerated() {
                let msSize = items[ms].size
                rects[ms] = CGRect(x: -msSize.width / 2, y: -msSize.height / 2, width: msSize.width, height: msSize.height)
                let subKids = items[ms].children
                if !subKids.isEmpty {
                    layoutSide(ms, kids: subKids, direction: .right)
                }
                let sub = subtreeBounds(ms)
                let isTop = (idx % 2 == 0)
                let targetCenterX: CGFloat
                let targetCenterY: CGFloat
                if isTop {
                    targetCenterX = max(topRightEdge, minSpineX) - sub.minX
                    targetCenterY = -armGap - sub.maxY
                } else {
                    targetCenterX = max(bottomRightEdge, minSpineX) - sub.minX
                    targetCenterY = armGap - sub.minY
                }
                shiftSubtree(ms, dx: targetCenterX, dy: targetCenterY)
                directions[ms] = isTop ? .up : .down

                let shiftedSub = sub.offsetBy(dx: targetCenterX, dy: targetCenterY)
                let msMinX = rects[ms]?.minX ?? shiftedSub.minX
                if isTop {
                    topRightEdge = shiftedSub.maxX + stepGap
                } else {
                    bottomRightEdge = shiftedSub.maxX + stepGap
                }
                minSpineX = max(minSpineX + (config.compact ? 24 : 36), msMinX + (config.compact ? 22 : 34))
            }
        }

        // MARK: Vertical Timeline

        mutating func layoutTimelineVertical(_ rootIndex: Int) {
            placeRoot(rootIndex, direction: .down)
            let rootRect = rects[rootIndex] ?? .zero
            let milestones = items[rootIndex].children
            guard !milestones.isEmpty else { return }

            let rowGap: CGFloat = config.compact ? 16 : max(26, config.verticalGap * 1.45)
            var cursorY = rootRect.maxY + (config.compact ? 22 : 34)

            for ms in milestones {
                let msSize = items[ms].size
                rects[ms] = CGRect(x: -msSize.width / 2, y: -msSize.height / 2, width: msSize.width, height: msSize.height)
                let subKids = items[ms].children
                if !subKids.isEmpty {
                    layoutSide(ms, kids: subKids, direction: .right)
                }
                let sub = subtreeBounds(ms)
                let targetCenterY = cursorY - sub.minY
                shiftSubtree(ms, dx: 0, dy: targetCenterY)
                directions[ms] = .down
                cursorY = targetCenterY + sub.maxY + rowGap
            }
        }

        // MARK: Indented tree (rightward & leftward)

        mutating func layoutIndented(_ rootIndex: Int, leftward: Bool) {
            let s = items[rootIndex].size
            let dir: Direction = leftward ? .indentLeft : .indent
            rects[rootIndex] = leftward
                ? CGRect(x: -s.width, y: 0, width: s.width, height: s.height)
                : CGRect(origin: .zero, size: s)
            directions[rootIndex] = dir
            let rowGap = max(config.verticalGap * 0.85, 12)
            var cursor = s.height + config.verticalGap * 1.4
            func walk(_ i: Int, indentOffset: CGFloat) {
                for child in items[i].children {
                    let size = items[child].size
                    let x = leftward ? (-indentOffset - size.width) : indentOffset
                    rects[child] = CGRect(x: x, y: cursor, width: size.width, height: size.height)
                    directions[child] = dir
                    cursor += size.height + rowGap
                    walk(child, indentOffset: indentOffset + config.treeIndent)
                }
            }
            walk(rootIndex, indentOffset: config.treeIndent)
        }

        // MARK: Output

        func result(rootIndex: Int) -> Result {
            var bounds = CGRect.null
            for r in rects.values { bounds = bounds.union(r) }
            if bounds.isNull { bounds = .zero }
            let dx = -bounds.minX, dy = -bounds.minY

            var frames: [Key: Frame] = [:]
            frames.reserveCapacity(rects.count)
            var order: [Key] = []
            order.reserveCapacity(rects.count)
            var edges: [Edge] = []
            edges.reserveCapacity(max(rects.count - 1, 0))
            var childrenByKey: [Key: [Key]] = [:]
            childrenByKey.reserveCapacity(rects.count)
            var subtreeBounds: [Key: CGRect] = [:]
            subtreeBounds.reserveCapacity(rects.count)

            @discardableResult
            func emit(_ i: Int) -> CGRect {
                guard let rect = rects[i] else { return .null }
                let item = items[i]
                let normRect = rect.offsetBy(dx: dx, dy: dy)
                frames[item.key] = Frame(
                    key: item.key,
                    rect: normRect,
                    depth: item.depth,
                    hasHiddenChildren: item.hidden,
                    direction: directions[i] ?? .right,
                    branchIndex: item.branch
                )
                order.append(item.key)
                // Pad own bounds slightly to encompass collapse count pills & card badges.
                var merged = normRect.insetBy(dx: -20, dy: -12)
                var childKeys: [Key] = []
                childKeys.reserveCapacity(item.children.count)
                for child in item.children where rects[child] != nil {
                    let cKey = items[child].key
                    childKeys.append(cKey)
                    edges.append(Edge(from: item.key, to: cKey))
                    let childSub = emit(child)
                    if !childSub.isNull {
                        merged = merged.union(childSub)
                    }
                }
                if !childKeys.isEmpty {
                    childrenByKey[item.key] = childKeys
                }
                subtreeBounds[item.key] = merged
                return merged
            }
            let rootKey = items[rootIndex].key
            emit(rootIndex)
            return Result(
                rootKey: rootKey,
                frames: frames,
                order: order,
                edges: edges,
                bounds: CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height),
                childrenByKey: childrenByKey,
                subtreeBounds: subtreeBounds
            )
        }
    }
}
