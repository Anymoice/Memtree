import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Node typography

/// Typography / padding of one mind-map node, derived from its depth, the
/// map structure and the node's own formatting.
struct MapNodeStyle: Hashable {
    var depth: Int
    var heading: Int = 0
    var textStyle: NodeTextStyle = []
    var underlineTopic = false
    var isDone = false
    var hasNote = false

    init(depth: Int, node: OutlineNode?, structure: MapStructure) {
        self.depth = depth
        heading = node?.heading ?? 0
        textStyle = node?.textStyle ?? []
        isDone = node?.isDone ?? false
        hasNote = node?.hasNote ?? false
        underlineTopic = depth >= 2 && structure.usesUnderlineTopics
    }

    var fontSize: CGFloat {
        let base: CGFloat = switch depth {
        case 0: 19
        case 1: 15
        default: 13.5
        }
        return base + NodeHeading.sizeBoost(heading)
    }

    var isBold: Bool { depth == 0 || textStyle.contains(.bold) }
    var isSemibold: Bool { depth == 1 || heading > 0 }

    var font: Font {
        var f = Font.system(size: fontSize, weight: isBold ? .bold : isSemibold ? .semibold : .regular)
        if textStyle.contains(.italic) { f = f.italic() }
        return f
    }

    var platformFont: PlatformFont {
        let weight: PlatformFont.Weight = isBold ? .bold : isSemibold ? .semibold : .regular
        return PlatformFont.systemFont(ofSize: fontSize, weight: weight)
    }

    var padding: CGSize {
        if depth == 0 { return CGSize(width: 20, height: 12) }
        if depth == 1 { return CGSize(width: 14, height: 8) }
        if underlineTopic { return CGSize(width: 6, height: 5) }
        return CGSize(width: 10, height: 6)
    }

    var cornerRadius: CGFloat {
        switch depth {
        case 0: 16
        case 1: 11
        default: 8
        }
    }

    /// Width of the done check and note glyph next to the label.
    var accessoryWidth: CGFloat { (isDone ? 19 : 0) + (hasNote ? 17 : 0) }
}

/// Measures node labels with the platform text system (cached).
@MainActor
final class MindMapMeasurer {
    static let shared = MindMapMeasurer()
    private var cache: [String: CGSize] = [:]
    let maxWidth: CGFloat = 240

    func size(_ text: String, style: MapNodeStyle) -> CGSize {
        let key = "\(style.fontSize)|\(style.isBold)|\(style.isSemibold)|\(style.accessoryWidth)|\(style.depth > 1 ? (style.underlineTopic ? 3 : 2) : style.depth)|\(text)"
        if let s = cache[key] { return s }
        let label = text.isEmpty ? " " : text
        let rect = NSAttributedString(string: label, attributes: [.font: style.platformFont])
            .boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let pad = style.padding
        let size = CGSize(
            width: ceil(min(rect.width, maxWidth)) + style.accessoryWidth + pad.width * 2 + 4,
            height: ceil(rect.height) + pad.height * 2
        )
        if cache.count > 6000 { cache.removeAll() }
        cache[key] = size
        return size
    }
}

// MARK: - Connectors

enum MindMapEdges {
    /// Where a connector leaves the parent and enters the child.
    static func anchors(parent a: CGRect, parentUnderline: Bool, child b: CGRect, childUnderline: Bool,
                        direction: MindMapLayout.Direction) -> (CGPoint, CGPoint) {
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

    /// Stroked connector path (all styles except `tapered`, and its fallback).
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

    /// Filled branch that narrows from `w0` at the parent to `w1` at the child.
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
            // Derivative for the normal.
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
        case 1: 2.6
        case 2: 1.9
        default: 1.4
        }
    }
}

// MARK: - Canvas

/// Static rendering of a laid-out mind map (connectors + nodes). Used by the
/// interactive view, the PNG export and the review context drawer.
struct MindMapCanvas: View {
    let tree: OutlineTree
    let root: RowID?
    let rootTitle: String
    var structure: MapStructure = .right
    var theme: MapTheme = .mist
    var edgeStyle: MapEdgeStyle = .curve
    var mastery: [RowID: MasteryLevel] = [:]
    var heatmap = false
    var selected: RowID?
    /// Nodes to emphasise (review context: the card node and its lineage).
    var highlight: Set<RowID> = []
    var editing: RowID?
    @Binding var editText: String
    var drawsBackground = true
    var onTap: (RowID?) -> Void = { _ in }
    var onDoubleTap: (RowID?) -> Void = { _ in }
    var onToggleCollapse: (RowID) -> Void = { _ in }
    var onCommitEdit: () -> Void = {}
    /// Drag & drop: (dragged node, new parent; nil = current root).
    var onDrop: ((RowID, RowID?) -> Void)?
    var contextMenu: ((RowID) -> AnyView)?

    static let margin: CGFloat = 48

    private var palette: MapPalette { theme.palette }

    private func depthOffset() -> Int { root.map { tree.ancestors(of: $0).count } ?? -1 }

    func style(for key: RowID?, depth: Int) -> MapNodeStyle {
        MapNodeStyle(depth: depth, node: key.flatMap { tree[$0] }, structure: structure)
    }

    var layout: MindMapLayout.Result {
        let measurer = MindMapMeasurer.shared
        let offset = depthOffset()
        let rootStyle = MapNodeStyle(depth: 0, node: root.flatMap { tree[$0] }, structure: structure)
        return MindMapLayout.layout(
            tree: tree, root: root,
            rootSize: measurer.size(rootTitle, style: rootStyle),
            config: MindMapLayout.Config(
                horizontalGap: structure == .tree ? 40 : 52,
                verticalGap: structure.usesUnderlineTopics ? 12 : 16,
                structure: structure,
                treeIndent: 34
            )
        ) { id in
            let depth = id == root ? 0 : tree.ancestors(of: id).count - offset
            return measurer.size(label(id), style: style(for: id, depth: depth))
        }
    }

    func label(_ id: RowID) -> String {
        guard let n = tree[id] else { return "" }
        let t = ClozeRenderer.plainText(n.content)
        return t.isEmpty ? " " : t
    }

    var body: some View {
        let result = layout
        let m = Self.margin
        let size = CGSize(width: result.bounds.width + m * 2, height: result.bounds.height + m * 2)
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in drawEdges(ctx, result: result, margin: m) }
                .frame(width: size.width, height: size.height)

            ForEach(result.order, id: \.self) { key in
                if let frame = result.frames[key] {
                    nodeView(key: key, frame: frame)
                        .frame(width: frame.rect.width, height: frame.rect.height)
                        .position(x: frame.rect.midX + m, y: frame.rect.midY + m)
                        .id(key.map { "n\($0)" } ?? "root")
                }
            }
            ForEach(result.order, id: \.self) { key in
                if let id = key, let frame = result.frames[key], frame.depth > 0 {
                    collapseToggle(id: id, frame: frame, margin: m)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background { if drawsBackground { palette.canvas } }
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }

    // MARK: Connectors

    private func isUnderline(_ frame: MindMapLayout.Frame) -> Bool {
        frame.depth >= 2 && structure.usesUnderlineTopics
    }

    private func drawEdges(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat) {
        for edge in result.edges {
            guard let a = result.frames[edge.from], let b = result.frames[edge.to] else { continue }
            let ra = a.rect.offsetBy(dx: m, dy: m), rb = b.rect.offsetBy(dx: m, dy: m)
            let (s, e) = MindMapEdges.anchors(parent: ra, parentUnderline: isUnderline(a),
                                              child: rb, childUnderline: isUnderline(b), direction: b.direction)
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
                ctx.stroke(path, with: .color(color.opacity(0.85)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            // Underline topics: the branch line continues under the child's label.
            if isUnderline(b) {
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
                    .strokeBorder(Color.accentColor.opacity(isSelected ? 1 : 0.6), lineWidth: 2)
                    .padding(-4)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let node, !isRoot || root != nil { cardBadge(node: node, level: level) }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onDoubleTap(id) }
        .onTapGesture { onTap(id) }
        .contextMenu {
            if let id, let menu = contextMenu { menu(id) }
        }
        .modifier(NodeDragDrop(id: id, label: id.map(label) ?? rootTitle, onDrop: onDrop))
    }

    @ViewBuilder
    private func nodeBackground(style: MapNodeStyle, isRoot: Bool, branch: Color, heat: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
        if isRoot {
            shape.fill(palette.rootFill)
                .shadow(color: .black.opacity(palette.isDark ? 0.4 : 0.14), radius: 8, y: 2)
        } else if style.depth == 1 {
            shape.fill((heat ?? branch).opacity(palette.topicFillOpacity + (heat != nil ? 0.08 : 0)))
                .overlay(shape.strokeBorder((heat ?? branch).opacity(0.9), lineWidth: 1.4))
                .background(shape.fill(palette.canvas))
        } else if style.underlineTopic {
            if let heat { shape.fill(heat.opacity(0.18)) } else { Color.clear }
        } else {
            shape.fill(heat.map { $0.opacity(0.2) } ?? palette.boxFill)
                .overlay(shape.strokeBorder((heat ?? branch).opacity(0.55), lineWidth: 1))
        }
    }

    @ViewBuilder
    private func content(id: RowID?, node: OutlineNode?, style: MapNodeStyle, isRoot: Bool) -> some View {
        if let id, editing == id {
            TextField("", text: $editText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(style.font)
                .foregroundStyle(palette.text)
                .onSubmit(onCommitEdit)
        } else {
            let textColor = node?.textColor?.color ?? (isRoot ? palette.rootText : palette.text)
            HStack(spacing: 4) {
                if style.isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.green)
                        .frame(width: 15)
                }
                Text(isRoot && root == nil ? rootTitle : (id.map(label) ?? rootTitle))
                    .font(style.font)
                    .underline(style.textStyle.contains(.underline))
                    .strikethrough(style.textStyle.contains(.strikethrough) || style.isDone)
                    .foregroundStyle(textColor)
                    .padding(.horizontal, node?.highlight == nil ? 0 : 2)
                    .background {
                        if let h = node?.highlight { RoundedRectangle(cornerRadius: 4).fill(h.highlightColor) }
                    }
                    .opacity(style.isDone ? 0.55 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                if style.hasNote {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isRoot ? palette.rootText.opacity(0.7) : palette.secondaryText)
                        .frame(width: 13)
                }
            }
        }
    }

    /// Card marker: a branch / Q&A card shows a "卡" tag on the node's corner;
    /// clozes show a small dashed marker.
    @ViewBuilder
    private func cardBadge(node: OutlineNode, level: MasteryLevel) -> some View {
        let tint: Color = heatmap && level != .noCards ? level.color : Color(hex: 0xF26B3A)
        if node.qaCardMode != .none {
            HStack(spacing: 2) {
                Image(systemName: node.isBranchCard ? "rectangle.stack.fill" : "rectangle.fill.on.rectangle.fill")
                Text("卡")
            }
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint))
            .overlay(Capsule().strokeBorder(palette.canvas, lineWidth: 1.5))
            .offset(x: 10, y: -9)
            .help(node.isBranchCard ? "分支卡：本节点 + 整个分支" : "问答卡：答案为备注")
        } else if ClozeParser.containsCloze(node.content) {
            Image(systemName: "rectangle.dashed")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(heatmap && level != .noCards ? level.color : Theme.clozeOrange)
                .padding(2)
                .background(Circle().fill(palette.canvas))
                .offset(x: 7, y: -7)
        }
    }

    @ViewBuilder
    private func collapseToggle(id: RowID, frame: MindMapLayout.Frame, margin m: CGFloat) -> some View {
        let hasKids = tree.hasChildren(id)
        if hasKids && (frame.hasHiddenChildren || id == selected) {
            let r = frame.rect.offsetBy(dx: m, dy: m)
            let anchorY = isUnderline(frame) ? r.maxY : r.midY
            let point: CGPoint = switch frame.direction {
            case .right: CGPoint(x: r.maxX + 10, y: anchorY)
            case .left: CGPoint(x: r.minX - 10, y: anchorY)
            case .down: CGPoint(x: r.midX, y: r.maxY + 10)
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
                        RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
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

// MARK: - Interactive view

/// Interactive mind map for a document: zoom / pan, keyboard editing, styles,
/// structures / themes / connectors, card making, heat map and PNG export.
struct MindMapView: View {
    @Bindable var store: DocumentStore
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var selected: RowID?
    @State private var editing: RowID?
    @State private var editText = ""
    @State private var exportDocument: PNGDocument?
    @State private var isExporting = false
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    let natural = canvasSize
                    canvas(interactive: true)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: natural.width * scale, height: natural.height * scale, alignment: .topLeading)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .center)
                }
                .background(store.mapTheme.palette.canvas)
                .gesture(
                    MagnifyGesture()
                        .onChanged { scale = clamp(baseScale * $0.magnification) }
                        .onEnded { _ in baseScale = scale }
                )
                .overlay(alignment: .top) { MindMapToolbar(store: store, selected: selected, onExport: exportPNG) }
                .overlay(alignment: .bottomTrailing) { zoomControls(proxy: proxy, viewport: geo.size) }
                .overlay(alignment: .bottomLeading) { if store.heatmap { legend } }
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
                .onAppear {
                    DispatchQueue.main.async { proxy.scrollTo("root", anchor: store.mapStructure == .balanced ? .center : .leading) }
                }
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down, action: handleKey)
        .onAppear { focused = true }
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .png,
                      defaultFilename: "\(rootTitle).png") { result in
            if case .failure(let error) = result { store.reportError(error) }
        }
    }

    private func canvas(interactive: Bool) -> MindMapCanvas {
        MindMapCanvas(
            tree: store.tree, root: store.hoisted, rootTitle: rootTitle,
            structure: store.mapStructure, theme: store.mapTheme, edgeStyle: store.mapEdge,
            mastery: store.mastery, heatmap: store.heatmap,
            selected: interactive ? selected : nil, editing: interactive ? editing : nil, editText: $editText,
            onTap: select, onDoubleTap: beginEditing,
            onToggleCollapse: { store.toggleCollapsed($0) },
            onCommitEdit: commitEdit,
            onDrop: interactive ? { store.reparent($0, under: $1) } : nil,
            contextMenu: interactive ? { id in AnyView(NodeContextMenu(store: store, nodeID: id)) } : nil
        )
    }

    private var rootTitle: String {
        if let h = store.hoisted, let n = store.tree[h] {
            let t = ClozeRenderer.plainText(n.content)
            return t.isEmpty ? "未命名" : t
        }
        return store.title.isEmpty ? "未命名文档" : store.title
    }

    private var canvasSize: CGSize {
        let b = canvas(interactive: false).layout.bounds
        return CGSize(width: b.width + MindMapCanvas.margin * 2, height: b.height + MindMapCanvas.margin * 2)
    }

    private func clamp(_ s: CGFloat) -> CGFloat { min(max(s, 0.2), 3) }

    // MARK: Export

    private func exportPNG() {
        let renderer = ImageRenderer(content: canvas(interactive: false))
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

    // MARK: Controls

    private func zoomControls(proxy: ScrollViewProxy, viewport: CGSize) -> some View {
        VStack(spacing: 2) {
            Button { zoom(1.2) } label: { Image(systemName: "plus").frame(width: 28, height: 26) }
                .keyboardShortcut("=", modifiers: .command)
                .help("放大 (⌘=)")
            Text("\(Int(scale * 100))%")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            Button { zoom(1 / 1.2) } label: { Image(systemName: "minus").frame(width: 28, height: 26) }
                .keyboardShortcut("-", modifiers: .command)
                .help("缩小 (⌘-)")
            Divider().frame(width: 20)
            Button {
                let s = canvasSize
                scale = clamp(min(viewport.width / s.width, viewport.height / s.height, 1.2))
                baseScale = scale
            } label: { Image(systemName: "arrow.down.left.and.arrow.up.right").frame(width: 28, height: 26) }
                .help("适应窗口")
            Button {
                withAnimation { proxy.scrollTo("root", anchor: .center) }
            } label: { Image(systemName: "dot.circle.viewfinder").frame(width: 28, height: 26) }
                .help("回到中心主题")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 6)
        .padding(.horizontal, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(14)
    }

    private func zoom(_ factor: CGFloat) {
        withAnimation(.easeOut(duration: 0.15)) { scale = clamp(scale * factor) }
        baseScale = scale
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach([MasteryLevel.fresh, .learning, .weak, .mastered], id: \.self) { level in
                HStack(spacing: 4) {
                    Circle().fill(level.color).frame(width: 8, height: 8)
                    Text(level.label).font(.caption2)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(14)
    }

    // MARK: Selection & editing

    private func select(_ id: RowID?) {
        if editing != nil { commitEdit() }
        selected = id
        focused = true
        if let id {
            store.focusedNodeID = id
            if store.viewMode == .split { store.focus(id) }
        }
    }

    private func beginEditing(_ id: RowID?) {
        guard let id, let node = store.tree[id] else { return }
        selected = id
        store.focusedNodeID = id
        editText = node.content
        editing = id
    }

    private func commitEdit() {
        guard let id = editing else { return }
        store.setContent(id, editText)
        editing = nil
        focused = true
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        if editing != nil {
            if press.key == .escape { editing = nil; return .handled }
            if press.key == .tab, let id = editing { commitEdit(); store.insertChild(of: id); return .handled }
            return .ignored
        }
        let target = selected
        let command = press.modifiers.contains(.command)
        switch press.key {
        case .tab:
            store.insertChild(of: target ?? store.hoisted)
            return .handled
        case .return:
            if command, let t = target { store.toggleDone(ids: [t]); return .handled }
            if let t = target { store.insertSibling(after: t) } else { store.insertChild(of: store.hoisted) }
            return .handled
        case .space:
            beginEditing(target); return .handled
        case .delete, .deleteForward:
            if let t = target {
                let parent = store.tree.parent(of: t)
                store.delete(t)
                selected = parent
            }
            return .handled
        case .leftArrow:
            if let t = target { selected = horizontalNeighbour(of: t, towardsRight: false) }
            return .handled
        case .rightArrow:
            if let t = target { selected = horizontalNeighbour(of: t, towardsRight: true) }
            else { selected = store.tree.children(of: store.hoisted).first }
            return .handled
        case .upArrow:
            if let t = target { selected = store.tree.previousSibling(of: t) ?? t }
            return .handled
        case .downArrow:
            if let t = target { selected = store.tree.nextSibling(of: t) ?? t }
            return .handled
        case .escape:
            selected = nil; return .handled
        default:
            break
        }
        if command, press.characters.lowercased() == "k", let t = target {
            store.toggleBranchCard(t); return .handled
        }
        if command, press.characters == ".", let t = target {
            store.toggleCollapsed(t); return .handled
        }
        return .ignored
    }

    /// Arrow keys follow the visual direction: on the left side of a balanced
    /// map, ← goes to children and → to the parent.
    private func horizontalNeighbour(of id: RowID, towardsRight: Bool) -> RowID {
        let layout = canvas(interactive: false).layout
        let direction = layout.frames[id]?.direction ?? .right
        let towardsChildren = direction == .left ? !towardsRight : towardsRight
        if towardsChildren {
            if store.tree[id]?.isCollapsed == true { return id }
            return store.tree.children(of: id).first ?? id
        }
        return store.tree.parent(of: id) ?? id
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
