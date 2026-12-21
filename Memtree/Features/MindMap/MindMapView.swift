import MindAnkiCore
import SwiftUI

/// Measures node labels with the platform text system (cached per text).
@MainActor
final class MindMapMeasurer {
    static let shared = MindMapMeasurer()
    private var cache: [String: CGSize] = [:]
    let maxWidth: CGFloat = 230

    func size(_ text: String, depth: Int) -> CGSize {
        let key = "\(depth > 1 ? 2 : depth)|\(text)"
        if let s = cache[key] { return s }
        let font = Self.font(depth: depth)
        let label = text.isEmpty ? " " : text
        let rect = NSAttributedString(string: label, attributes: [.font: font])
            .boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let padding = Self.padding(depth: depth)
        let size = CGSize(width: ceil(min(rect.width, maxWidth)) + padding.width * 2 + 2,
                          height: ceil(rect.height) + padding.height * 2)
        if cache.count > 5000 { cache.removeAll() }
        cache[key] = size
        return size
    }

    static func font(depth: Int) -> PlatformFont {
        switch depth {
        case 0: .systemFont(ofSize: 17, weight: .bold)
        case 1: .systemFont(ofSize: 14.5, weight: .semibold)
        default: .systemFont(ofSize: 13.5)
        }
    }

    static func swiftUIFont(depth: Int) -> Font {
        switch depth {
        case 0: .system(size: 17, weight: .bold)
        case 1: .system(size: 14.5, weight: .semibold)
        default: .system(size: 13.5)
        }
    }

    static func padding(depth: Int) -> CGSize {
        switch depth {
        case 0: CGSize(width: 16, height: 11)
        case 1: CGSize(width: 12, height: 8)
        default: CGSize(width: 9, height: 6)
        }
    }
}

/// Static rendering of a laid-out mind map (edges + nodes). Used by the full
/// interactive view and by the review context drawer.
struct MindMapCanvas: View {
    let tree: OutlineTree
    let root: RowID?
    let rootTitle: String
    var mastery: [RowID: MasteryLevel] = [:]
    var heatmap = false
    var selected: RowID?
    /// Nodes to emphasise (review context: the card node and its lineage).
    var highlight: Set<RowID> = []
    var editing: RowID?
    @Binding var editText: String
    var onTap: (RowID?) -> Void = { _ in }
    var onDoubleTap: (RowID?) -> Void = { _ in }
    var onToggleCollapse: (RowID) -> Void = { _ in }
    var onCommitEdit: () -> Void = {}
    var contextMenu: ((RowID) -> AnyView)?

    static let margin: CGFloat = 40

    var layout: MindMapLayout.Result {
        let measurer = MindMapMeasurer.shared
        var depthCache: [RowID: Int] = [:]
        let rootDepthOffset = root.map { tree.ancestors(of: $0).count } ?? -1
        return MindMapLayout.layout(
            tree: tree, root: root,
            rootSize: measurer.size(rootTitle, depth: 0)
        ) { id in
            let depth: Int
            if let d = depthCache[id] { depth = d } else {
                depth = tree.ancestors(of: id).count - rootDepthOffset
                depthCache[id] = depth
            }
            return measurer.size(label(id), depth: depth)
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
            Canvas { ctx, _ in
                for edge in result.edges {
                    guard let a = result.frames[edge.from], let b = result.frames[edge.to] else { continue }
                    let start = CGPoint(x: a.rect.maxX + m, y: a.rect.midY + m)
                    let end = CGPoint(x: b.rect.minX + m, y: b.rect.midY + m)
                    var path = Path()
                    path.move(to: start)
                    let dx = (end.x - start.x) * 0.5
                    path.addCurve(to: end, control1: CGPoint(x: start.x + dx, y: start.y), control2: CGPoint(x: end.x - dx, y: end.y))
                    let emphasised = edge.to.map { highlight.contains($0) } ?? false
                    ctx.stroke(path, with: .color(emphasised ? Color.accentColor.opacity(0.8) : Color.secondary.opacity(0.35)),
                               lineWidth: emphasised ? 2.2 : 1.4)
                }
            }
            .frame(width: size.width, height: size.height)

            ForEach(result.order, id: \.self) { key in
                if let frame = result.frames[key] {
                    node(key: key, frame: frame)
                        .frame(width: frame.rect.width, height: frame.rect.height)
                        .position(x: frame.rect.midX + m, y: frame.rect.midY + m)
                        .id(key.map { "n\($0)" } ?? "root")
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    @ViewBuilder
    private func node(key: RowID?, frame: MindMapLayout.Frame) -> some View {
        let isRoot = frame.depth == 0
        let id = key
        let level = id.flatMap { mastery[$0] } ?? MasteryLevel.noCards
        let isSelected = id == selected
        let isHighlighted = id.map { highlight.contains($0) } ?? false
        let fill: Color = {
            if isRoot { return .accentColor }
            if heatmap && level != .noCards { return level.color.opacity(0.22) }
            return frame.depth == 1 ? Color.accentColor.opacity(0.10) : Theme.cardBackground
        }()
        let stroke: Color = {
            if isSelected || isHighlighted { return .accentColor }
            if heatmap && level != .noCards { return level.color.opacity(0.9) }
            return Color.secondary.opacity(frame.depth == 1 ? 0.0 : 0.25)
        }()
        let pad = MindMapMeasurer.padding(depth: frame.depth)

        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: isRoot ? 12 : 9, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: isRoot ? 12 : 9, style: .continuous)
                        .strokeBorder(stroke, lineWidth: isSelected || isHighlighted ? 2 : 1)
                )
                .shadow(color: .black.opacity(isRoot ? 0.15 : 0.04), radius: isRoot ? 6 : 2, y: 1)

            Group {
                if let id, editing == id {
                    TextField("", text: $editText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .onSubmit(onCommitEdit)
                } else {
                    Text(isRoot ? rootTitle : label(id ?? 0))
                        .foregroundStyle(isRoot ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(MindMapMeasurer.swiftUIFont(depth: frame.depth))
            .padding(.horizontal, pad.width)
            .padding(.vertical, pad.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if let id, frame.hasHiddenChildren || (tree.hasChildren(id) && isSelected) {
                Button { onToggleCollapse(id) } label: {
                    Text(frame.hasHiddenChildren ? "\(tree.subtree(of: id).count - 1)" : "−")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Circle().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .offset(x: 9)
            }
            if let id, !isRoot, let cards = cardMarker(id) {
                Image(systemName: cards)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(heatmap ? level.color : Color.accentColor)
                    .padding(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onDoubleTap(id) }
        .onTapGesture { onTap(id) }
        .contextMenu {
            if let id, let menu = contextMenu { menu(id) }
        }
    }

    private func cardMarker(_ id: RowID) -> String? {
        guard let n = tree[id] else { return nil }
        if n.qaCardMode != .none { return "rectangle.on.rectangle" }
        if ClozeParser.containsCloze(n.content) { return "rectangle.dashed" }
        return nil
    }
}

/// Interactive mind map for a document: zoom / pan, keyboard editing, heat map,
/// branch review, and selection sync with the outline (split mode).
struct MindMapView: View {
    @Bindable var store: DocumentStore
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var selected: RowID?
    @State private var editing: RowID?
    @State private var editText = ""
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    let canvas = MindMapCanvas(
                        tree: store.tree, root: store.hoisted, rootTitle: rootTitle,
                        mastery: store.mastery, heatmap: store.heatmap,
                        selected: selected, editing: editing, editText: $editText,
                        onTap: select, onDoubleTap: beginEditing,
                        onToggleCollapse: { store.toggleCollapsed($0) },
                        onCommitEdit: commitEdit,
                        contextMenu: { id in AnyView(NodeContextMenu(store: store, nodeID: id)) }
                    )
                    let natural = canvasSize
                    canvas
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: natural.width * scale, height: natural.height * scale, alignment: .topLeading)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .center)
                }
                .background(Theme.groupedBackground)
                .gesture(
                    MagnifyGesture()
                        .onChanged { scale = clamp(baseScale * $0.magnification) }
                        .onEnded { _ in baseScale = scale }
                )
                .overlay(alignment: .bottomTrailing) { controls(proxy: proxy, viewport: geo.size) }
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
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down, action: handleKey)
        .onAppear { focused = true }
    }

    private var rootTitle: String {
        if let h = store.hoisted, let n = store.tree[h] {
            let t = ClozeRenderer.plainText(n.content)
            return t.isEmpty ? "未命名" : t
        }
        return store.title.isEmpty ? "未命名文档" : store.title
    }

    private var canvasSize: CGSize {
        let canvas = MindMapCanvas(tree: store.tree, root: store.hoisted, rootTitle: rootTitle, editText: .constant(""))
        let b = canvas.layout.bounds
        return CGSize(width: b.width + MindMapCanvas.margin * 2, height: b.height + MindMapCanvas.margin * 2)
    }

    private func clamp(_ s: CGFloat) -> CGFloat { min(max(s, 0.25), 3) }

    // MARK: Controls

    private func controls(proxy: ScrollViewProxy, viewport: CGSize) -> some View {
        HStack(spacing: 2) {
            Button { zoom(1 / 1.2) } label: { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command)
            Text("\(Int(scale * 100))%").font(.caption.monospacedDigit()).frame(width: 44)
            Button { zoom(1.2) } label: { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("=", modifiers: .command)
            Divider().frame(height: 16)
            Button {
                let s = canvasSize
                scale = clamp(min(viewport.width / s.width, viewport.height / s.height, 1.2))
                baseScale = scale
            } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                .help("适应窗口")
            Button {
                withAnimation { proxy.scrollTo("root", anchor: .leading) }
            } label: { Image(systemName: "scope") }
                .help("居中根节点")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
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
        guard let id, let node = store.tree[id] else {
            if id == nil, store.hoisted == nil { return }
            return
        }
        selected = id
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
        switch press.key {
        case .tab:
            store.insertChild(of: target ?? store.hoisted)
            return .handled
        case .return:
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
            if let t = target { selected = store.tree.parent(of: t) ?? t }
            return .handled
        case .rightArrow:
            if let t = target { selected = store.tree.children(of: t).first ?? t }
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
        if press.modifiers.contains(.command), press.characters.lowercased() == "k", let t = target {
            store.toggleQA(t); return .handled
        }
        if press.modifiers.contains(.command), press.characters == ".", let t = target {
            store.toggleCollapsed(t); return .handled
        }
        return .ignored
    }
}
