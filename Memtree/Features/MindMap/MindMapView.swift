import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Node Typography & Sizing

/// Typography / padding of one mind-map node, derived from its depth, the
/// map structure, custom width, XMind markers/numbering, and inline note.
struct MapNodeStyle: Hashable {
    var depth: Int
    var heading: Int = 0
    var textStyle: NodeTextStyle = []
    var underlineTopic = false
    var isDone = false
    var markerCount: Int = 0
    var numberPrefix: String?
    var noteText: String?
    var customWidth: CGFloat?

    init(
        depth: Int,
        node: OutlineNode?,
        structure: MapStructure,
        numberPrefix: String? = nil,
        overrideWidth: CGFloat? = nil
    ) {
        self.depth = depth
        heading = node?.heading ?? 0
        textStyle = node?.textStyle ?? []
        isDone = node?.isDone ?? false
        markerCount = node?.markerList.count ?? 0
        self.numberPrefix = numberPrefix
        if let rawNote = node?.note?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNote.isEmpty {
            noteText = rawNote
        } else {
            noteText = nil
        }
        if let overrideWidth {
            customWidth = overrideWidth
        } else if let w = node?.customWidth {
            customWidth = CGFloat(NodeWidth.clamp(w))
        } else {
            customWidth = nil
        }
        underlineTopic = depth >= 2 && structure.usesUnderlineTopics && noteText == nil
    }

    var fontSize: CGFloat {
        let base: CGFloat = switch depth {
        case 0: 18
        case 1: 15
        default: 13.5
        }
        return base + NodeHeading.sizeBoost(heading)
    }

    static let noteFontSize: CGFloat = 11.5

    var isBold: Bool { depth == 0 || textStyle.contains(.bold) }
    var isSemibold: Bool { depth == 1 || heading > 0 }

    var font: Font {
        var f = Font.system(size: fontSize, weight: isBold ? .bold : isSemibold ? .semibold : .regular, design: .rounded)
        if textStyle.contains(.italic) { f = f.italic() }
        return f
    }

    var platformFont: PlatformFont {
        let weight: PlatformFont.Weight = isBold ? .bold : isSemibold ? .semibold : .regular
        return PlatformFont.systemFont(ofSize: fontSize, weight: weight)
    }

    static var notePlatformFont: PlatformFont {
        PlatformFont.systemFont(ofSize: noteFontSize, weight: .regular)
    }

    var padding: CGSize {
        if depth == 0 { return CGSize(width: 20, height: 12) }
        if depth == 1 { return CGSize(width: 14, height: 8) }
        if underlineTopic { return CGSize(width: 6, height: 5) }
        return CGSize(width: 10, height: 7)
    }

    var cornerRadius: CGFloat {
        switch depth {
        case 0: 14
        case 1: 10
        default: 8
        }
    }

    /// Leading width occupied by completion checkmark + XMind markers + sequence number prefix.
    var leadingAccessoryWidth: CGFloat {
        var w: CGFloat = 0
        if isDone { w += 19 }
        if markerCount > 0 { w += CGFloat(markerCount) * 18 + 2 }
        if let prefix = numberPrefix, !prefix.isEmpty {
            w += CGFloat(prefix.count) * (fontSize * 0.58) + 8
        }
        return w
    }
}

/// Measures node labels and inline notes with the platform text system (cached).
@MainActor
final class MindMapMeasurer {
    static let shared = MindMapMeasurer()
    private var cache: [String: CGSize] = [:]
    let defaultMaxWidth: CGFloat = 260
    let maxNoteHeight: CGFloat = 68

    func size(_ text: String, style: MapNodeStyle) -> CGSize {
        let widthTag = style.customWidth.map { "\(Int($0.rounded()))" } ?? "auto"
        let key = "\(style.fontSize)|\(style.isBold)|\(style.isSemibold)|\(Int(style.leadingAccessoryWidth))|\(style.depth)|\(style.underlineTopic)|\(widthTag)|\(text)|\(style.noteText ?? "")"
        if let cached = cache[key] { return cached }

        let pad = style.padding
        let fixedOuterWidth = style.customWidth.map { min(max($0, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)) }
        let availableContentWidth: CGFloat
        if let fixedOuterWidth {
            availableContentWidth = max(44, fixedOuterWidth - pad.width * 2 - 4)
        } else {
            availableContentWidth = defaultMaxWidth
        }

        let titleAvailWidth = max(36, availableContentWidth - style.leadingAccessoryWidth)
        let label = text.isEmpty ? " " : text
        let titleRect = NSAttributedString(string: label, attributes: [.font: style.platformFont])
            .boundingRect(
                with: CGSize(width: titleAvailWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )

        var contentWidth = ceil(min(titleRect.width, titleAvailWidth)) + style.leadingAccessoryWidth
        var contentHeight = max(ceil(titleRect.height), style.markerCount > 0 ? 18 : 0)

        if let note = style.noteText, !note.isEmpty {
            let noteAvailWidth = max(56, availableContentWidth - 14)
            let noteRect = NSAttributedString(string: note, attributes: [.font: MapNodeStyle.notePlatformFont])
                .boundingRect(
                    with: CGSize(width: noteAvailWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
            let noteBoxWidth = ceil(min(noteRect.width, noteAvailWidth)) + 16
            let noteBoxHeight = min(ceil(noteRect.height), maxNoteHeight) + 10
            contentWidth = max(contentWidth, noteBoxWidth)
            contentHeight += 6 + noteBoxHeight
        }

        let finalWidth = fixedOuterWidth ?? (contentWidth + pad.width * 2 + 6)
        let finalHeight = contentHeight + pad.height * 2

        let result = CGSize(width: ceil(finalWidth), height: ceil(finalHeight))
        if cache.count > 6000 { cache.removeAll() }
        cache[key] = result
        return result
    }
}

// MARK: - Zero-Lag Isolated Inline Node Editor

/// Isolates keystroke `@State` locally so typing never invalidates `MindMapView`
/// or triggers full-tree layout / Canvas redraws on every character.
private struct InlineNodeEditorView: View {
    let nodeID: RowID
    let initialText: String
    let font: Font
    let textColor: Color
    let onCommit: (RowID, String) -> Void
    let onCancel: () -> Void

    @State private var draft: String
    @State private var didFinish = false
    @FocusState private var isFieldFocused: Bool

    init(
        nodeID: RowID,
        initialText: String,
        font: Font,
        textColor: Color,
        onCommit: @escaping (RowID, String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.nodeID = nodeID
        self.initialText = initialText
        self.font = font
        self.textColor = textColor
        self.onCommit = onCommit
        self.onCancel = onCancel
        _draft = State(initialValue: initialText)
    }

    var body: some View {
        TextField("输入主题…", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(textColor)
            .focused($isFieldFocused)
            .onSubmit {
                finishCommit()
            }
            #if os(macOS)
            .onExitCommand {
                didFinish = true
                onCancel()
            }
            #endif
            .onAppear {
                DispatchQueue.main.async {
                    isFieldFocused = true
                }
            }
            .onDisappear {
                if !didFinish {
                    didFinish = true
                    onCommit(nodeID, draft)
                }
            }
    }

    private func finishCommit() {
        guard !didFinish else { return }
        didFinish = true
        onCommit(nodeID, draft)
    }
}

// MARK: - Connectors & Geometry Helpers

enum MindMapEdges {
    static func anchors(
        parent a: CGRect,
        parentUnderline: Bool,
        child b: CGRect,
        childUnderline: Bool,
        direction: MindMapLayout.Direction
    ) -> (CGPoint, CGPoint) {
        let ay = parentUnderline ? a.maxY : a.midY
        let by = childUnderline ? b.maxY : b.midY
        switch direction {
        case .right: return (CGPoint(x: a.maxX, y: ay), CGPoint(x: b.minX, y: by))
        case .left: return (CGPoint(x: a.minX, y: ay), CGPoint(x: b.maxX, y: by))
        case .down: return (CGPoint(x: a.midX, y: a.maxY), CGPoint(x: b.midX, y: b.minY))
        case .indent: return (CGPoint(x: a.minX + 14, y: a.maxY), CGPoint(x: b.minX, y: b.midY))
        }
    }

    static func controls(_ s: CGPoint, _ e: CGPoint, _ direction: MindMapLayout.Direction) -> (CGPoint, CGPoint) {
        switch direction {
        case .down:
            let dy = (e.y - s.y) * 0.5
            return (CGPoint(x: s.x, y: s.y + dy), CGPoint(x: e.x, y: e.y - dy))
        default:
            let dx = (e.x - s.x) * 0.5
            return (CGPoint(x: s.x + dx, y: s.y), CGPoint(x: e.x - dx, y: e.y))
        }
    }

    static func path(_ s: CGPoint, _ e: CGPoint, direction: MindMapLayout.Direction, style: MapEdgeStyle) -> Path {
        var p = Path()
        p.move(to: s)
        if direction == .indent {
            let corner = CGPoint(x: s.x, y: e.y)
            if style == .straight {
                p.addLine(to: corner)
            } else {
                let r = min(7, abs(e.y - s.y), abs(e.x - s.x))
                p.addArc(tangent1End: corner, tangent2End: e, radius: max(r, 0.1))
            }
            p.addLine(to: e)
            return p
        }
        switch style {
        case .curve, .tapered:
            let (c1, c2) = controls(s, e, direction)
            p.addCurve(to: e, control1: c1, control2: c2)
        case .straight:
            p.addLine(to: e)
        case .elbow:
            if direction == .down {
                let midY = s.y + (e.y - s.y) * 0.5
                if abs(e.x - s.x) < 0.5 { p.addLine(to: e); return p }
                let r = min(8, abs(e.x - s.x) / 2, abs(midY - s.y))
                p.addArc(tangent1End: CGPoint(x: s.x, y: midY), tangent2End: CGPoint(x: e.x, y: midY), radius: r)
                p.addArc(tangent1End: CGPoint(x: e.x, y: midY), tangent2End: e, radius: r)
            } else {
                let midX = s.x + (e.x - s.x) * 0.5
                if abs(e.y - s.y) < 0.5 { p.addLine(to: e); return p }
                let r = min(8, abs(e.y - s.y) / 2, abs(midX - s.x))
                p.addArc(tangent1End: CGPoint(x: midX, y: s.y), tangent2End: CGPoint(x: midX, y: e.y), radius: r)
                p.addArc(tangent1End: CGPoint(x: midX, y: e.y), tangent2End: e, radius: r)
            }
            p.addLine(to: e)
        }
        return p
    }

    static func tapered(_ s: CGPoint, _ e: CGPoint, direction: MindMapLayout.Direction, w0: CGFloat, w1: CGFloat) -> Path {
        let (c1, c2) = controls(s, e, direction)
        let n = 18
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), u = 1 - t
            let pt = CGPoint(
                x: u * u * u * s.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * e.x,
                y: u * u * u * s.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * e.y
            )
            var d = CGPoint(
                x: 3 * u * u * (c1.x - s.x) + 6 * u * t * (c2.x - c1.x) + 3 * t * t * (e.x - c2.x),
                y: 3 * u * u * (c1.y - s.y) + 6 * u * t * (c2.y - c1.y) + 3 * t * t * (e.y - c2.y)
            )
            let len = max(hypot(d.x, d.y), 0.0001)
            d = CGPoint(x: d.x / len, y: d.y / len)
            let half = (w0 + (w1 - w0) * t) / 2
            left.append(CGPoint(x: pt.x - d.y * half, y: pt.y + d.x * half))
            right.append(CGPoint(x: pt.x + d.y * half, y: pt.y - d.x * half))
        }
        var p = Path()
        p.addLines(left)
        p.addLines(right.reversed())
        p.closeSubpath()
        return p
    }

    static func lineWidth(childDepth: Int) -> CGFloat {
        switch childDepth {
        case 1: 2.4
        case 2: 1.8
        default: 1.4
        }
    }

    /// Computes start, quadratic control point, end, and midpoint for an XMind relationship arrow.
    static func relationCurve(from a: CGRect, to b: CGRect, curvature: Double) -> (start: CGPoint, control: CGPoint, end: CGPoint, mid: CGPoint) {
        let dx = b.midX - a.midX
        let dy = b.midY - a.midY
        let start: CGPoint
        let end: CGPoint
        if abs(dx) >= abs(dy) * 0.85 {
            start = CGPoint(x: dx >= 0 ? a.maxX : a.minX, y: a.midY)
            end = CGPoint(x: dx >= 0 ? b.minX : b.maxX, y: b.midY)
        } else {
            start = CGPoint(x: a.midX, y: dy >= 0 ? a.maxY : a.minY)
            end = CGPoint(x: b.midX, y: dy >= 0 ? b.minY : b.maxY)
        }
        let vx = end.x - start.x
        let vy = end.y - start.y
        let dist = max(hypot(vx, vy), 1)
        let nx = -vy / dist
        let ny = vx / dist
        let offset = max(36, dist * CGFloat(abs(curvature))) * (curvature >= 0 ? 1 : -1)
        let control = CGPoint(
            x: (start.x + end.x) * 0.5 + nx * offset,
            y: (start.y + end.y) * 0.5 + ny * offset
        )
        // Quadratic Bezier at t = 0.5: 0.25*S + 0.5*C + 0.25*E
        let mid = CGPoint(
            x: 0.25 * start.x + 0.5 * control.x + 0.25 * end.x,
            y: 0.25 * start.y + 0.5 * control.y + 0.25 * end.y
        )
        return (start, control, end, mid)
    }
}

// MARK: - Canvas

/// Laid-out mind map renderer supporting inline notes, XMind markers/numbering,
/// custom node width handles, group boundaries, and curved relationship arrows.
struct MindMapCanvas: View {
    let tree: OutlineTree
    let root: RowID?
    let rootTitle: String
    var structure: MapStructure = .right
    var theme: MapTheme = .mist
    var edgeStyle: MapEdgeStyle = .curve
    var relations: [MindMapRelation] = []
    var groups: [MindMapGroup] = []
    var liveWidths: [RowID: CGFloat] = [:]
    var mastery: [RowID: MasteryLevel] = [:]
    var heatmap = false
    var showGrid = false
    var selected: RowID?
    /// Additional highlighted nodes (review lineage or active marquee box-selection).
    var highlight: Set<RowID> = []
    var editing: RowID?
    var precomputedLayout: MindMapLayout.Result? = nil
    var drawsBackground = true
    var zoomScale: CGFloat = 1
    var onTap: (RowID?) -> Void = { _ in }
    var onDoubleTap: (RowID?) -> Void = { _ in }
    var onEditNote: (RowID) -> Void = { _ in }
    var onToggleCollapse: (RowID) -> Void = { _ in }
    var onCommitEdit: (RowID, String) -> Void = { _, _ in }
    var onCancelEdit: () -> Void = {}
    var onLiveResizeWidth: ((RowID, CGFloat?) -> Void)? = nil
    var onCommitResizeWidth: ((RowID, Int?) -> Void)? = nil
    var onSelectRelation: ((MindMapRelation) -> Void)? = nil
    var onSelectGroup: ((MindMapGroup) -> Void)? = nil
    /// Drag & drop: (dragged node, new parent; nil = current root).
    var onDrop: ((RowID, RowID?) -> Void)?
    var contextMenu: ((RowID) -> AnyView)?

    static let margin: CGFloat = 76

    private var palette: MapPalette { theme.palette }

    static func nodeLabel(_ id: RowID, in tree: OutlineTree) -> String {
        guard let n = tree[id] else { return "" }
        let t = ClozeRenderer.plainText(n.content)
        return t.isEmpty ? " " : t
    }

    @MainActor
    static func computeLayout(
        tree: OutlineTree,
        root: RowID?,
        rootTitle: String,
        structure: MapStructure,
        liveWidths: [RowID: CGFloat] = [:]
    ) -> MindMapLayout.Result {
        let measurer = MindMapMeasurer.shared
        let offset = root.map { tree.ancestors(of: $0).count } ?? -1
        let rootNode = root.flatMap { tree[$0] }
        let rootStyle = MapNodeStyle(
            depth: 0,
            node: rootNode,
            structure: structure,
            numberPrefix: root.flatMap { tree.numberPrefix(for: $0) },
            overrideWidth: root.flatMap { liveWidths[$0] }
        )
        return MindMapLayout.layout(
            tree: tree,
            root: root,
            rootSize: measurer.size(rootTitle, style: rootStyle),
            config: MindMapLayout.Config(
                horizontalGap: structure == .tree ? 42 : 56,
                verticalGap: structure.usesUnderlineTopics ? 14 : 18,
                structure: structure,
                treeIndent: 34
            )
        ) { id in
            let depth = id == root ? 0 : tree.ancestors(of: id).count - offset
            let style = MapNodeStyle(
                depth: depth,
                node: tree[id],
                structure: structure,
                numberPrefix: depth == 0 ? nil : tree.numberPrefix(for: id),
                overrideWidth: liveWidths[id]
            )
            return measurer.size(nodeLabel(id, in: tree), style: style)
        }
    }

    func style(for key: RowID?, depth: Int) -> MapNodeStyle {
        MapNodeStyle(
            depth: depth,
            node: key.flatMap { tree[$0] },
            structure: structure,
            numberPrefix: (depth == 0 || key == nil) ? nil : key.flatMap { tree.numberPrefix(for: $0) },
            overrideWidth: key.flatMap { liveWidths[$0] }
        )
    }

    var layout: MindMapLayout.Result {
        if let precomputedLayout { return precomputedLayout }
        return Self.computeLayout(
            tree: tree,
            root: root,
            rootTitle: rootTitle,
            structure: structure,
            liveWidths: liveWidths
        )
    }

    func label(_ id: RowID) -> String {
        Self.nodeLabel(id, in: tree)
    }

    private func groupBoundingRect(_ group: MindMapGroup, result: MindMapLayout.Result, margin m: CGFloat) -> CGRect? {
        var ids = Set<RowID>()
        for nid in group.nodeIDs {
            if group.includeSubtrees {
                ids.formUnion(tree.subtree(of: nid))
            } else {
                ids.insert(nid)
            }
        }
        var unionRect: CGRect?
        for nid in ids {
            guard let frame = result.frames[nid] else { continue }
            let r = frame.rect.offsetBy(dx: m, dy: m)
            unionRect = unionRect.map { $0.union(r) } ?? r
        }
        guard var box = unionRect else { return nil }
        let topExtra: CGFloat = group.title.isEmpty ? 10 : 20
        box = CGRect(
            x: box.minX - 12,
            y: box.minY - topExtra,
            width: box.width + 24,
            height: box.height + topExtra + 10
        )
        return box
    }

    var body: some View {
        let result = layout
        let m = Self.margin
        let size = CGSize(width: result.bounds.width + m * 2, height: result.bounds.height + m * 2)

        ZStack(alignment: .topLeading) {
            Canvas { ctx, canvasSize in
                if showGrid {
                    drawDotGrid(ctx, size: canvasSize)
                }
                drawGroups(ctx, result: result, margin: m)
                drawEdges(ctx, result: result, margin: m)
                drawRelations(ctx, result: result, margin: m)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onTapGesture {
                onTap(nil)
            }

            // Group title badges (clickable to edit / delete boundary)
            ForEach(groups) { group in
                if let box = groupBoundingRect(group, result: result, margin: m) {
                    groupBadgeView(group: group, box: box)
                }
            }

            // Topic nodes
            ForEach(result.order, id: \.self) { key in
                if let frame = result.frames[key] {
                    nodeView(key: key, frame: frame)
                        .frame(width: frame.rect.width, height: frame.rect.height)
                        .position(x: frame.rect.midX + m, y: frame.rect.midY + m)
                        .id(key.map { "n\($0)" } ?? "root")
                }
            }

            // Collapse / expand count pills
            ForEach(result.order, id: \.self) { key in
                if let id = key, let frame = result.frames[key], frame.depth > 0 {
                    collapseToggle(id: id, frame: frame, margin: m)
                }
            }

            // Relationship arrow midpoint label pills (clickable to edit / delete arrow)
            ForEach(relations) { rel in
                if let a = result.frames[rel.fromNodeID], let b = result.frames[rel.toNodeID] {
                    let curve = MindMapEdges.relationCurve(
                        from: a.rect.offsetBy(dx: m, dy: m),
                        to: b.rect.offsetBy(dx: m, dy: m),
                        curvature: rel.curvature
                    )
                    relationPillView(rel: rel, at: curve.mid)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background { if drawsBackground { palette.canvas } }
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }

    /// Subtle dot grid with dynamic step so huge canvases stay 120fps smooth.
    private func drawDotGrid(_ ctx: GraphicsContext, size: CGSize) {
        let step: CGFloat = (size.width * size.height > 2_800_000) ? 36 : 24
        var dots = Path()
        var y: CGFloat = step / 2
        while y < size.height {
            var x: CGFloat = step / 2
            while x < size.width {
                dots.addRect(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                x += step
            }
            y += step
        }
        ctx.fill(dots, with: .color(palette.dotGrid.opacity(0.65)))
    }

    // MARK: XMind Group Boundaries & Relationship Arrows

    private func drawGroups(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat) {
        for group in groups {
            guard let box = groupBoundingRect(group, result: result, margin: m) else { continue }
            let shape = Path(roundedRect: box, cornerRadius: 14)
            let c = group.color.color
            ctx.fill(shape, with: .color(c.opacity(palette.isDark ? 0.13 : 0.07)))
            ctx.stroke(
                shape,
                with: .color(c.opacity(0.75)),
                style: StrokeStyle(lineWidth: 1.7, lineCap: .round, dash: [7, 5])
            )
        }
    }

    @ViewBuilder
    private func groupBadgeView(group: MindMapGroup, box: CGRect) -> some View {
        let title = group.title.isEmpty ? "外框分组" : group.title
        Button {
            onSelectGroup?(group)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "rectangle.dashed")
                    .font(.system(size: 9, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(group.color.color))
            .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(onSelectGroup == nil)
        .position(x: box.minX + 42, y: box.minY)
    }

    private func drawRelations(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat) {
        for rel in relations {
            guard let a = result.frames[rel.fromNodeID], let b = result.frames[rel.toNodeID] else { continue }
            let curve = MindMapEdges.relationCurve(
                from: a.rect.offsetBy(dx: m, dy: m),
                to: b.rect.offsetBy(dx: m, dy: m),
                curvature: rel.curvature
            )
            let c = rel.color.color
            var path = Path()
            path.move(to: curve.start)
            path.addQuadCurve(to: curve.end, control: curve.control)
            ctx.stroke(
                path,
                with: .color(c.opacity(0.92)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4])
            )

            // Start anchor dot
            let dotRect = CGRect(x: curve.start.x - 3, y: curve.start.y - 3, width: 6, height: 6)
            ctx.fill(Path(ellipseIn: dotRect), with: .color(c))

            // Target arrowhead oriented along tangent (end - control)
            let tx = curve.end.x - curve.control.x
            let ty = curve.end.y - curve.control.y
            let angle = atan2(ty, tx)
            let headLength: CGFloat = 10
            let spread: CGFloat = .pi / 6
            var arrow = Path()
            arrow.move(to: curve.end)
            arrow.addLine(to: CGPoint(
                x: curve.end.x - headLength * cos(angle - spread),
                y: curve.end.y - headLength * sin(angle - spread)
            ))
            arrow.addLine(to: CGPoint(
                x: curve.end.x - headLength * cos(angle + spread),
                y: curve.end.y - headLength * sin(angle + spread)
            ))
            arrow.closeSubpath()
            ctx.fill(arrow, with: .color(c))
        }
    }

    @ViewBuilder
    private func relationPillView(rel: MindMapRelation, at mid: CGPoint) -> some View {
        Button {
            onSelectRelation?(rel)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 8.5, weight: .bold))
                if !rel.label.isEmpty {
                    Text(rel.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(rel.color.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(palette.canvas))
            .overlay(Capsule().strokeBorder(rel.color.color.opacity(0.85), lineWidth: 1.2))
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(onSelectRelation == nil)
        .position(mid)
    }

    // MARK: Tree Connectors

    private func isUnderline(_ frame: MindMapLayout.Frame, key: RowID?) -> Bool {
        guard frame.depth >= 2 && structure.usesUnderlineTopics else { return false }
        if let key, let n = tree[key], n.hasNote { return false }
        return true
    }

    private func drawEdges(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat) {
        for edge in result.edges {
            guard let a = result.frames[edge.from], let b = result.frames[edge.to] else { continue }
            let ra = a.rect.offsetBy(dx: m, dy: m), rb = b.rect.offsetBy(dx: m, dy: m)
            let (s, e) = MindMapEdges.anchors(
                parent: ra,
                parentUnderline: isUnderline(a, key: edge.from),
                child: rb,
                childUnderline: isUnderline(b, key: edge.to),
                direction: b.direction
            )
            let emphasised = edge.to.map { highlight.contains($0) } ?? false
            var color = palette.branchColor(b.branchIndex)
            if heatmap, let id = edge.to, let level = mastery[id], level != .noCards { color = level.color }
            if emphasised { color = .accentColor }
            let width = MindMapEdges.lineWidth(childDepth: b.depth) + (emphasised ? 0.8 : 0)
            if edgeStyle == .tapered, b.direction != .indent {
                let w0 = MindMapEdges.lineWidth(childDepth: max(b.depth - 1, 1)) * 2.1
                let path = MindMapEdges.tapered(s, e, direction: b.direction, w0: w0, w1: width * 0.75)
                ctx.fill(path, with: .color(color.opacity(0.9)))
            } else {
                let path = MindMapEdges.path(s, e, direction: b.direction, style: edgeStyle)
                ctx.stroke(
                    path,
                    with: .color(color.opacity(0.85)),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                )
            }
            if isUnderline(b, key: edge.to) {
                var line = Path()
                line.move(to: CGPoint(x: rb.minX, y: rb.maxY))
                line.addLine(to: CGPoint(x: rb.maxX, y: rb.maxY))
                ctx.stroke(line, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
    }

    // MARK: Nodes

    @ViewBuilder
    private func nodeView(key: RowID?, frame: MindMapLayout.Frame) -> some View {
        let id = key
        let node = id.flatMap { tree[$0] }
        let style = self.style(for: key, depth: frame.depth)
        let isRoot = frame.depth == 0
        let level = id.flatMap { mastery[$0] } ?? MasteryLevel.noCards
        let isSelected = id != nil && id == selected
        let isHighlighted = id.map { highlight.contains($0) } ?? false
        let branch = palette.branchColor(frame.branchIndex)
        let heat = heatmap && level != .noCards

        ZStack {
            nodeBackground(style: style, isRoot: isRoot, branch: branch, heat: heat ? level.color : nil)
            content(id: id, node: node, style: style, isRoot: isRoot)
                .padding(.horizontal, style.padding.width)
                .padding(.vertical, style.padding.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .overlay {
            if isSelected || isHighlighted {
                RoundedRectangle(cornerRadius: style.cornerRadius + 3, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(isSelected ? 1 : 0.65), lineWidth: 2)
                    .padding(-3)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let node, !isRoot || root != nil {
                cardBadge(node: node, level: level)
            }
        }
        .overlay(alignment: .trailing) {
            if let id, isSelected, editing != id, onCommitResizeWidth != nil {
                NodeWidthResizeHandle(
                    nodeID: id,
                    currentWidth: frame.rect.width,
                    hasCustomWidth: node?.customWidth != nil,
                    zoomScale: zoomScale,
                    onLiveWidth: { onLiveResizeWidth?(id, $0) },
                    onCommitWidth: { onCommitResizeWidth?(id, $0) }
                )
                .offset(x: 7)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onDoubleTap(id) }
        .onTapGesture { onTap(id) }
        .contextMenu {
            if let id, let menu = contextMenu { menu(id) }
        }
        .modifier(NodeDragDrop(id: id, label: id.map(label) ?? rootTitle, onDrop: editing == id ? nil : onDrop))
    }

    @ViewBuilder
    private func nodeBackground(style: MapNodeStyle, isRoot: Bool, branch: Color, heat: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
        if isRoot {
            shape.fill(palette.rootFill)
                .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.12), radius: 8, y: 2)
        } else if style.depth == 1 {
            shape.fill((heat ?? branch).opacity(palette.topicFillOpacity + (heat != nil ? 0.08 : 0)))
                .overlay(shape.strokeBorder((heat ?? branch).opacity(0.85), lineWidth: 1.2))
                .background(shape.fill(palette.canvas))
        } else if style.underlineTopic {
            if let heat { shape.fill(heat.opacity(0.18)) } else { Color.clear }
        } else {
            shape.fill(heat.map { $0.opacity(0.2) } ?? palette.boxFill)
                .overlay(shape.strokeBorder((heat ?? branch).opacity(0.5), lineWidth: 1))
        }
    }

    @ViewBuilder
    private func content(id: RowID?, node: OutlineNode?, style: MapNodeStyle, isRoot: Bool) -> some View {
        let textColor = node?.textColor?.color ?? (isRoot ? palette.rootText : palette.text)
        if let id, editing == id {
            InlineNodeEditorView(
                nodeID: id,
                initialText: node?.content ?? "",
                font: style.font,
                textColor: isRoot ? palette.rootText : palette.text,
                onCommit: onCommitEdit,
                onCancel: onCancelEdit
            )
        } else {
            VStack(alignment: .leading, spacing: 5) {
                // Primary topic body row: Done + XMind Markers + Sequence Number + Title
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if style.isDone {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.green)
                            .frame(width: 15)
                    }

                    if let markers = node?.markerList, !markers.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(markers) { m in
                                NodeMarkerBadgeView(marker: m, size: 15)
                            }
                        }
                        .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 2 }
                    }

                    if let prefix = style.numberPrefix, !prefix.isEmpty {
                        Text(prefix)
                            .font(.system(size: style.fontSize * 0.92, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(isRoot ? palette.rootText.opacity(0.88) : Color.accentColor)
                    }

                    Text(isRoot && root == nil ? rootTitle : (id.map(label) ?? rootTitle))
                        .font(style.font)
                        .underline(style.textStyle.contains(.underline))
                        .strikethrough(style.textStyle.contains(.strikethrough) || style.isDone)
                        .foregroundStyle(textColor)
                        .padding(.horizontal, node?.highlight == nil ? 0 : 2)
                        .background {
                            if let h = node?.highlight {
                                RoundedRectangle(cornerRadius: 4).fill(h.highlightColor)
                            }
                        }
                        .opacity(style.isDone ? 0.55 : 1)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Visually distinct inline Node Note block inside expanded Mind Map nodes
                if let note = style.noteText, !note.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(isRoot ? Color.white.opacity(0.7) : Color.orange.opacity(0.85))
                            .frame(width: 2.5)
                        Text(note)
                            .font(.system(size: MapNodeStyle.noteFontSize))
                            .foregroundStyle(isRoot ? palette.rootText.opacity(0.86) : palette.secondaryText)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isRoot ? Color.white.opacity(0.14) : Color.orange.opacity(palette.isDark ? 0.14 : 0.08))
                    )
                    .onTapGesture(count: 2) {
                        if let id { onEditNote(id) }
                    }
                }
            }
        }
    }

    /// Clean Apple-native card indicator pill on the node's top-right corner.
    @ViewBuilder
    private func cardBadge(node: OutlineNode, level: MasteryLevel) -> some View {
        let tint: Color = (heatmap && level != .noCards) ? level.color : .accentColor
        if node.qaCardMode != .none {
            Image(systemName: node.isBranchCard ? "rectangle.stack.fill" : "rectangle.on.rectangle.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Capsule().fill(tint))
                .overlay(Capsule().strokeBorder(palette.canvas, lineWidth: 1.5))
                .offset(x: 9, y: -8)
                .help(node.isBranchCard ? "分支卡：此节点及下属分支已制卡" : "问答卡：已制卡")
        } else if ClozeParser.containsCloze(node.content) {
            Image(systemName: "rectangle.dashed")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(heatmap && level != .noCards ? level.color : Theme.clozeOrange)
                .padding(2.5)
                .background(Circle().fill(palette.canvas))
                .offset(x: 7, y: -7)
        }
    }

    @ViewBuilder
    private func collapseToggle(id: RowID, frame: MindMapLayout.Frame, margin m: CGFloat) -> some View {
        let hasKids = tree.hasChildren(id)
        if hasKids && (frame.hasHiddenChildren || id == selected) {
            let r = frame.rect.offsetBy(dx: m, dy: m)
            let anchorY = isUnderline(frame, key: id) ? r.maxY : r.midY
            let point: CGPoint = switch frame.direction {
            case .right: CGPoint(x: r.maxX + 12, y: anchorY)
            case .left: CGPoint(x: r.minX - 12, y: anchorY)
            case .down: CGPoint(x: r.midX, y: r.maxY + 11)
            case .indent: CGPoint(x: r.minX - 12, y: r.midY)
            }
            let branch = palette.branchColor(frame.branchIndex)
            Button { onToggleCollapse(id) } label: {
                Group {
                    if frame.hasHiddenChildren {
                        Text("\(tree.subtree(of: id).count - 1)")
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .foregroundStyle(branch)
                    } else {
                        Image(systemName: "minus").font(.system(size: 8, weight: .heavy)).foregroundStyle(branch)
                    }
                }
                .frame(minWidth: 17, minHeight: 17)
                .padding(.horizontal, frame.hasHiddenChildren ? 2 : 0)
                .background(Capsule().fill(palette.canvas))
                .overlay(Capsule().strokeBorder(branch, lineWidth: 1.3))
            }
            .buttonStyle(.plain)
            .help(frame.hasHiddenChildren ? "展开分支" : "收起分支")
            .position(point)
        }
    }
}

// MARK: - Interactive Node Width Drag Handle

private struct NodeWidthResizeHandle: View {
    let nodeID: RowID
    let currentWidth: CGFloat
    let hasCustomWidth: Bool
    let zoomScale: CGFloat
    let onLiveWidth: (CGFloat?) -> Void
    let onCommitWidth: (Int?) -> Void

    @State private var dragStartWidth: CGFloat?

    var body: some View {
        Capsule()
            .fill(hasCustomWidth ? Color.accentColor : Color.accentColor.opacity(0.75))
            .frame(width: 5, height: 22)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
            .shadow(color: .black.opacity(0.15), radius: 2)
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .help("左右拖拽调整节点宽度（双击恢复自动宽度）")
            .onTapGesture(count: 2) {
                dragStartWidth = nil
                onLiveWidth(nil)
                onCommitWidth(nil)
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let base = dragStartWidth ?? currentWidth
                        if dragStartWidth == nil { dragStartWidth = currentWidth }
                        let delta = value.translation.width / max(zoomScale, 0.2)
                        let clamped = min(max(base + delta, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max))
                        onLiveWidth(clamped)
                    }
                    .onEnded { value in
                        let base = dragStartWidth ?? currentWidth
                        let delta = value.translation.width / max(zoomScale, 0.2)
                        let clamped = Int(min(max(base + delta, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)).rounded())
                        dragStartWidth = nil
                        onLiveWidth(nil)
                        onCommitWidth(clamped)
                    }
            )
    }
}

/// Drag a node onto another to make it a child (no-op for the root).
private struct NodeDragDrop: ViewModifier {
    let id: RowID?
    let label: String
    let onDrop: ((RowID, RowID?) -> Void)?
    @State private var targeted = false

    func body(content: Content) -> some View {
        if let onDrop {
            let base = content
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            .padding(-5)
                    }
                }
                .dropDestination(for: DraggedNode.self) { items, _ in
                    guard let dragged = items.first, dragged.id != id else { return false }
                    onDrop(dragged.id, id)
                    return true
                } isTargeted: { targeted = $0 }
            if let id {
                base.draggable(DraggedNode(id: id)) {
                    Text(label).font(.callout).padding(6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                }
            } else {
                base
            }
        } else {
            content
        }
    }
}

// MARK: - Interactive Mind Map View

/// Interactive mind map with Liquid Glass zoom controls, zero-lag editing,
/// inline node notes, drag-to-resize widths, relationship arrows, and marquee grouping.
struct MindMapView: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: DocumentStore

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var selected: RowID?
    @State private var editing: RowID?
    @State private var liveWidths: [RowID: CGFloat] = [:]

    // Note editor sheet
    @State private var noteEditingID: RowID?
    @State private var noteEditText = ""

    // XMind Relationship Arrow mode & editor
    @State private var arrowSourceID: RowID?
    @State private var editingRelation: MindMapRelation?

    // XMind Marquee Box-Select & Group Boundary editor
    @State private var isBoxSelecting = false
    @State private var marqueeStart: CGPoint?
    @State private var marqueeCurrent: CGPoint?
    @State private var editingGroup: MindMapGroup?

    // PNG Export
    @State private var exportDocument: PNGDocument?
    @State private var isExporting = false
    @FocusState private var focused: Bool

    var body: some View {
        let currentLayout = MindMapCanvas.computeLayout(
            tree: store.tree,
            root: store.hoisted,
            rootTitle: rootTitle,
            structure: store.mapStructure,
            liveWidths: liveWidths
        )
        let natural = CGSize(
            width: currentLayout.bounds.width + MindMapCanvas.margin * 2,
            height: currentLayout.bounds.height + MindMapCanvas.margin * 2
        )
        let marqueeHits = marqueeSelectedNodes(in: currentLayout)

        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        MindMapCanvas(
                            tree: store.tree,
                            root: store.hoisted,
                            rootTitle: rootTitle,
                            structure: store.mapStructure,
                            theme: store.mapTheme,
                            edgeStyle: store.mapEdge,
                            relations: store.mapRelations,
                            groups: store.mapGroups,
                            liveWidths: liveWidths,
                            mastery: store.mastery,
                            heatmap: store.heatmap,
                            showGrid: app.preferences.showCanvasGrid,
                            selected: selected,
                            highlight: marqueeHits,
                            editing: editing,
                            precomputedLayout: currentLayout,
                            zoomScale: scale,
                            onTap: handleNodeTap,
                            onDoubleTap: beginEditing,
                            onEditNote: beginNoteEditing,
                            onToggleCollapse: { store.toggleCollapsed($0) },
                            onCommitEdit: commitEdit,
                            onCancelEdit: {
                                editing = nil
                                focused = true
                            },
                            onLiveResizeWidth: { id, width in
                                if let width {
                                    liveWidths[id] = width
                                } else {
                                    liveWidths.removeValue(forKey: id)
                                }
                            },
                            onCommitResizeWidth: { id, width in
                                liveWidths.removeValue(forKey: id)
                                store.setCustomWidth(width, ids: [id])
                            },
                            onSelectRelation: { editingRelation = $0 },
                            onSelectGroup: { editingGroup = $0 },
                            onDrop: (isBoxSelecting || arrowSourceID != nil) ? nil : { store.reparent($0, under: $1) },
                            contextMenu: { id in
                                AnyView(
                                    Group {
                                        NodeContextMenu(store: store, nodeID: id)
                                        Divider()
                                        Button {
                                            arrowSourceID = id
                                            isBoxSelecting = false
                                        } label: {
                                            Label("从此节点引出箭头引用…", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                                        }
                                        Button {
                                            createBranchGroup(for: id)
                                        } label: {
                                            Label("为此分支添加外框标注…", systemImage: "rectangle.dashed")
                                        }
                                    }
                                )
                            }
                        )

                        // Interactive marquee box-select overlay when active
                        if isBoxSelecting {
                            Color.black.opacity(0.001)
                                .frame(width: natural.width, height: natural.height)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 3)
                                        .onChanged { value in
                                            marqueeStart = value.startLocation
                                            marqueeCurrent = value.location
                                        }
                                        .onEnded { _ in
                                            let hits = Array(marqueeSelectedNodes(in: currentLayout)).sorted()
                                            marqueeStart = nil
                                            marqueeCurrent = nil
                                            isBoxSelecting = false
                                            if !hits.isEmpty {
                                                let group = MindMapGroup(
                                                    nodeIDs: hits,
                                                    includeSubtrees: false,
                                                    title: "分组",
                                                    color: .blue
                                                )
                                                store.upsertGroup(group)
                                                editingGroup = group
                                            }
                                        }
                                )

                            if let rect = marqueeRect {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.14))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.8, dash: [6, 4]))
                                    )
                                    .frame(width: rect.width, height: rect.height)
                                    .position(x: rect.midX, y: rect.midY)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: natural.width * scale, height: natural.height * scale, alignment: .topLeading)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .center)
                }
                .scrollDisabled(isBoxSelecting)
                .background(store.mapTheme.palette.canvas)
                // Simultaneous MagnifyGesture ensures UIScrollView never blocks two-finger pinch zoom on iOS!
                .simultaneousGesture(
                    MagnifyGesture(minimumScaleDelta: 0.005)
                        .onChanged { value in
                            scale = clamp(baseScale * value.magnification)
                        }
                        .onEnded { _ in
                            baseScale = scale
                        }
                )
                // Active mode hint banner below the floating top bar
                .overlay(alignment: .top) {
                    if arrowSourceID != nil || isBoxSelecting {
                        activeModeBanner
                            .padding(.top, 54)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                // Floating Liquid Glass Zoom Pill (visible on BOTH iOS & macOS)
                .overlay(alignment: .bottomTrailing) {
                    floatingZoomPill(viewportSize: geo.size, naturalSize: natural)
                        .padding(.trailing, 14)
                        .padding(.bottom, 68)
                }
                // Bottom-center Liquid Glass editing dock
                .overlay(alignment: .bottom) {
                    VStack(spacing: 8) {
                        if store.heatmap {
                            legend
                        }
                        MindMapBottomBar(
                            store: store,
                            selected: selected,
                            isLinkingArrow: arrowSourceID != nil,
                            isBoxSelecting: isBoxSelecting,
                            onEditNote: beginNoteEditing,
                            onStartArrowLink: { id in
                                editing = nil
                                isBoxSelecting = false
                                arrowSourceID = id
                            },
                            onCancelModes: {
                                arrowSourceID = nil
                                isBoxSelecting = false
                                marqueeStart = nil
                                marqueeCurrent = nil
                            },
                            onToggleBoxSelect: {
                                editing = nil
                                arrowSourceID = nil
                                isBoxSelecting.toggle()
                                marqueeStart = nil
                                marqueeCurrent = nil
                            },
                            onGroupCurrentBranch: createBranchGroup,
                            onDelete: { id in
                                let parent = store.tree.parent(of: id)
                                store.delete(id)
                                selected = parent
                                store.focusedNodeID = parent
                            }
                        )
                    }
                }
                .onChange(of: store.focusRequest) { _, req in
                    guard let req else { return }
                    selected = req.nodeID
                    if store.viewMode == .mindMap && !req.editNote { beginEditing(req.nodeID) }
                    withAnimation { proxy.scrollTo("n\(req.nodeID)", anchor: .center) }
                }
                .onChange(of: store.focusedNodeID) { _, id in
                    guard store.viewMode == .split, let id, id != selected else { return }
                    selected = id
                    withAnimation { proxy.scrollTo("n\(id)", anchor: .center) }
                }
                .onChange(of: store.mapStructure) { _, _ in
                    DispatchQueue.main.async { withAnimation { proxy.scrollTo("root", anchor: .center) } }
                }
                .onChange(of: store.centerRootToken) { _, _ in
                    withAnimation { proxy.scrollTo("root", anchor: .center) }
                }
                .onChange(of: store.fitViewportToken) { _, _ in
                    fitToViewport(viewportSize: geo.size, naturalSize: natural)
                }
                .onChange(of: store.zoomTrigger) { _, _ in
                    if store.zoomByToken <= 0 {
                        resetZoom()
                    } else {
                        zoom(store.zoomByToken)
                    }
                }
                .onChange(of: store.exportPNGToken) { _, _ in
                    exportPNG(layout: currentLayout)
                }
                .onAppear {
                    DispatchQueue.main.async {
                        proxy.scrollTo("root", anchor: store.mapStructure == .balanced ? .center : .leading)
                    }
                }
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in
            handleKey(press, layout: currentLayout)
        }
        .onAppear { focused = true }
        .sheet(isPresented: Binding(get: { noteEditingID != nil }, set: { if !$0 { noteEditingID = nil } })) {
            noteEditorSheet
        }
        .sheet(item: $editingRelation) { rel in
            RelationEditorSheet(
                relation: rel,
                onSave: { store.upsertRelation($0) },
                onDelete: { store.deleteRelation(id: rel.id) }
            )
        }
        .sheet(item: $editingGroup) { grp in
            GroupEditorSheet(
                group: grp,
                onSave: { store.upsertGroup($0) },
                onDelete: { store.deleteGroup(id: grp.id) }
            )
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .png,
            defaultFilename: "\(rootTitle).png"
        ) { result in
            if case .failure(let error) = result { store.reportError(error) }
        }
    }

    // MARK: Floating Overlays (Mode Banner & Zoom Pill)

    private var activeModeBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: arrowSourceID != nil ? "point.topleft.down.curvedto.point.bottomright.up" : "selection.pin.in.out")
                .font(.caption.weight(.bold))
                .foregroundStyle(arrowSourceID != nil ? .orange : Color.accentColor)
            Text(arrowSourceID != nil ? "请点击目标节点创建箭头引用" : "在画布上拖拽框选多个节点打组")
                .font(.caption.weight(.semibold))
            Button("取消") {
                arrowSourceID = nil
                isBoxSelecting = false
                marqueeStart = nil
                marqueeCurrent = nil
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .appleGlassBar(cornerRadius: 18)
    }

    private func floatingZoomPill(viewportSize: CGSize, naturalSize: CGSize) -> some View {
        HStack(spacing: 2) {
            Button { zoom(1 / 1.2) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .keyboardShortcut("-", modifiers: .command)
            .help("缩小画布 (⌘-)")

            Button {
                if abs(scale - 1.0) < 0.03 {
                    fitToViewport(viewportSize: viewportSize, naturalSize: naturalSize)
                } else {
                    resetZoom()
                }
            } label: {
                Text("\(Int((scale * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 40, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut("0", modifiers: .command)
            .help("点击重置 100% / 再次点击适应屏幕")

            Button { zoom(1.2) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .keyboardShortcut("=", modifiers: .command)
            .help("放大画布 (⌘+)")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .appleGlassBar(cornerRadius: 16)
    }

    private var rootTitle: String {
        if let h = store.hoisted, let n = store.tree[h] {
            let t = ClozeRenderer.plainText(n.content)
            return t.isEmpty ? "未命名" : t
        }
        return store.title.isEmpty ? "未命名导图" : store.title
    }

    private func clamp(_ s: CGFloat) -> CGFloat { min(max(s, 0.2), 3.0) }

    private func zoom(_ factor: CGFloat) {
        withAnimation(.easeOut(duration: 0.15)) { scale = clamp(scale * factor) }
        baseScale = scale
    }

    private func resetZoom() {
        withAnimation(.easeOut(duration: 0.15)) { scale = 1 }
        baseScale = 1
    }

    private func fitToViewport(viewportSize: CGSize, naturalSize: CGSize) {
        withAnimation(.easeOut(duration: 0.18)) {
            scale = clamp(min(viewportSize.width / max(naturalSize.width, 1), viewportSize.height / max(naturalSize.height, 1), 1.2))
        }
        baseScale = scale
    }

    // MARK: Marquee & Grouping Helpers

    private var marqueeRect: CGRect? {
        guard let s = marqueeStart, let c = marqueeCurrent else { return nil }
        return CGRect(
            x: min(s.x, c.x),
            y: min(s.y, c.y),
            width: abs(c.x - s.x),
            height: abs(c.y - s.y)
        )
    }

    private func marqueeSelectedNodes(in layout: MindMapLayout.Result) -> Set<RowID> {
        guard isBoxSelecting, let rect = marqueeRect, rect.width > 4 || rect.height > 4 else { return [] }
        let m = MindMapCanvas.margin
        var hits = Set<RowID>()
        for key in layout.order {
            guard let id = key, let frame = layout.frames[key] else { continue }
            if frame.rect.offsetBy(dx: m, dy: m).intersects(rect) {
                hits.insert(id)
            }
        }
        return hits
    }

    private func createBranchGroup(for id: RowID) {
        let group = MindMapGroup(
            nodeIDs: [id],
            includeSubtrees: true,
            title: "重点分支",
            color: .blue
        )
        store.upsertGroup(group)
        editingGroup = group
    }

    // MARK: Note Sheet

    private func beginNoteEditing(_ id: RowID) {
        noteEditText = store.tree[id]?.note ?? ""
        noteEditingID = id
    }

    private var noteEditorSheet: some View {
        NavigationStack {
            Form {
                if let id = noteEditingID, let node = store.tree[id] {
                    Section("主题正文") {
                        Text(ClozeRenderer.plainText(node.content).isEmpty ? "（未命名主题）" : ClozeRenderer.plainText(node.content))
                            .foregroundStyle(.secondary)
                    }
                }
                Section("节点备注（将在导图展开节点及闪卡中与正文区分展示）") {
                    TextField("输入补充说明、例句或记忆助记…", text: $noteEditText, axis: .vertical)
                        .lineLimit(4...12)
                }
                if !noteEditText.isEmpty {
                    Section {
                        Button("清空备注", role: .destructive) {
                            noteEditText = ""
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("节点备注")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { noteEditingID = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if let id = noteEditingID {
                            store.setNote(id, noteEditText)
                        }
                        noteEditingID = nil
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 280)
        #endif
    }

    // MARK: Export

    private func exportPNG(layout: MindMapLayout.Result) {
        let exportCanvas = MindMapCanvas(
            tree: store.tree,
            root: store.hoisted,
            rootTitle: rootTitle,
            structure: store.mapStructure,
            theme: store.mapTheme,
            edgeStyle: store.mapEdge,
            relations: store.mapRelations,
            groups: store.mapGroups,
            mastery: store.mastery,
            heatmap: store.heatmap,
            showGrid: false,
            precomputedLayout: layout
        )
        let renderer = ImageRenderer(content: exportCanvas)
        renderer.scale = 2
        #if os(macOS)
        let data = renderer.nsImage.flatMap { image -> Data? in
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .png, properties: [:])
        }
        #else
        let data = renderer.uiImage?.pngData()
        #endif
        guard let data else { return }
        exportDocument = PNGDocument(data: data)
        isExporting = true
    }

    private var legend: some View {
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
        .appleGlassBar(cornerRadius: 16)
    }

    // MARK: Selection & Editing

    private func handleNodeTap(_ id: RowID?) {
        // Complete arrow creation if currently picking target node
        if let source = arrowSourceID {
            arrowSourceID = nil
            if let target = id, target != source {
                let rel = MindMapRelation(fromNodeID: source, toNodeID: target, label: "关联", color: .orange)
                store.upsertRelation(rel)
                editingRelation = rel
            }
            return
        }
        if editing != nil && editing != id {
            editing = nil
        }
        selected = id
        focused = true
        if let id {
            store.focusedNodeID = id
            if store.viewMode == .split { store.focus(id) }
        }
    }

    private func beginEditing(_ id: RowID?) {
        guard let id, store.tree[id] != nil else { return }
        arrowSourceID = nil
        isBoxSelecting = false
        selected = id
        store.focusedNodeID = id
        editing = id
    }

    private func commitEdit(_ id: RowID, _ newText: String) {
        store.setContent(id, newText)
        if editing == id {
            editing = nil
        }
        focused = true
    }

    private func handleKey(_ press: KeyPress, layout: MindMapLayout.Result) -> KeyPress.Result {
        if editing != nil {
            if press.key == .escape {
                editing = nil
                focused = true
                return .handled
            }
            return .ignored
        }
        if press.key == .escape, (arrowSourceID != nil || isBoxSelecting) {
            arrowSourceID = nil
            isBoxSelecting = false
            marqueeStart = nil
            marqueeCurrent = nil
            return .handled
        }
        let target = selected
        let command = press.modifiers.contains(.command)
        switch press.key {
        case .tab:
            store.insertChild(of: target ?? store.hoisted)
            return .handled
        case .return:
            if command, let t = target { store.toggleDone(ids: [t]); return .handled }
            if press.modifiers.contains(.shift), let t = target { beginNoteEditing(t); return .handled }
            if let t = target { store.insertSibling(after: t) } else { store.insertChild(of: store.hoisted) }
            return .handled
        case .space:
            beginEditing(target)
            return .handled
        case .delete, .deleteForward:
            if let t = target {
                let parent = store.tree.parent(of: t)
                store.delete(t)
                selected = parent
                store.focusedNodeID = parent
            }
            return .handled
        case .leftArrow:
            if let t = target { selected = horizontalNeighbour(of: t, towardsRight: false, layout: layout) }
            return .handled
        case .rightArrow:
            if let t = target { selected = horizontalNeighbour(of: t, towardsRight: true, layout: layout) }
            else { selected = store.tree.children(of: store.hoisted).first }
            return .handled
        case .upArrow:
            if let t = target { selected = store.tree.previousSibling(of: t) ?? t }
            return .handled
        case .downArrow:
            if let t = target { selected = store.tree.nextSibling(of: t) ?? t }
            return .handled
        case .escape:
            selected = nil
            return .handled
        default:
            break
        }
        if command, press.characters.lowercased() == "k", let t = target {
            store.toggleBranchCard(t)
            return .handled
        }
        if command, press.characters == ".", let t = target {
            store.toggleCollapsed(t)
            return .handled
        }
        return .ignored
    }

    private func horizontalNeighbour(of id: RowID, towardsRight: Bool, layout: MindMapLayout.Result) -> RowID {
        let direction = layout.frames[id]?.direction ?? .right
        let towardsChildren = direction == .left ? !towardsRight : towardsRight
        if towardsChildren {
            if store.tree[id]?.isCollapsed == true { return id }
            return store.tree.children(of: id).first ?? id
        }
        return store.tree.parent(of: id) ?? id
    }
}

// MARK: - XMind Relation & Group Editor Sheets

private struct RelationEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var relation: MindMapRelation
    let onSave: (MindMapRelation) -> Void
    let onDelete: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("箭头文字标注") {
                    TextField("例如：因果、引用、对比…", text: $relation.label)
                }
                Section("箭头颜色") {
                    HStack(spacing: 10) {
                        ForEach(NodeColor.allCases, id: \.self) { c in
                            Button {
                                relation.color = c
                            } label: {
                                Circle()
                                    .fill(c.color)
                                    .frame(width: 26, height: 26)
                                    .overlay {
                                        if relation.color == c {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("弧度方向") {
                    Slider(value: $relation.curvature, in: -0.55...0.55, step: 0.05)
                }
                Section {
                    Button("删除此箭头引用", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑箭头引用")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储") {
                        onSave(relation)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 300)
        #endif
    }
}

private struct GroupEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var group: MindMapGroup
    let onSave: (MindMapGroup) -> Void
    let onDelete: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("外框分组标题") {
                    TextField("例如：核心考点、第一阶段…", text: $group.title)
                }
                Section("外框颜色") {
                    HStack(spacing: 10) {
                        ForEach(NodeColor.allCases, id: \.self) { c in
                            Button {
                                group.color = c
                            } label: {
                                Circle()
                                    .fill(c.color)
                                    .frame(width: 26, height: 26)
                                    .overlay {
                                        if group.color == c {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Toggle("包含所选节点的全部下属子分支", isOn: $group.includeSubtrees)
                }
                Section {
                    Button("删除此外框标注", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑外框打组")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储") {
                        onSave(group)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 300)
        #endif
    }
}

/// PNG payload for `.fileExporter`.
struct PNGDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
