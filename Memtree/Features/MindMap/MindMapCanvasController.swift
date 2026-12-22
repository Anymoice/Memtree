import CoreGraphics
import MindAnkiCore
import Observation
import SwiftUI

#if os(macOS)
import AppKit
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

// MARK: - Focal-Point-Preserving Viewport Controller

@MainActor
final class CanvasViewportController {
    #if os(macOS)
    weak var scrollView: NSScrollView?

    /// Adjusts `NSScrollView` scroll origin synchronously (and re-affirms after SwiftUI layout)
    /// so `anchorInViewport` stays pinned over the exact same unscaled canvas coordinate when zooming.
    func adjustScrollForFocalZoom(
        from oldScale: CGFloat,
        to newScale: CGFloat,
        anchorInViewport: CGPoint,
        naturalSize: CGSize,
        viewportSize: CGSize
    ) {
        guard let scrollView, abs(newScale - oldScale) > 0.0001 else { return }
        let clip = scrollView.contentView
        let curOrigin = clip.bounds.origin

        let oldScaledW = naturalSize.width * oldScale
        let oldScaledH = naturalSize.height * oldScale
        let oldPadX = max(0, (viewportSize.width - oldScaledW) * 0.5)
        let oldPadY = max(0, (viewportSize.height - oldScaledH) * 0.5)

        let anchorY = clip.isFlipped ? anchorInViewport.y : (viewportSize.height - anchorInViewport.y)
        let canvasX = (curOrigin.x + anchorInViewport.x - oldPadX) / max(oldScale, 0.01)
        let canvasY = (curOrigin.y + anchorY - oldPadY) / max(oldScale, 0.01)

        let newScaledW = naturalSize.width * newScale
        let newScaledH = naturalSize.height * newScale
        let newPadX = max(0, (viewportSize.width - newScaledW) * 0.5)
        let newPadY = max(0, (viewportSize.height - newScaledH) * 0.5)

        let rawTargetX = max(0, canvasX * newScale + newPadX - anchorInViewport.x)
        let rawTargetY = max(0, canvasY * newScale + newPadY - anchorY)

        applyScrollOrigin(CGPoint(x: rawTargetX, y: rawTargetY), expectedDocSize: CGSize(width: newScaledW + newPadX * 2, height: newScaledH + newPadY * 2))
        DispatchQueue.main.async { [weak self] in
            self?.applyScrollOrigin(
                CGPoint(x: rawTargetX, y: rawTargetY),
                expectedDocSize: CGSize(width: newScaledW + newPadX * 2, height: newScaledH + newPadY * 2)
            )
        }
    }

    func centerOnCanvasPoint(
        _ canvasPoint: CGPoint,
        scale: CGFloat,
        naturalSize: CGSize,
        viewportSize: CGSize
    ) {
        guard scrollView != nil, viewportSize.width > 10, viewportSize.height > 10 else { return }
        let scaledW = naturalSize.width * scale
        let scaledH = naturalSize.height * scale
        let padX = max(0, (viewportSize.width - scaledW) * 0.5)
        let padY = max(0, (viewportSize.height - scaledH) * 0.5)
        let targetX = max(0, canvasPoint.x * scale + padX - viewportSize.width * 0.5)
        let targetY = max(0, canvasPoint.y * scale + padY - viewportSize.height * 0.5)
        let docSize = CGSize(width: scaledW + padX * 2, height: scaledH + padY * 2)
        DispatchQueue.main.async { [weak self] in
            self?.applyScrollOrigin(CGPoint(x: targetX, y: targetY), expectedDocSize: docSize)
        }
    }

    private func applyScrollOrigin(_ target: CGPoint, expectedDocSize: CGSize) {
        guard let scrollView, let docView = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let docW = max(docView.bounds.width, expectedDocSize.width)
        let docH = max(docView.bounds.height, expectedDocSize.height)
        let maxX = max(0, docW - clip.bounds.width)
        let maxY = max(0, docH - clip.bounds.height)
        let clamped = NSPoint(
            x: min(max(0, target.x), maxX),
            y: min(max(0, target.y), maxY)
        )
        clip.scroll(to: clamped)
        scrollView.reflectScrolledClipView(clip)
    }
    #endif
}

// MARK: - macOS Native AppKit Canvas Interaction Bridge
// Handles:
// 1. Cursor-anchored trackpad pinch (`magnify`) & `⌘/⌃/⌥ + Scroll Wheel` smooth zooming
// 2. Middle-mouse wheel drag & `Space + Left-mouse drag` grab-hand panning
// 3. Direct empty-canvas Left-mouse drag sky-blue marquee box selection (`框选`)
// 4. Live mouse hover tracking during arrow-relation creation (`arrowSourceID != nil`)

#if os(macOS)
struct MacCanvasInteractionBridge: NSViewRepresentable {
    let controller: CanvasViewportController
    var isActive: Bool = true
    var scale: CGFloat
    var padX: CGFloat
    var padY: CGFloat
    var isEditingText: Bool
    var isLinkingArrow: Bool
    var canStartMarqueeAt: (CGPoint) -> Bool
    var onFocalZoomFactor: (CGFloat, CGPoint) -> Void
    var onMarqueeChanged: (CGPoint, CGPoint, Bool) -> Void
    var onMarqueeEnded: (CGPoint, CGPoint, Bool) -> Void
    var onArrowHover: (CGPoint) -> Void

    func makeNSView(context: Context) -> MacCanvasInteractionNSView {
        let view = MacCanvasInteractionNSView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: MacCanvasInteractionNSView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: MacCanvasInteractionNSView) {
        view.controller = controller
        view.isActive = isActive
        if !isActive {
            view.resetSpaceHold()
        }
        view.scale = max(scale, 0.04)
        view.padX = padX
        view.padY = padY
        view.isEditingText = isEditingText
        if isEditingText {
            view.resetSpaceHold()
        }
        view.isLinkingArrow = isLinkingArrow
        view.canStartMarqueeAt = canStartMarqueeAt
        view.onFocalZoomFactor = onFocalZoomFactor
        view.onMarqueeChanged = onMarqueeChanged
        view.onMarqueeEnded = onMarqueeEnded
        view.onArrowHover = onArrowHover
        if let sv = view.enclosingScrollView, controller.scrollView !== sv {
            controller.scrollView = sv
        }
    }
}

final class MacCanvasInteractionNSView: NSView {
    weak var controller: CanvasViewportController?
    var isActive = true
    var scale: CGFloat = 1
    var padX: CGFloat = 0
    var padY: CGFloat = 0
    var isEditingText = false
    var isLinkingArrow = false
    var canStartMarqueeAt: ((CGPoint) -> Bool)?
    var onFocalZoomFactor: ((CGFloat, CGPoint) -> Void)?
    var onMarqueeChanged: ((CGPoint, CGPoint, Bool) -> Void)?
    var onMarqueeEnded: ((CGPoint, CGPoint, Bool) -> Void)?
    var onArrowHover: ((CGPoint) -> Void)?

    private nonisolated(unsafe) var monitor: Any?
    private var isMiddlePanning = false
    private var isSpaceHeld = false
    private var isSpacePanning = false
    private var lastPanWinPt: NSPoint = .zero

    private var pendingMarqueeCanvasOrigin: CGPoint?
    private var pendingMarqueeWinOrigin: NSPoint = .zero
    private var pendingMarqueeAdditive = false
    private var isDraggingMarquee = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tearDownMonitor()
        guard window != nil else { return }
        if let sv = enclosingScrollView {
            controller?.scrollView = sv
        }
        let mask: NSEvent.EventTypeMask = [
            .magnify,
            .scrollWheel,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp,
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .mouseMoved,
            .keyDown, .keyUp,
        ]
        monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            return self.handleEvent(event)
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func tearDownMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isMiddlePanning || isSpacePanning {
            isMiddlePanning = false
            isSpacePanning = false
            NSCursor.arrow.set()
        }
        pendingMarqueeCanvasOrigin = nil
        isDraggingMarquee = false
    }

    func resetSpaceHold() {
        isSpaceHeld = false
        if isSpacePanning {
            isSpacePanning = false
            NSCursor.arrow.set()
        }
    }

    /// Returns `true` when `windowPoint` hits the canvas inside `scrollView` rather than
    /// a floating overlay toolbar above `scrollView`, an `NSControl`, `NSTextView`, or `NSScroller`.
    private func hitsCanvasSurface(_ windowPoint: NSPoint, in scrollView: NSScrollView, window win: NSWindow) -> Bool {
        let ptInScroll = scrollView.convert(windowPoint, from: nil)
        guard scrollView.bounds.contains(ptInScroll) else { return false }
        if let hit = win.contentView?.hitTest(windowPoint) {
            guard hit === scrollView || hit.isDescendant(of: scrollView) else { return false }
            var cur: NSView? = hit
            while let v = cur, v !== scrollView {
                if v is NSControl || v is NSTextView || v is NSScroller {
                    return false
                }
                cur = v.superview
            }
        }
        return true
    }

    /// Converts a window coordinate into unscaled Mind Map canvas coordinates.
    private func unscaledCanvasPoint(for windowPoint: NSPoint, in scrollView: NSScrollView) -> CGPoint? {
        guard let docView = scrollView.documentView else { return nil }
        let ptInDoc = docView.convert(windowPoint, from: nil)
        let docY = docView.isFlipped ? ptInDoc.y : (docView.bounds.height - ptInDoc.y)
        return CGPoint(
            x: (ptInDoc.x - padX) / max(scale, 0.04),
            y: (docY - padY) / max(scale, 0.04)
        )
    }

    private func viewportPoint(for windowPoint: NSPoint, in scrollView: NSScrollView) -> CGPoint {
        let pt = scrollView.convert(windowPoint, from: nil)
        let y = scrollView.isFlipped ? pt.y : (scrollView.bounds.height - pt.y)
        return CGPoint(x: pt.x, y: y)
    }

    private func panScrollView(_ scrollView: NSScrollView, deltaWindow dx: CGFloat, _ dy: CGFloat) {
        guard let docView = scrollView.documentView else { return }
        let clip = scrollView.contentView
        var newOrigin = clip.bounds.origin
        newOrigin.x -= dx
        newOrigin.y += clip.isFlipped ? dy : -dy

        let maxX = max(0, docView.bounds.width - clip.bounds.width)
        let maxY = max(0, docView.bounds.height - clip.bounds.height)
        newOrigin.x = min(max(0, newOrigin.x), maxX)
        newOrigin.y = min(max(0, newOrigin.y), maxY)

        clip.scroll(to: newOrigin)
        scrollView.reflectScrolledClipView(clip)
    }

    private func handleEvent(_ event: NSEvent) -> NSEvent? {
        guard isActive,
              !isHiddenOrHasHiddenAncestor,
              let win = self.window,
              event.window === win,
              let scrollView = self.enclosingScrollView else {
            return event
        }
        if controller?.scrollView !== scrollView {
            controller?.scrollView = scrollView
        }

        switch event.type {
        case .keyDown:
            if !isEditingText,
               !(win.firstResponder is NSTextView),
               event.keyCode == 49,
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                isSpaceHeld = true
            }
            return event

        case .keyUp:
            if event.keyCode == 49 {
                isSpaceHeld = false
                if isSpacePanning {
                    isSpacePanning = false
                    NSCursor.arrow.set()
                }
            }
            return event

        case .magnify:
            let ptInScroll = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.bounds.contains(ptInScroll) else { return event }
            let damped = event.magnification * 0.45
            let factor = max(0.82, min(1.22, 1.0 + damped))
            let anchor = viewportPoint(for: event.locationInWindow, in: scrollView)
            onFocalZoomFactor?(factor, anchor)
            return nil

        case .scrollWheel:
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            guard !mods.isEmpty else { return event }
            let ptInScroll = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.bounds.contains(ptInScroll) else { return event }
            let rawDelta = event.hasPreciseScrollingDeltas ? (event.scrollingDeltaY * 0.0032) : (event.scrollingDeltaY * 0.032)
            guard abs(rawDelta) > 0.00015 else { return nil }
            let factor = max(0.88, min(1.14, exp(rawDelta)))
            let anchor = viewportPoint(for: event.locationInWindow, in: scrollView)
            onFocalZoomFactor?(factor, anchor)
            return nil

        case .otherMouseDown:
            let ptInScroll = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.bounds.contains(ptInScroll) else { return event }
            isMiddlePanning = true
            lastPanWinPt = event.locationInWindow
            NSCursor.closedHand.set()
            return nil

        case .otherMouseDragged:
            guard isMiddlePanning else { return event }
            let nowPt = event.locationInWindow
            panScrollView(scrollView, deltaWindow: nowPt.x - lastPanWinPt.x, nowPt.y - lastPanWinPt.y)
            lastPanWinPt = nowPt
            NSCursor.closedHand.set()
            return nil

        case .otherMouseUp:
            guard isMiddlePanning else { return event }
            isMiddlePanning = false
            NSCursor.arrow.set()
            return nil

        case .mouseMoved:
            if isLinkingArrow,
               hitsCanvasSurface(event.locationInWindow, in: scrollView, window: win),
               let canvasPt = unscaledCanvasPoint(for: event.locationInWindow, in: scrollView) {
                onArrowHover?(canvasPt)
            }
            return event

        case .leftMouseDown:
            pendingMarqueeCanvasOrigin = nil
            isDraggingMarquee = false
            guard hitsCanvasSurface(event.locationInWindow, in: scrollView, window: win) else {
                return event
            }
            if isSpaceHeld && !isEditingText {
                isSpacePanning = true
                lastPanWinPt = event.locationInWindow
                NSCursor.closedHand.set()
                return nil
            }
            if !isLinkingArrow,
               event.clickCount == 1,
               let canvasPt = unscaledCanvasPoint(for: event.locationInWindow, in: scrollView),
               canStartMarqueeAt?(canvasPt) == true {
                pendingMarqueeCanvasOrigin = canvasPt
                pendingMarqueeWinOrigin = event.locationInWindow
                pendingMarqueeAdditive = !event.modifierFlags.intersection([.shift, .command]).isEmpty
            }
            return event

        case .leftMouseDragged:
            if isSpacePanning {
                let nowPt = event.locationInWindow
                panScrollView(scrollView, deltaWindow: nowPt.x - lastPanWinPt.x, nowPt.y - lastPanWinPt.y)
                lastPanWinPt = nowPt
                NSCursor.closedHand.set()
                return nil
            }
            if let origin = pendingMarqueeCanvasOrigin,
               let current = unscaledCanvasPoint(for: event.locationInWindow, in: scrollView) {
                let dist = hypot(
                    event.locationInWindow.x - pendingMarqueeWinOrigin.x,
                    event.locationInWindow.y - pendingMarqueeWinOrigin.y
                )
                if isDraggingMarquee || dist >= 4 {
                    isDraggingMarquee = true
                    onMarqueeChanged?(origin, current, pendingMarqueeAdditive)
                    return nil
                }
            }
            return event

        case .leftMouseUp:
            if isSpacePanning {
                isSpacePanning = false
                NSCursor.arrow.set()
                return nil
            }
            if isDraggingMarquee,
               let origin = pendingMarqueeCanvasOrigin {
                let endPt = unscaledCanvasPoint(for: event.locationInWindow, in: scrollView) ?? origin
                pendingMarqueeCanvasOrigin = nil
                isDraggingMarquee = false
                onMarqueeEnded?(origin, endPt, pendingMarqueeAdditive)
                return nil
            }
            pendingMarqueeCanvasOrigin = nil
            isDraggingMarquee = false
            return event

        default:
            return event
        }
    }
}
#endif
