import CoreGraphics
import Foundation
import MindAnkiCore
import Observation
import QuartzCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Cubic Bézier Relationship Arrow Geometry & Hit-Testing

struct CubicRelationGeometry: Equatable, Sendable {
    var start: CGPoint
    var c1: CGPoint
    var c2: CGPoint
    var end: CGPoint
    var mid: CGPoint

    /// Evaluates point `B(t)` on the cubic Bézier curve for `t` in `[0, 1]`.
    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        let u2 = u * u
        let t2 = t * t
        let w0 = u2 * u
        let w1 = 3 * u2 * t
        let w2 = 3 * u * t2
        let w3 = t2 * t
        return CGPoint(
            x: w0 * start.x + w1 * c1.x + w2 * c2.x + w3 * end.x,
            y: w0 * start.y + w1 * c1.y + w2 * c2.y + w3 * end.y
        )
    }

    /// End-arrowhead direction angle in radians at `t = 1`.
    var endTangentAngle: CGFloat {
        let tx1 = end.x - c2.x
        let ty1 = end.y - c2.y
        if hypot(tx1, ty1) > 1.5 {
            return atan2(ty1, tx1)
        }
        let tx2 = end.x - c1.x
        let ty2 = end.y - c1.y
        if hypot(tx2, ty2) > 1.5 {
            return atan2(ty2, tx2)
        }
        return atan2(end.y - start.y, end.x - start.x)
    }

    var boundingBox: CGRect {
        let minX = min(min(start.x, end.x), min(c1.x, c2.x))
        let maxX = max(max(start.x, end.x), max(c1.x, c2.x))
        let minY = min(min(start.y, end.y), min(c1.y, c2.y))
        let maxY = max(max(start.y, end.y), max(c1.y, c2.y))
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    /// Returns `true` if `pt` lies within `tolerance` points of the cubic Bézier curve.
    func hitTest(_ pt: CGPoint, tolerance: CGFloat = 11) -> Bool {
        guard boundingBox.insetBy(dx: -tolerance - 8, dy: -tolerance - 8).contains(pt) else {
            return false
        }
        let steps = 24
        var prev = start
        let tolSq = tolerance * tolerance
        for i in 1...steps {
            let cur = point(at: CGFloat(i) / CGFloat(steps))
            if Self.distanceSquaredToSegment(pt, a: prev, b: cur) <= tolSq {
                return true
            }
            prev = cur
        }
        return false
    }

    private static func distanceSquaredToSegment(_ p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let vx = b.x - a.x
        let vy = b.y - a.y
        let lenSq = vx * vx + vy * vy
        guard lenSq > 0.0001 else {
            let dx = p.x - a.x
            let dy = p.y - a.y
            return dx * dx + dy * dy
        }
        let t = min(max(((p.x - a.x) * vx + (p.y - a.y) * vy) / lenSq, 0), 1)
        let projX = a.x + t * vx
        let projY = a.y + t * vy
        let dx = p.x - projX
        let dy = p.y - projY
        return dx * dx + dy * dy
    }

    /// Computes smooth cubic Bézier geometry for a `MindMapRelation` between node rects `a` and `b`,
    /// honoring custom 2D control offsets (`control1DX/DY`, `control2DX/DY`) when present.
    static func resolve(from a: CGRect, to b: CGRect, relation: MindMapRelation) -> CubicRelationGeometry {
        let ac = CGPoint(x: a.midX, y: a.midY)
        let bc = CGPoint(x: b.midX, y: b.midY)
        let vx = bc.x - ac.x
        let vy = bc.y - ac.y
        let dist = max(hypot(vx, vy), 1)
        let nx = -vy / dist
        let ny = vx / dist
        let sign: CGFloat = relation.curvature >= 0 ? 1 : -1
        let arc = max(48, dist * CGFloat(max(abs(relation.curvature), 0.16))) * sign

        let defaultC1 = CGPoint(
            x: ac.x + vx * 0.28 + nx * arc,
            y: ac.y + vy * 0.28 + ny * arc
        )
        let defaultC2 = CGPoint(
            x: bc.x - vx * 0.28 + nx * arc,
            y: bc.y - vy * 0.28 + ny * arc
        )

        let c1: CGPoint = if let dx = relation.control1DX, let dy = relation.control1DY {
            CGPoint(x: ac.x + CGFloat(dx), y: ac.y + CGFloat(dy))
        } else {
            defaultC1
        }
        let c2: CGPoint = if let dx = relation.control2DX, let dy = relation.control2DY {
            CGPoint(x: bc.x + CGFloat(dx), y: bc.y + CGFloat(dy))
        } else {
            defaultC2
        }

        let start = perimeterAnchor(of: a, towards: c1)
        let end = perimeterAnchor(of: b, towards: c2)

        let mid = CGPoint(
            x: 0.125 * start.x + 0.375 * c1.x + 0.375 * c2.x + 0.125 * end.x,
            y: 0.125 * start.y + 0.375 * c1.y + 0.375 * c2.y + 0.125 * end.y
        )
        return CubicRelationGeometry(start: start, c1: c1, c2: c2, end: end, mid: mid)
    }

    /// Live rubber-band preview curve from source node `a` to a free canvas cursor point (or hovered target rect).
    static func preview(from a: CGRect, to targetPoint: CGPoint, hoveredTargetRect: CGRect? = nil) -> CubicRelationGeometry {
        if let targetRect = hoveredTargetRect {
            let temp = MindMapRelation(fromNodeID: 0, toNodeID: 0, curvature: 0.24)
            return resolve(from: a, to: targetRect, relation: temp)
        }
        let ac = CGPoint(x: a.midX, y: a.midY)
        let vx = targetPoint.x - ac.x
        let vy = targetPoint.y - ac.y
        let dist = max(hypot(vx, vy), 1)
        let nx = -vy / dist
        let ny = vx / dist
        let arc = min(90, max(28, dist * 0.22))
        let c1 = CGPoint(x: ac.x + vx * 0.30 + nx * arc, y: ac.y + vy * 0.30 + ny * arc)
        let c2 = CGPoint(x: targetPoint.x - vx * 0.30 + nx * arc, y: targetPoint.y - vy * 0.30 + ny * arc)
        let start = perimeterAnchor(of: a, towards: c1)
        let mid = CGPoint(
            x: 0.125 * start.x + 0.375 * c1.x + 0.375 * c2.x + 0.125 * targetPoint.x,
            y: 0.125 * start.y + 0.375 * c1.y + 0.375 * c2.y + 0.125 * targetPoint.y
        )
        return CubicRelationGeometry(start: start, c1: c1, c2: c2, end: targetPoint, mid: mid)
    }

    /// Projects a ray from `rect`'s centre towards `target` onto `rect`'s outer boundary.
    static func perimeterAnchor(of rect: CGRect, towards target: CGPoint) -> CGPoint {
        let cx = rect.midX
        let cy = rect.midY
        let dx = target.x - cx
        let dy = target.y - cy
        let hw = max(rect.width * 0.5, 1)
        let hh = max(rect.height * 0.5, 1)
        if abs(dx) < 0.001 && abs(dy) < 0.001 {
            return CGPoint(x: rect.maxX, y: cy)
        }
        let scaleX = abs(dx) > 0.001 ? hw / abs(dx) : .greatestFiniteMagnitude
        let scaleY = abs(dy) > 0.001 ? hh / abs(dy) : .greatestFiniteMagnitude
        let t = min(scaleX, scaleY)
        return CGPoint(x: cx + dx * t, y: cy + dy * t)
    }
}

// MARK: - Pillar 1A: Bitmask Dirty-Flag Scene Graph & Zero-Layout Repaint Engine

struct SceneRenderFlag: OptionSet, Sendable, Equatable {
    let rawValue: UInt8

    static let clean: SceneRenderFlag = []
    static let layoutThis = SceneRenderFlag(rawValue: 1 << 0)
    static let layoutChildren = SceneRenderFlag(rawValue: 1 << 1)
    static let paintThis = SceneRenderFlag(rawValue: 1 << 2)
    static let paintChildren = SceneRenderFlag(rawValue: 1 << 3)
    static let all: SceneRenderFlag = [.layoutThis, .layoutChildren, .paintThis, .paintChildren]
}

@MainActor
final class MindMapSceneNode {
    let key: MindMapLayout.Key
    weak var parent: MindMapSceneNode?
    var children: [MindMapSceneNode] = []
    var renderFlag: SceneRenderFlag = .all
    var cachedSize: CGSize = .zero
    var measurementStamp: Int = 0
    var stageFrame: CGRect = .zero
    var subtreeStageBounds: CGRect = .zero

    init(key: MindMapLayout.Key) {
        self.key = key
    }

    /// Propagates dirty flags up the ancestor chain in `O(depth)` time, stopping early when already marked.
    func trace(_ flag: SceneRenderFlag) {
        guard !renderFlag.contains(flag) else { return }
        renderFlag.insert(flag)
        guard let parent else { return }
        var parentFlag: SceneRenderFlag = []
        if flag.contains(.layoutThis) || flag.contains(.layoutChildren) {
            parentFlag.insert(.layoutChildren)
        }
        if flag.contains(.paintThis) || flag.contains(.paintChildren) {
            parentFlag.insert(.paintChildren)
        }
        if !parentFlag.isEmpty {
            parent.trace(parentFlag)
        }
    }

    func markThisNeedsLayout() {
        trace([.layoutThis, .paintThis])
    }

    func markThisNeedsRepaint() {
        trace(.paintThis)
    }

    func clearFlags() {
        renderFlag = .clean
    }
}

/// Retains per-node scene-graph dirty flags, incremental node size cache, summary-expanded subtree culling bounds,
/// and zero-layout `repaintTheme()` fast-path detection.
@MainActor
final class MindMapSceneGraph {
    private(set) var nodesByKey: [MindMapLayout.Key: MindMapSceneNode] = [:]
    private(set) var rootSceneNode: MindMapSceneNode?
    private(set) var layoutResult: MindMapLayout.Result?
    private(set) var layoutGeneration: UInt64 = 0
    private(set) var paintGeneration: UInt64 = 0
    private(set) var lastSyncDidSkipLayout: Bool = false

    private var lastCascade: MindMapStyleCascadeConfig?
    private var lastRoot: RowID?
    private var lastRootTitle: String = ""
    private var lastLiveWidths: [RowID: CGFloat] = [:]
    private var lastNoteEditing: RowID?
    private var lastSummaryAnchors: Set<RowID> = []
    private var lastBoundaryAnchors: Set<RowID> = []
    private var lastNodeTopologySignature: Int = 0

    func markNodeNeedsLayout(_ key: MindMapLayout.Key) {
        nodesByKey[key]?.markThisNeedsLayout()
    }

    func markNodeNeedsRepaint(_ key: MindMapLayout.Key) {
        nodesByKey[key]?.markThisNeedsRepaint()
    }

    /// Marks paint-only dirty state without invalidating layout geometry (`0ms` theme / colour cascade switch).
    func repaintTheme() {
        rootSceneNode?.markThisNeedsRepaint()
        paintGeneration &+= 1
        lastSyncDidSkipLayout = true
    }

    /// Synchronises the scene graph with document state. When only non-geometric style properties changed
    /// (theme palette, rainbow scheme, `tinted`/`line` mode, or custom canvas background), skips layout completely!
    @discardableResult
    func sync(
        tree: OutlineTree,
        root: RowID?,
        rootTitle: String,
        cascade: MindMapStyleCascadeConfig,
        groups: [MindMapGroup],
        liveWidths: [RowID: CGFloat],
        noteEditing: RowID?,
        measureRoot: () -> CGSize,
        measureNode: (RowID, Int) -> CGSize
    ) -> MindMapLayout.Result {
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

        var topologySig = tree.nodes.count
        for (id, n) in tree.nodes {
            var nh = Hasher()
            nh.combine(id)
            nh.combine(n.parentID)
            nh.combine(n.sortOrder)
            nh.combine(n.isCollapsed)
            nh.combine(n.updatedAt.timeIntervalSince1970)
            topologySig ^= nh.finalize()
        }

        let rootDirtyForLayout = rootSceneNode?.renderFlag.intersection([.layoutThis, .layoutChildren]).isEmpty == false
        if let existing = layoutResult,
           let prevCascade = lastCascade,
           !rootDirtyForLayout,
           topologySig == lastNodeTopologySignature,
           root == lastRoot,
           rootTitle == lastRootTitle,
           liveWidths == lastLiveWidths,
           noteEditing == lastNoteEditing,
           summaryAnchors == lastSummaryAnchors,
           boundaryAnchors == lastBoundaryAnchors,
           !cascade.needsLayoutRebuild(comparedTo: prevCascade) {
            if cascade != prevCascade {
                lastCascade = cascade
                repaintTheme()
            } else {
                lastSyncDidSkipLayout = true
            }
            return existing
        }

        lastSyncDidSkipLayout = false

        // Rebuild / reconcile scene node hierarchy and incrementally measure dirty nodes
        var seenKeys = Set<MindMapLayout.Key>()
        var depthByID: [RowID: Int] = [:]
        depthByID.reserveCapacity(min(tree.nodes.count, 8192))

        func syncSubtree(key: MindMapLayout.Key, depth: Int, parentScene: MindMapSceneNode?) -> MindMapSceneNode {
            seenKeys.insert(key)
            let sceneNode: MindMapSceneNode
            if let reused = nodesByKey[key] {
                sceneNode = reused
            } else {
                let fresh = MindMapSceneNode(key: key)
                nodesByKey[key] = fresh
                sceneNode = fresh
            }
            sceneNode.parent = parentScene

            if let id = key {
                depthByID[id] = depth
            }

            var stampHasher = Hasher()
            stampHasher.combine(depth)
            stampHasher.combine(cascade.structure)
            stampHasher.combine(cascade.nodeShape)
            stampHasher.combine(cascade.showNotes)
            stampHasher.combine(cascade.compact)
            stampHasher.combine(cascade.theme.isUnderlineTemplate)
            if let id = key, let n = tree[id] {
                stampHasher.combine(n.updatedAt.timeIntervalSince1970)
                stampHasher.combine(n.customWidth)
                stampHasher.combine(liveWidths[id].map { Int($0.rounded()) })
                stampHasher.combine(id == noteEditing)
                stampHasher.combine(depth == 0 ? nil : tree.numberPrefix(for: id))
            } else {
                stampHasher.combine(rootTitle)
            }
            let stamp = stampHasher.finalize()
            if sceneNode.measurementStamp != stamp || sceneNode.cachedSize == .zero {
                sceneNode.measurementStamp = stamp
                sceneNode.markThisNeedsLayout()
                if let id = key {
                    sceneNode.cachedSize = measureNode(id, depth)
                } else {
                    sceneNode.cachedSize = measureRoot()
                }
            }

            let isCollapsed = depth > 0 && (key.flatMap { tree[$0]?.isCollapsed } ?? false)
            if isCollapsed {
                sceneNode.children.removeAll(keepingCapacity: true)
            } else {
                let childIDs = tree.children(of: key)
                var nextChildren: [MindMapSceneNode] = []
                nextChildren.reserveCapacity(childIDs.count)
                for cid in childIDs {
                    nextChildren.append(syncSubtree(key: cid, depth: depth + 1, parentScene: sceneNode))
                }
                sceneNode.children = nextChildren
            }
            return sceneNode
        }

        let builtRoot = syncSubtree(key: root, depth: 0, parentScene: nil)
        rootSceneNode = builtRoot
        if nodesByKey.count > seenKeys.count {
            nodesByKey = nodesByKey.filter { seenKeys.contains($0.key) }
        }

        let isTreeLayout = cascade.structure == .tree || cascade.structure == .treeLeft
        var computed = MindMapLayout.layout(
            tree: tree,
            root: root,
            rootSize: builtRoot.cachedSize,
            config: MindMapLayout.Config(
                horizontalGap: isTreeLayout ? 44 : 62,
                verticalGap: cascade.structure.usesUnderlineTopics ? 15 : 18,
                structure: cascade.structure,
                treeIndent: 36,
                uniformSiblingWidth: cascade.uniformWidth,
                compact: cascade.compact,
                layoutMode: cascade.layoutMode,
                summaryAnchoredNodeIDs: summaryAnchors,
                boundaryAnchoredNodeIDs: boundaryAnchors
            )
        ) { id in
            if let cached = nodesByKey[id]?.cachedSize, cached != .zero {
                return cached
            }
            return measureNode(id, depthByID[id] ?? 1)
        }

        // Expand `subtreeBounds` to include summary braces & dashed boundaries so hierarchical viewport culling
        // (`BranchView.prePaint` equivalent) never clips a summary pill whose nodes just scrolled out of frame.
        if !groups.isEmpty {
            for group in groups {
                var unionBox: CGRect?
                for nid in group.nodeIDs {
                    let covered = group.includeSubtrees ? tree.subtree(of: nid) : [nid]
                    for cid in covered {
                        if let f = computed.frames[cid] {
                            unionBox = unionBox.map { $0.union(f.rect) } ?? f.rect
                        }
                    }
                }
                if let box = unionBox {
                    let expanded = box.insetBy(dx: -180, dy: -46)
                    for nid in group.nodeIDs {
                        var cursor: MindMapLayout.Key? = .some(nid)
                        while case .some(let key) = cursor {
                            if let curSub = computed.subtreeBounds[key] {
                                computed.subtreeBounds[key] = curSub.union(expanded)
                            }
                            if key == root {
                                break
                            }
                            if let id = key {
                                cursor = .some(tree.parent(of: id))
                            } else {
                                break
                            }
                        }
                    }
                }
            }
        }

        // Write resolved geometry back into scene nodes & clear dirty bitmasks
        for (key, node) in nodesByKey {
            if let f = computed.frames[key] {
                node.stageFrame = f.rect
            }
            if let sub = computed.subtreeBounds[key] {
                node.subtreeStageBounds = sub
            }
            node.clearFlags()
        }

        lastCascade = cascade
        lastRoot = root
        lastRootTitle = rootTitle
        lastLiveWidths = liveWidths
        lastNoteEditing = noteEditing
        lastSummaryAnchors = summaryAnchors
        lastBoundaryAnchors = boundaryAnchors
        lastNodeTopologySignature = topologySig
        layoutResult = computed
        layoutGeneration &+= 1
        paintGeneration &+= 1
        return computed
    }
}

// MARK: - Pillar 1B: Direct 1:1 Focal Camera & 30% Overscan Snapshot Matrix Engine

struct GestureFrameSnapshot: Equatable, Sendable {
    var scale: CGFloat
    var tx: CGFloat
    var ty: CGFloat
    var viewportSize: CGSize
    var overscan: CGFloat
    var layoutGeneration: UInt64
    var paintGeneration: UInt64

    var canvasPixelSize: CGSize {
        CGSize(
            width: max(1, viewportSize.width + overscan * 2),
            height: max(1, viewportSize.height + overscan * 2)
        )
    }

    var cullStageRect: CGRect {
        let s = max(scale, PinchPanCamera.minScale)
        return CGRect(
            x: (-overscan - tx) / s,
            y: (-overscan - ty) / s,
            width: (viewportSize.width + overscan * 2) / s,
            height: (viewportSize.height + overscan * 2) / s
        )
    }
}

/// Direct 2D stage-to-screen camera (`screen = stage * scale + (tx, ty)`) with 1:1 focal zoom,
/// `30%` `viewportOverscan` GPU matrix snapshot reuse during gestures, crisp `1:1` settle on release,
/// and `skip(6)` floating-toolbar micro-jitter filtering.
@MainActor
@Observable
final class PinchPanCamera {
    nonisolated static let minScale: CGFloat = 0.05
    nonisolated static let maxScale: CGFloat = 3.0
    nonisolated static let overscanRatio: CGFloat = 0.45
    nonisolated static let minReuseScaleRatio: CGFloat = 0.42
    nonisolated static let maxReuseScaleRatio: CGFloat = 2.15
    nonisolated static let popoverJitterSampleSkip: Int = 6
    nonisolated static let popoverJitterDistanceThreshold: CGFloat = 9.0

    var scale: CGFloat = 1.0
    var tx: CGFloat = 0.0
    var ty: CGFloat = 0.0
    var isGestureActive: Bool = false
    var snapshot: GestureFrameSnapshot?
    private(set) var isPopoverSuppressedByGesture: Bool = false

    @ObservationIgnored private var gestureSamplesSincePopoverArm: Int = 0
    @ObservationIgnored private var gestureTravelSincePopoverArm: CGFloat = 0
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var inertiaTask: Task<Void, Never>?

    nonisolated static func clampScale(_ raw: CGFloat) -> CGFloat {
        min(max(raw, minScale), maxScale)
    }

    nonisolated static func computeOverscan(for viewportSize: CGSize, isGestureActive: Bool) -> CGFloat {
        _ = isGestureActive
        guard viewportSize.width > 8, viewportSize.height > 8 else { return 0 }
        // Constant, Metal-safe overscan (~22% of short edge, capped at 160pt) so gesture start/end
        // never resizes the Metal backing texture or exceeds the 4096px GPU texture cap on 3x devices.
        return min(160, round(0.22 * min(viewportSize.width, viewportSize.height)))
    }

    // MARK: Coordinate Transforms

    func stageToScreen(_ pt: CGPoint) -> CGPoint {
        CGPoint(x: tx + pt.x * scale, y: ty + pt.y * scale)
    }

    func stageToScreen(_ rect: CGRect) -> CGRect {
        CGRect(
            x: tx + rect.minX * scale,
            y: ty + rect.minY * scale,
            width: rect.width * scale,
            height: rect.height * scale
        )
    }

    func screenToStage(_ pt: CGPoint) -> CGPoint {
        let s = max(scale, Self.minScale)
        return CGPoint(x: (pt.x - tx) / s, y: (pt.y - ty) / s)
    }

    func visibleStageRect(viewportSize: CGSize, overscan: CGFloat = 0) -> CGRect {
        let s = max(scale, Self.minScale)
        return CGRect(
            x: (-overscan - tx) / s,
            y: (-overscan - ty) / s,
            width: (viewportSize.width + overscan * 2) / s,
            height: (viewportSize.height + overscan * 2) / s
        )
    }

    // MARK: `skip(6)` Popover Micro-Jitter Filter

    func armPopoverFilter() {
        isPopoverSuppressedByGesture = false
        gestureSamplesSincePopoverArm = 0
        gestureTravelSincePopoverArm = 0
    }

    func recordGestureSample(screenTravel: CGFloat) {
        gestureSamplesSincePopoverArm += 1
        gestureTravelSincePopoverArm += abs(screenTravel)
        if !isPopoverSuppressedByGesture,
           (gestureSamplesSincePopoverArm > Self.popoverJitterSampleSkip
            || gestureTravelSincePopoverArm >= Self.popoverJitterDistanceThreshold) {
            isPopoverSuppressedByGesture = true
        }
    }

    // MARK: 1:1 Focal Pinch, Pan, Fling Inertia & Edge Auto-Pan

    func cancelInertia() {
        inertiaTask?.cancel()
        inertiaTask = nil
    }

    /// Launches smooth 120Hz exponential-friction fling glide after a quick pan release.
    func startInertia(velocityPointsPerSec: CGPoint) {
        cancelInertia()
        let speed = hypot(velocityPointsPerSec.x, velocityPointsPerSec.y)
        guard speed > 140 else { return }
        var vx = min(max(velocityPointsPerSec.x, -3200), 3200)
        var vy = min(max(velocityPointsPerSec.y, -3200), 3200)
        inertiaTask = Task { @MainActor [weak self] in
            let dt: CGFloat = 1.0 / 120.0
            while !Task.isCancelled, let self {
                let stepX = vx * dt
                let stepY = vy * dt
                self.tx += stepX
                self.ty += stepY
                vx *= 0.925
                vy *= 0.925
                if hypot(vx, vy) < 22 {
                    break
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// Nudges camera smoothly when dragging a node within `46pt` of any viewport edge.
    @discardableResult
    func autoPanNearEdge(screenPoint: CGPoint, viewportSize: CGSize) -> Bool {
        let edgeMargin: CGFloat = 46
        let maxStep: CGFloat = 12
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        if screenPoint.x < edgeMargin {
            dx = maxStep * (1 - max(0, screenPoint.x) / edgeMargin)
        } else if screenPoint.x > viewportSize.width - edgeMargin {
            dx = -maxStep * (1 - max(0, viewportSize.width - screenPoint.x) / edgeMargin)
        }
        if screenPoint.y < edgeMargin {
            dy = maxStep * (1 - max(0, screenPoint.y) / edgeMargin)
        } else if screenPoint.y > viewportSize.height - edgeMargin {
            dy = -maxStep * (1 - max(0, viewportSize.height - screenPoint.y) / edgeMargin)
        }
        guard abs(dx) > 0.2 || abs(dy) > 0.2 else { return false }
        tx += dx
        ty += dy
        return true
    }

    func applyPan(dx: CGFloat, dy: CGFloat) {
        guard abs(dx) > 0.001 || abs(dy) > 0.001 else { return }
        cancelInertia()
        tx += dx
        ty += dy
        recordGestureSample(screenTravel: hypot(dx, dy))
    }

    /// Anchors `anchorInViewport` over the exact same stage point before and after zooming (`zero drift`).
    func applyFocalZoom(newScale: CGFloat, anchorInViewport: CGPoint) {
        cancelInertia()
        let clamped = Self.clampScale(newScale)
        guard abs(clamped - scale) > 0.0001 else { return }
        let ratio = clamped / max(scale, Self.minScale)
        let prevScale = scale
        scale = clamped
        tx = anchorInViewport.x - (anchorInViewport.x - tx) * ratio
        ty = anchorInViewport.y - (anchorInViewport.y - ty) * ratio
        recordGestureSample(screenTravel: abs(clamped - prevScale) * 120 + 2.0)
    }

    func zoomBy(factor: CGFloat, anchorInViewport: CGPoint) {
        applyFocalZoom(newScale: scale * factor, anchorInViewport: anchorInViewport)
    }

    /// Atomic simultaneous 2-finger pinch + pan: maps the stage point under `previousCentroid` directly onto `currentCentroid` at `scale * scaleFactor`.
    func applySimultaneousPinchAndPan(
        scaleFactor: CGFloat,
        previousCentroid: CGPoint,
        currentCentroid: CGPoint
    ) {
        cancelInertia()
        let nextScale = Self.clampScale(scale * scaleFactor)
        let ratio = nextScale / max(scale, Self.minScale)
        let moveDist = hypot(currentCentroid.x - previousCentroid.x, currentCentroid.y - previousCentroid.y)
        let scaleTravel = abs(nextScale - scale) * 120
        scale = nextScale
        tx = currentCentroid.x - (previousCentroid.x - tx) * ratio
        ty = currentCentroid.y - (previousCentroid.y - ty) * ratio
        recordGestureSample(screenTravel: moveDist + scaleTravel)
    }

    func centerOnStagePoint(_ stagePoint: CGPoint, targetScale: CGFloat? = nil, viewportSize: CGSize) {
        guard viewportSize.width > 10, viewportSize.height > 10 else { return }
        if let targetScale {
            scale = Self.clampScale(targetScale)
        }
        tx = viewportSize.width * 0.5 - stagePoint.x * scale
        ty = viewportSize.height * 0.5 - stagePoint.y * scale
    }

    func fitStageBounds(_ bounds: CGRect, viewportSize: CGSize, padding: CGFloat = 56, maxFitScale: CGFloat = 1.2) {
        guard viewportSize.width > 20, viewportSize.height > 20 else { return }
        let usableW = max(viewportSize.width - padding * 2, 80)
        let usableH = max(viewportSize.height - padding * 2, 80)
        let contentW = max(bounds.width, 1)
        let contentH = max(bounds.height, 1)
        let fitted = Self.clampScale(min(usableW / contentW, usableH / contentH, maxFitScale))
        scale = fitted
        tx = viewportSize.width * 0.5 - bounds.midX * fitted
        ty = viewportSize.height * 0.5 - bounds.midY * fitted
    }

    // MARK: GPU Snapshot Matrix Reuse & Crisp Settle

    struct GPUDelta: Equatable, Sendable {
        var scaleRatio: CGFloat
        var offsetX: CGFloat
        var offsetY: CGFloat
    }

    func canReuseSnapshot(
        _ snap: GestureFrameSnapshot,
        viewportSize: CGSize,
        layoutGeneration: UInt64,
        paintGeneration: UInt64
    ) -> Bool {
        guard snap.layoutGeneration == layoutGeneration,
              snap.paintGeneration == paintGeneration,
              abs(snap.viewportSize.width - viewportSize.width) < 1.0,
              abs(snap.viewportSize.height - viewportSize.height) < 1.0 else {
            return false
        }
        let ratio = scale / max(snap.scale, 0.0001)
        guard ratio >= Self.minReuseScaleRatio && ratio <= Self.maxReuseScaleRatio else {
            return false
        }
        let dx = tx - ratio * snap.tx
        let dy = ty - ratio * snap.ty
        let leftInBase = -dx / ratio
        let rightInBase = (viewportSize.width - dx) / ratio
        let topInBase = -dy / ratio
        let bottomInBase = (viewportSize.height - dy) / ratio
        let ov = snap.overscan + 0.5
        return leftInBase >= -ov
            && rightInBase <= viewportSize.width + ov
            && topInBase >= -ov
            && bottomInBase <= viewportSize.height + ov
    }

    /// Exact scale + translation mapping a cached `(W + 2*ov) × (H + 2*ov)` snapshot directly onto
    /// the live viewport via `.scaleEffect(scaleRatio, anchor: .topLeading).offset(x: offsetX, y: offsetY)`.
    func gpuDelta(for snap: GestureFrameSnapshot) -> GPUDelta {
        let ratio = scale / max(snap.scale, 0.0001)
        let dx = tx - ratio * (snap.tx + snap.overscan)
        let dy = ty - ratio * (snap.ty + snap.overscan)
        return GPUDelta(scaleRatio: ratio, offsetX: dx, offsetY: dy)
    }

    /// Affine GPU transform mapping a cached `(W + 2*ov) × (H + 2*ov)` snapshot directly to the live camera with zero pixel drift.
    func deltaTransform(for snap: GestureFrameSnapshot) -> CGAffineTransform {
        let d = gpuDelta(for: snap)
        return CGAffineTransform(a: d.scaleRatio, b: 0, c: 0, d: d.scaleRatio, tx: d.offsetX, ty: d.offsetY)
    }

    @discardableResult
    func ensureValidSnapshot(
        viewportSize: CGSize,
        layoutGeneration: UInt64,
        paintGeneration: UInt64
    ) -> GestureFrameSnapshot {
        let safeVP = CGSize(width: max(1, round(viewportSize.width)), height: max(1, round(viewportSize.height)))
        if let existing = snapshot,
           canReuseSnapshot(
               existing,
               viewportSize: safeVP,
               layoutGeneration: layoutGeneration,
               paintGeneration: paintGeneration
           ) {
            return existing
        }
        let fresh = GestureFrameSnapshot(
            scale: scale,
            tx: tx,
            ty: ty,
            viewportSize: safeVP,
            overscan: Self.computeOverscan(for: safeVP, isGestureActive: isGestureActive),
            layoutGeneration: layoutGeneration,
            paintGeneration: paintGeneration
        )
        snapshot = fresh
        return fresh
    }

    func beginInteractiveGesture(
        viewportSize: CGSize,
        layoutGeneration: UInt64,
        paintGeneration: UInt64
    ) {
        settleTask?.cancel()
        settleTask = nil
        isGestureActive = true
        _ = ensureValidSnapshot(
            viewportSize: viewportSize,
            layoutGeneration: layoutGeneration,
            paintGeneration: paintGeneration
        )
    }

    func endInteractiveGesture(
        delayNanoseconds: UInt64 = 90_000_000,
        viewportSize: CGSize,
        layoutGeneration: UInt64,
        paintGeneration: UInt64
    ) {
        settleTask?.cancel()
        if delayNanoseconds == 0 {
            performCrispSettle(
                viewportSize: viewportSize,
                layoutGeneration: layoutGeneration,
                paintGeneration: paintGeneration
            )
            return
        }
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.performCrispSettle(
                viewportSize: viewportSize,
                layoutGeneration: layoutGeneration,
                paintGeneration: paintGeneration
            )
        }
    }

    func performCrispSettle(
        viewportSize: CGSize,
        layoutGeneration: UInt64,
        paintGeneration: UInt64
    ) {
        settleTask?.cancel()
        settleTask = nil
        isGestureActive = false
        isPopoverSuppressedByGesture = false
        gestureSamplesSincePopoverArm = 0
        gestureTravelSincePopoverArm = 0
        guard viewportSize.width > 8, viewportSize.height > 8 else { return }
        let safeVP = CGSize(width: max(1, round(viewportSize.width)), height: max(1, round(viewportSize.height)))
        snapshot = GestureFrameSnapshot(
            scale: scale,
            tx: tx,
            ty: ty,
            viewportSize: safeVP,
            overscan: Self.computeOverscan(for: safeVP, isGestureActive: false),
            layoutGeneration: layoutGeneration,
            paintGeneration: paintGeneration
        )
    }
}

// MARK: - Pillar 1C & 2C: Connector Path Cache (`.flower`, `.oblique`, `.arrow`, `.triangle`)

@MainActor
final class ConnectorPathCache {
    struct Key: Hashable {
        var bx: Int
        var by: Int
        var fx: Int
        var fy: Int
        var tx: Int
        var ty: Int
        var dir: MindMapLayout.Direction
        var style: MapEdgeStyle
        var tailX: Int?
    }

    static let shared = ConnectorPathCache()
    private var table: [Key: Path] = [:]

    func path(
        border: CGPoint,
        fork: CGPoint,
        target: CGPoint,
        direction: MindMapLayout.Direction,
        style: MapEdgeStyle,
        underlineTailX: CGFloat? = nil
    ) -> Path {
        let key = Key(
            bx: Int((border.x * 2).rounded()),
            by: Int((border.y * 2).rounded()),
            fx: Int((fork.x * 2).rounded()),
            fy: Int((fork.y * 2).rounded()),
            tx: Int((target.x * 2).rounded()),
            ty: Int((target.y * 2).rounded()),
            dir: direction,
            style: style,
            tailX: underlineTailX.map { Int(($0 * 2).rounded()) }
        )
        if let hit = table[key] { return hit }
        var built = Self.buildPath(border: border, fork: fork, target: target, direction: direction, style: style)
        if let tailX = underlineTailX {
            built.addLine(to: CGPoint(x: tailX, y: target.y))
        }
        if table.count > 12_000 {
            table.removeAll(keepingCapacity: true)
        }
        table[key] = built
        return built
    }

    nonisolated static func buildPath(
        border: CGPoint,
        fork s: CGPoint,
        target e: CGPoint,
        direction: MindMapLayout.Direction,
        style: MapEdgeStyle
    ) -> Path {
        var p = Path()
        p.move(to: border)
        if border != s && style != .flower {
            p.addLine(to: s)
        }
        if direction == .indent || direction == .indentLeft {
            let corner = CGPoint(x: s.x, y: e.y)
            if style == .orthogonal || style == .oblique {
                p.addLine(to: corner)
            } else {
                let r = min(8, abs(e.y - s.y), abs(e.x - s.x))
                p.addArc(tangent1End: corner, tangent2End: e, radius: max(r, 0.1))
            }
            p.addLine(to: e)
            return p
        }

        switch style {
        case .curve:
            switch direction {
            case .down, .up:
                let dy = (e.y - s.y) * 0.48
                p.addCurve(
                    to: e,
                    control1: CGPoint(x: s.x, y: s.y + dy),
                    control2: CGPoint(x: e.x, y: e.y - dy)
                )
            default:
                let dx = (e.x - s.x) * 0.48
                p.addCurve(
                    to: e,
                    control1: CGPoint(x: s.x + dx, y: s.y),
                    control2: CGPoint(x: e.x - dx, y: e.y)
                )
            }

        case .flower:
            // Organic petal curve radiating smoothly with outward bloom before easing horizontally/vertically into target
            let origin = border
            switch direction {
            case .down, .up:
                let dy = e.y - origin.y
                let dx = e.x - origin.x
                let c1 = CGPoint(x: origin.x + dx * 0.62, y: origin.y + dy * 0.14)
                let c2 = CGPoint(x: origin.x + dx * 0.88, y: origin.y + dy * 0.68)
                p.addCurve(to: e, control1: c1, control2: c2)
            default:
                let dx = e.x - origin.x
                let dy = e.y - origin.y
                let c1 = CGPoint(x: origin.x + dx * 0.14, y: origin.y + dy * 0.64)
                let c2 = CGPoint(x: origin.x + dx * 0.66, y: e.y)
                p.addCurve(to: e, control1: c1, control2: c2)
            }

        case .oblique:
            // Crisp 3-segment geometric diagonal polyline
            if direction == .down || direction == .up {
                let dx = e.x - s.x
                let dy = e.y - s.y
                if abs(dx) < 1.0 {
                    p.addLine(to: e)
                } else {
                    let diagSpan = min(abs(dy) * 0.56, max(12, min(abs(dx) * 0.72, 28)))
                    let signY: CGFloat = dy >= 0 ? 1 : -1
                    let knee1Y = s.y + signY * max(4, (abs(dy) - diagSpan) * 0.36)
                    let knee2Y = min(max(knee1Y + signY * diagSpan, min(s.y, e.y)), max(s.y, e.y))
                    p.addLine(to: CGPoint(x: s.x, y: knee1Y))
                    p.addLine(to: CGPoint(x: e.x, y: knee2Y))
                    p.addLine(to: e)
                }
            } else {
                let dx = e.x - s.x
                let dy = e.y - s.y
                if abs(dy) < 1.0 {
                    p.addLine(to: e)
                } else {
                    let diagSpan = min(abs(dx) * 0.58, max(14, min(abs(dy) * 0.68, 30)))
                    let signX: CGFloat = dx >= 0 ? 1 : -1
                    let knee1X = s.x + signX * max(4, (abs(dx) - diagSpan) * 0.32)
                    let knee2X = min(max(knee1X + signX * diagSpan, min(s.x, e.x)), max(s.x, e.x))
                    p.addLine(to: CGPoint(x: knee1X, y: s.y))
                    p.addLine(to: CGPoint(x: knee2X, y: e.y))
                    p.addLine(to: e)
                }
            }

        case .orthogonal:
            if direction == .down || direction == .up {
                let midY = s.y + (e.y - s.y) * 0.5
                p.addLine(to: CGPoint(x: s.x, y: midY))
                p.addLine(to: CGPoint(x: e.x, y: midY))
            } else {
                let midX = s.x + (e.x - s.x) * 0.5
                p.addLine(to: CGPoint(x: midX, y: s.y))
                p.addLine(to: CGPoint(x: midX, y: e.y))
            }
            p.addLine(to: e)

        case .elbow:
            if direction == .down || direction == .up {
                let midY = s.y + (e.y - s.y) * 0.5
                if abs(e.x - s.x) < 0.5 { p.addLine(to: e); return p }
                let r = min(9, abs(e.x - s.x) / 2, abs(midY - s.y))
                p.addArc(tangent1End: CGPoint(x: s.x, y: midY), tangent2End: CGPoint(x: e.x, y: midY), radius: r)
                p.addArc(tangent1End: CGPoint(x: e.x, y: midY), tangent2End: e, radius: r)
            } else {
                let midX = s.x + (e.x - s.x) * 0.5
                if abs(e.y - s.y) < 0.5 { p.addLine(to: e); return p }
                let r = min(9, abs(e.y - s.y) / 2, abs(midX - s.x))
                p.addArc(tangent1End: CGPoint(x: midX, y: s.y), tangent2End: CGPoint(x: midX, y: e.y), radius: r)
                p.addArc(tangent1End: CGPoint(x: midX, y: e.y), tangent2End: e, radius: r)
            }
            p.addLine(to: e)
        }
        return p
    }

    nonisolated static func finishAngle(for direction: MindMapLayout.Direction) -> CGFloat {
        switch direction {
        case .right, .indent: 0
        case .left, .indentLeft: .pi
        case .down: .pi * 0.5
        case .up: -.pi * 0.5
        }
    }

    nonisolated static func drawLineFinish(
        _ ctx: GraphicsContext,
        finish: MapLineFinishStyle,
        at tip: CGPoint,
        direction: MindMapLayout.Direction,
        color: Color,
        lineWidth: CGFloat
    ) {
        guard finish != .none else { return }
        let angle = finishAngle(for: direction)
        let len: CGFloat = max(6.5, lineWidth * 3.6)
        let spread: CGFloat = .pi / 5.8
        let p1 = CGPoint(x: tip.x - len * cos(angle - spread), y: tip.y - len * sin(angle - spread))
        let p2 = CGPoint(x: tip.x - len * cos(angle + spread), y: tip.y - len * sin(angle + spread))

        switch finish {
        case .none:
            break
        case .arrow:
            var chevron = Path()
            chevron.move(to: p1)
            chevron.addLine(to: tip)
            chevron.addLine(to: p2)
            ctx.stroke(
                chevron,
                with: .color(color),
                style: StrokeStyle(lineWidth: max(1.4, lineWidth * 0.95), lineCap: .round, lineJoin: .round)
            )
        case .triangle:
            var tri = Path()
            tri.move(to: tip)
            tri.addLine(to: p1)
            tri.addLine(to: p2)
            tri.closeSubpath()
            ctx.fill(tri, with: .color(color))
        }
    }
}

// MARK: - macOS Direct AppKit Gesture & Trackpad Bridge (Zero ScrollView Overhead)

#if os(macOS)
struct MacDirectCanvasGestureSurface: NSViewRepresentable {
    var isActive: Bool
    var isEditingText: Bool
    var isLinkingArrow: Bool
    var isBoxSelectingMode: Bool
    var hitTestableNodeAtScreen: (CGPoint) -> RowID?
    var canStartMarqueeAtScreen: (CGPoint) -> Bool
    var onTapScreen: (CGPoint, NSEvent.ModifierFlags) -> Void
    var onRightClickNode: (RowID, CGPoint) -> Void
    var onPanDelta: (CGFloat, CGFloat) -> Void
    var onFocalZoomFactor: (CGFloat, CGPoint) -> Void
    var onGestureBegan: () -> Void
    var onGestureEnded: () -> Void
    var onMarqueeChangedScreen: (CGPoint, CGPoint, Bool) -> Void
    var onMarqueeEndedScreen: (CGPoint, CGPoint, Bool) -> Void
    var onNodeDragChangedScreen: (RowID, CGPoint) -> Void
    var onNodeDragEndedScreen: (RowID, CGPoint) -> Void
    var onArrowHoverScreen: (CGPoint) -> Void
    var onDeleteKeyPressed: () -> Void

    func makeNSView(context: Context) -> MacDirectCanvasNSView {
        let view = MacDirectCanvasNSView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: MacDirectCanvasNSView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: MacDirectCanvasNSView) {
        view.isActive = isActive
        view.isEditingText = isEditingText
        if !isActive || isEditingText {
            view.resetSpaceHold()
        }
        view.isLinkingArrow = isLinkingArrow
        view.isBoxSelectingMode = isBoxSelectingMode
        view.hitTestableNodeAtScreen = hitTestableNodeAtScreen
        view.canStartMarqueeAtScreen = canStartMarqueeAtScreen
        view.onTapScreen = onTapScreen
        view.onRightClickNode = onRightClickNode
        view.onPanDelta = onPanDelta
        view.onFocalZoomFactor = onFocalZoomFactor
        view.onGestureBegan = onGestureBegan
        view.onGestureEnded = onGestureEnded
        view.onMarqueeChangedScreen = onMarqueeChangedScreen
        view.onMarqueeEndedScreen = onMarqueeEndedScreen
        view.onNodeDragChangedScreen = onNodeDragChangedScreen
        view.onNodeDragEndedScreen = onNodeDragEndedScreen
        view.onArrowHoverScreen = onArrowHoverScreen
        view.onDeleteKeyPressed = onDeleteKeyPressed
    }
}

final class MacDirectCanvasNSView: NSView {
    var isActive = true
    var isEditingText = false
    var isLinkingArrow = false
    var isBoxSelectingMode = false
    var hitTestableNodeAtScreen: ((CGPoint) -> RowID?)?
    var canStartMarqueeAtScreen: ((CGPoint) -> Bool)?
    var onTapScreen: ((CGPoint, NSEvent.ModifierFlags) -> Void)?
    var onRightClickNode: ((RowID, CGPoint) -> Void)?
    var onPanDelta: ((CGFloat, CGFloat) -> Void)?
    var onFocalZoomFactor: ((CGFloat, CGPoint) -> Void)?
    var onGestureBegan: (() -> Void)?
    var onGestureEnded: (() -> Void)?
    var onMarqueeChangedScreen: ((CGPoint, CGPoint, Bool) -> Void)?
    var onMarqueeEndedScreen: ((CGPoint, CGPoint, Bool) -> Void)?
    var onNodeDragChangedScreen: ((RowID, CGPoint) -> Void)?
    var onNodeDragEndedScreen: ((RowID, CGPoint) -> Void)?
    var onArrowHoverScreen: ((CGPoint) -> Void)?
    var onDeleteKeyPressed: (() -> Void)?

    override var isFlipped: Bool { true }

    private nonisolated(unsafe) var keyMonitor: Any?
    private var trackingAreaRef: NSTrackingArea?
    private var isSpaceHeld = false
    private var isPanningWithMouse = false
    private var lastPanScreenPt: CGPoint = .zero

    private enum LeftDragIntent {
        case undecidedTap(origin: CGPoint, modifiers: NSEvent.ModifierFlags, candidateNode: RowID?, canMarquee: Bool)
        case marquee(origin: CGPoint, additive: Bool)
        case reparentNode(nodeID: RowID)
        case spacePan
    }

    private var leftIntent: LeftDragIntent?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tearDownKeyMonitor()
        guard window != nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyMonitorEvent(event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    private func tearDownKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        resetSpaceHold()
    }

    func resetSpaceHold() {
        isSpaceHeld = false
        if isPanningWithMouse {
            isPanningWithMouse = false
            NSCursor.arrow.set()
        }
    }

    private var discreteWheelSettleWorkItem: DispatchWorkItem?

    private func scheduleDiscreteWheelEnd() {
        discreteWheelSettleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.onGestureEnded?()
        }
        discreteWheelSettleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    private func handleKeyMonitorEvent(_ event: NSEvent) -> NSEvent? {
        guard isActive,
              !isHiddenOrHasHiddenAncestor,
              let win = window,
              event.window === win else {
            return event
        }
        let responderIsText = (win.firstResponder is NSTextView) || (win.firstResponder is NSText)
        if event.type == .keyDown {
            if !isEditingText && !responderIsText {
                let noCmdMods = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
                if event.keyCode == 49 && noCmdMods {
                    isSpaceHeld = true
                    if event.isARepeat { return nil }
                } else if (event.keyCode == 51 || event.keyCode == 117) && noCmdMods {
                    onDeleteKeyPressed?()
                    return nil
                }
            }
        } else if event.type == .keyUp, event.keyCode == 49 {
            isSpaceHeld = false
            if case .spacePan = leftIntent {
                leftIntent = nil
                NSCursor.arrow.set()
                onGestureEnded?()
            }
        }
        return event
    }

    private func localPoint(for event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    override func magnify(with event: NSEvent) {
        guard isActive else { return }
        discreteWheelSettleWorkItem?.cancel()
        if event.phase == .began || event.phase == .mayBegin || event.phase.isEmpty || event.phase == .changed {
            onGestureBegan?()
        }
        // Symmetric 1:1 trackpad pinch magnification anchored under cursor:
        // exp(+m) * exp(-m) == 1.0 exactly with zero scale drift.
        if abs(event.magnification) > 0.0001 {
            let factor = max(0.70, min(1.42, exp(event.magnification)))
            onFocalZoomFactor?(factor, localPoint(for: event))
        }
        if event.phase == .ended || event.phase == .cancelled {
            onGestureEnded?()
        } else {
            scheduleDiscreteWheelEnd()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard isActive else { return }
        let anchor = localPoint(for: event)
        let mods = event.modifierFlags.intersection([.command, .control, .option])

        if !mods.isEmpty {
            onGestureBegan?()
            let rawDelta = event.hasPreciseScrollingDeltas ? (event.scrollingDeltaY * 0.0055) : (event.scrollingDeltaY * 0.06)
            if abs(rawDelta) > 0.0001 {
                onFocalZoomFactor?(max(0.84, min(1.18, exp(rawDelta))), anchor)
            }
            if event.phase == .ended || event.phase == .cancelled {
                discreteWheelSettleWorkItem?.cancel()
                onGestureEnded?()
            } else {
                scheduleDiscreteWheelEnd()
            }
            return
        }

        if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            onGestureBegan?()
        }
        let mult: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
        onPanDelta?(event.scrollingDeltaX * mult, event.scrollingDeltaY * mult)

        let endedDirect = (event.phase == .ended || (!event.phase.isEmpty && event.phase == .cancelled)) && event.momentumPhase.isEmpty
        let endedMomentum = event.momentumPhase == .ended || event.momentumPhase == .cancelled
        if endedDirect || endedMomentum {
            discreteWheelSettleWorkItem?.cancel()
            onGestureEnded?()
        } else {
            // Universal inactivity watchdog: guarantees `onGestureEnded` fires even if macOS drops
            // a trackpad `.ended` / momentum event or the user interrupts momentum with a click.
            scheduleDiscreteWheelEnd()
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard isActive else { return }
        isPanningWithMouse = true
        lastPanScreenPt = localPoint(for: event)
        NSCursor.closedHand.set()
        onGestureBegan?()
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard isPanningWithMouse else { return }
        let now = localPoint(for: event)
        onPanDelta?(now.x - lastPanScreenPt.x, now.y - lastPanScreenPt.y)
        lastPanScreenPt = now
        NSCursor.closedHand.set()
    }

    override func otherMouseUp(with event: NSEvent) {
        guard isPanningWithMouse else { return }
        isPanningWithMouse = false
        NSCursor.arrow.set()
        onGestureEnded?()
    }

    override func mouseMoved(with event: NSEvent) {
        guard isActive, isLinkingArrow else { return }
        onArrowHoverScreen?(localPoint(for: event))
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isActive else { return }
        discreteWheelSettleWorkItem?.cancel()
        onGestureEnded?()
        let pt = localPoint(for: event)
        if let nodeID = hitTestableNodeAtScreen?(pt) {
            onRightClickNode?(nodeID, pt)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isActive else { return }
        // Immediately end any lingering scroll/momentum gesture on pointer down so node clicks
        // always render the floating action bar and note preview reliably.
        discreteWheelSettleWorkItem?.cancel()
        discreteWheelSettleWorkItem = nil
        onGestureEnded?()
        let pt = localPoint(for: event)
        if event.modifierFlags.contains(.control), let nodeID = hitTestableNodeAtScreen?(pt) {
            onRightClickNode?(nodeID, pt)
            leftIntent = nil
            return
        }
        if isSpaceHeld && !isEditingText {
            leftIntent = .spacePan
            lastPanScreenPt = pt
            NSCursor.closedHand.set()
            onGestureBegan?()
            return
        }
        if isBoxSelectingMode {
            let additive = !event.modifierFlags.intersection([.shift, .command]).isEmpty
            leftIntent = .marquee(origin: pt, additive: additive)
            return
        }
        let hitNode = isLinkingArrow ? nil : hitTestableNodeAtScreen?(pt)
        let canMarquee = !isLinkingArrow && (canStartMarqueeAtScreen?(pt) ?? false)
        leftIntent = .undecidedTap(
            origin: pt,
            modifiers: event.modifierFlags,
            candidateNode: hitNode,
            canMarquee: canMarquee
        )
    }

    override func mouseDragged(with event: NSEvent) {
        guard isActive, let intent = leftIntent else { return }
        let pt = localPoint(for: event)
        switch intent {
        case .spacePan:
            onPanDelta?(pt.x - lastPanScreenPt.x, pt.y - lastPanScreenPt.y)
            lastPanScreenPt = pt
            NSCursor.closedHand.set()

        case .marquee(let origin, let additive):
            onMarqueeChangedScreen?(origin, pt, additive)

        case .reparentNode(let nodeID):
            onNodeDragChangedScreen?(nodeID, pt)

        case .undecidedTap(let origin, let modifiers, let candidateNode, let canMarquee):
            let dist = hypot(pt.x - origin.x, pt.y - origin.y)
            guard dist >= 5.0 else { return }
            if let nodeID = candidateNode {
                leftIntent = .reparentNode(nodeID: nodeID)
                onNodeDragChangedScreen?(nodeID, pt)
            } else if canMarquee {
                let additive = !modifiers.intersection([.shift, .command]).isEmpty
                leftIntent = .marquee(origin: origin, additive: additive)
                onMarqueeChangedScreen?(origin, pt, additive)
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isActive, let intent = leftIntent else { return }
        let pt = localPoint(for: event)
        leftIntent = nil
        switch intent {
        case .spacePan:
            NSCursor.arrow.set()
            onGestureEnded?()
        case .marquee(let origin, let additive):
            onMarqueeEndedScreen?(origin, pt, additive)
        case .reparentNode(let nodeID):
            onNodeDragEndedScreen?(nodeID, pt)
        case .undecidedTap(_, let modifiers, _, _):
            onTapScreen?(pt, modifiers)
        }
    }
}
#endif

// MARK: - iOS / iPadOS Direct UIKit Simultaneous 1:1 Pinch + Pan + Momentum Bridge

#if !os(macOS)
struct IOSDirectCanvasGestureSurface: UIViewRepresentable {
    var isActive: Bool
    var isLinkingArrow: Bool
    var isBoxSelectingMode: Bool
    var hitTestableNodeAtScreen: (CGPoint) -> RowID?
    var onTapScreen: (CGPoint) -> Void
    var onPanDelta: (CGFloat, CGFloat) -> Void
    var onSimultaneousPinchAndPan: (CGFloat, CGPoint, CGPoint) -> Void
    var onGestureBegan: () -> Void
    var onGestureEnded: () -> Void
    var onMarqueeChangedScreen: (CGPoint, CGPoint) -> Void
    var onMarqueeEndedScreen: (CGPoint, CGPoint) -> Void
    var onArrowDragChangedScreen: (CGPoint) -> Void
    var onArrowDragEndedScreen: (CGPoint) -> Void
    var onNodeDragChangedScreen: (RowID, CGPoint) -> Void
    var onNodeDragEndedScreen: (RowID, CGPoint) -> Void

    func makeUIView(context: Context) -> IOSDirectCanvasUIView {
        let view = IOSDirectCanvasUIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        sync(view)
        return view
    }

    func updateUIView(_ uiView: IOSDirectCanvasUIView, context: Context) {
        sync(uiView)
    }

    private func sync(_ view: IOSDirectCanvasUIView) {
        view.isActive = isActive
        view.isLinkingArrow = isLinkingArrow
        view.isBoxSelectingMode = isBoxSelectingMode
        view.hitTestableNodeAtScreen = hitTestableNodeAtScreen
        view.onTapScreen = onTapScreen
        view.onPanDelta = onPanDelta
        view.onSimultaneousPinchAndPan = onSimultaneousPinchAndPan
        view.onGestureBegan = onGestureBegan
        view.onGestureEnded = onGestureEnded
        view.onMarqueeChangedScreen = onMarqueeChangedScreen
        view.onMarqueeEndedScreen = onMarqueeEndedScreen
        view.onArrowDragChangedScreen = onArrowDragChangedScreen
        view.onArrowDragEndedScreen = onArrowDragEndedScreen
        view.onNodeDragChangedScreen = onNodeDragChangedScreen
        view.onNodeDragEndedScreen = onNodeDragEndedScreen
    }
}

final class IOSDirectCanvasUIView: UIView, UIGestureRecognizerDelegate {
    var isActive = true
    var isLinkingArrow = false
    var isBoxSelectingMode = false
    var hitTestableNodeAtScreen: ((CGPoint) -> RowID?)?
    var onTapScreen: ((CGPoint) -> Void)?
    var onPanDelta: ((CGFloat, CGFloat) -> Void)?
    var onSimultaneousPinchAndPan: ((CGFloat, CGPoint, CGPoint) -> Void)?
    var onGestureBegan: (() -> Void)?
    var onGestureEnded: (() -> Void)?
    var onMarqueeChangedScreen: ((CGPoint, CGPoint) -> Void)?
    var onMarqueeEndedScreen: ((CGPoint, CGPoint) -> Void)?
    var onArrowDragChangedScreen: ((CGPoint) -> Void)?
    var onArrowDragEndedScreen: ((CGPoint) -> Void)?
    var onNodeDragChangedScreen: ((RowID, CGPoint) -> Void)?
    var onNodeDragEndedScreen: ((RowID, CGPoint) -> Void)?

    private var panRecognizer: UIPanGestureRecognizer!
    private var pinchRecognizer: UIPinchGestureRecognizer!
    private var tapRecognizer: UITapGestureRecognizer!
    private var longPressRecognizer: UILongPressGestureRecognizer!

    private var marqueeOriginScreen: CGPoint = .zero
    private var lastPinchCentroid: CGPoint = .zero
    private var hasValidPinchCentroid: Bool = false
    private var suppressPanUntilAllTouchesUp: Bool = false
    private var draggedNodeID: RowID?

    private var displayLink: CADisplayLink?
    private var momentumVelocity: CGPoint = .zero
    private var lastMomentumTimestamp: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureRecognizers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureRecognizers()
    }

    private func configureRecognizers() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.delegate = self
        addGestureRecognizer(tap)
        tapRecognizer = tap

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        addGestureRecognizer(pan)
        panRecognizer = pan

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        pinchRecognizer = pinch

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.36
        longPress.allowableMovement = 12
        longPress.delegate = self
        addGestureRecognizer(longPress)
        longPressRecognizer = longPress
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            stopMomentum(notifyEnd: false)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if displayLink != nil {
            stopMomentum(notifyEnd: true)
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        let pair: Set<ObjectIdentifier> = [ObjectIdentifier(gestureRecognizer), ObjectIdentifier(otherGestureRecognizer)]
        let panPinch: Set<ObjectIdentifier> = [ObjectIdentifier(panRecognizer), ObjectIdentifier(pinchRecognizer)]
        return pair == panPinch
    }

    @objc private func handleTap(_ gr: UITapGestureRecognizer) {
        guard isActive, gr.state == .ended else { return }
        stopMomentum(notifyEnd: true)
        onTapScreen?(gr.location(in: self))
    }

    @objc private func handleLongPress(_ gr: UILongPressGestureRecognizer) {
        guard isActive, !isBoxSelectingMode, !isLinkingArrow else { return }
        let pt = gr.location(in: self)
        switch gr.state {
        case .began:
            stopMomentum(notifyEnd: false)
            if let hit = hitTestableNodeAtScreen?(pt) {
                draggedNodeID = hit
                onNodeDragChangedScreen?(hit, pt)
            }
        case .changed:
            if let hit = draggedNodeID {
                onNodeDragChangedScreen?(hit, pt)
            }
        case .ended, .cancelled, .failed:
            if let hit = draggedNodeID {
                draggedNodeID = nil
                onNodeDragEndedScreen?(hit, pt)
            }
        default:
            break
        }
    }

    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        guard isActive, draggedNodeID == nil else { return }
        let loc = gr.location(in: self)

        if isBoxSelectingMode {
            switch gr.state {
            case .began:
                marqueeOriginScreen = loc
                onMarqueeChangedScreen?(marqueeOriginScreen, loc)
            case .changed:
                onMarqueeChangedScreen?(marqueeOriginScreen, loc)
            case .ended, .cancelled, .failed:
                onMarqueeEndedScreen?(marqueeOriginScreen, loc)
            default:
                break
            }
            return
        }

        if isLinkingArrow {
            switch gr.state {
            case .began, .changed:
                onArrowDragChangedScreen?(loc)
            case .ended, .cancelled, .failed:
                onArrowDragEndedScreen?(loc)
            default:
                break
            }
            return
        }

        // When 2-finger pinch is actively tracking (or just ended while one finger is still lifting off),
        // never inject a single-finger pan jump or launch fling momentum!
        let pinchDriving = pinchRecognizer.state == .began || pinchRecognizer.state == .changed

        switch gr.state {
        case .began:
            stopMomentum(notifyEnd: false)
            gr.setTranslation(.zero, in: self)
            if !pinchDriving && gr.numberOfTouches < 2 {
                suppressPanUntilAllTouchesUp = false
            } else {
                suppressPanUntilAllTouchesUp = true
            }
            onGestureBegan?()

        case .changed:
            let delta = gr.translation(in: self)
            gr.setTranslation(.zero, in: self)
            if gr.numberOfTouches >= 2 || pinchDriving {
                suppressPanUntilAllTouchesUp = true
                return
            }
            if !suppressPanUntilAllTouchesUp {
                onPanDelta?(delta.x, delta.y)
            }

        case .ended:
            let wasSuppressed = pinchDriving || suppressPanUntilAllTouchesUp
            if !pinchDriving {
                suppressPanUntilAllTouchesUp = false
            }
            if pinchDriving {
                return
            }
            if wasSuppressed {
                onGestureEnded?()
                return
            }
            let vel = gr.velocity(in: self)
            if hypot(vel.x, vel.y) > 95 {
                startMomentum(velocity: vel)
            } else {
                onGestureEnded?()
            }

        case .cancelled, .failed:
            if !pinchDriving {
                suppressPanUntilAllTouchesUp = false
                onGestureEnded?()
            }

        default:
            break
        }
    }

    @objc private func handlePinch(_ gr: UIPinchGestureRecognizer) {
        guard isActive, !isBoxSelectingMode, !isLinkingArrow, draggedNodeID == nil else { return }
        switch gr.state {
        case .began:
            stopMomentum(notifyEnd: false)
            suppressPanUntilAllTouchesUp = true
            // Always zero out the initial recognition-threshold scale delta so frame 1 never jumps.
            gr.scale = 1.0
            if gr.numberOfTouches >= 2 {
                lastPinchCentroid = gr.location(in: self)
                hasValidPinchCentroid = true
            } else {
                hasValidPinchCentroid = false
            }
            onGestureBegan?()
        case .changed:
            // CRITICAL: When one finger lifts slightly before the other, UIKit emits a final `.changed`
            // with `numberOfTouches == 1`, teleporting `gr.location(in: self)` from the 2-finger midpoint
            // to the lone remaining finger! Ignore any frame with fewer than 2 active touches.
            guard gr.numberOfTouches >= 2 else {
                gr.scale = 1.0
                hasValidPinchCentroid = false
                return
            }
            let centroid = gr.location(in: self)
            let rawFactor = gr.scale
            gr.scale = 1.0
            guard hasValidPinchCentroid else {
                lastPinchCentroid = centroid
                hasValidPinchCentroid = true
                return
            }
            let factor = min(max(rawFactor, 0.5), 2.0)
            let jumpDist = hypot(centroid.x - lastPinchCentroid.x, centroid.y - lastPinchCentroid.y)
            if jumpDist > 120 {
                // Guard against touch-index reassignment spikes: keep scale anchored cleanly without teleporting.
                onSimultaneousPinchAndPan?(factor, centroid, centroid)
            } else {
                onSimultaneousPinchAndPan?(factor, lastPinchCentroid, centroid)
            }
            lastPinchCentroid = centroid
        case .ended, .cancelled, .failed:
            gr.scale = 1.0
            hasValidPinchCentroid = false
            if panRecognizer.state != .began && panRecognizer.state != .changed {
                suppressPanUntilAllTouchesUp = false
            }
            onGestureEnded?()
        default:
            break
        }
    }

    // MARK: Smooth 60/120Hz `CADisplayLink` Inertial Pan Deceleration

    private func startMomentum(velocity: CGPoint) {
        stopMomentum(notifyEnd: false)
        momentumVelocity = velocity
        lastMomentumTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(stepMomentum(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopMomentum(notifyEnd: Bool) {
        displayLink?.invalidate()
        displayLink = nil
        momentumVelocity = .zero
        lastMomentumTimestamp = 0
        if notifyEnd {
            onGestureEnded?()
        }
    }

    @objc private func stepMomentum(_ link: CADisplayLink) {
        if lastMomentumTimestamp == 0 {
            lastMomentumTimestamp = link.timestamp
            return
        }
        let dt = min(max(link.timestamp - lastMomentumTimestamp, 0.001), 0.05)
        lastMomentumTimestamp = link.timestamp

        let dx = momentumVelocity.x * dt
        let dy = momentumVelocity.y * dt
        onPanDelta?(dx, dy)

        // Apple UIScrollView normal deceleration rate (`0.992` per millisecond)
        let decay = pow(0.992, dt * 1000.0)
        momentumVelocity.x *= decay
        momentumVelocity.y *= decay

        if hypot(momentumVelocity.x, momentumVelocity.y) < 22.0 {
            stopMomentum(notifyEnd: true)
        }
    }
}
#endif
