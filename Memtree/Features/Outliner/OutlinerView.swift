import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Outliner: infinite nesting, hoist/zoom with breadcrumbs, full keyboard
/// control (via `OutlineTextEditor`), node formatting, card badges and heat colours.
struct OutlinerView: View {
    @Bindable var store: DocumentStore

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.bottom, 10)
                    ForEach(store.visibleRows) { row in
                        OutlineRowView(store: store, row: row)
                            .id(row.id)
                    }
                    addRowButton
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 18)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.focusRequest) { _, req in
                guard let req else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(req.nodeID) }
            }
        }
        .background(Theme.windowBackground)
    }

    private var horizontalPadding: CGFloat {
        #if os(macOS)
        36
        #else
        16
        #endif
    }

    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.hoisted != nil {
                BreadcrumbBar(store: store)
            }
            if let hoisted = store.hoisted, let node = store.tree[hoisted] {
                OutlineTextEditor(
                    nodeID: hoisted, text: node.content, isTitle: true, placeholder: "未命名",
                    focusRequest: store.focusRequest,
                    callbacks: OutlineEditorCallbacks(
                        onChange: { text, isPaste, hadIME in store.setContent(hoisted, text, isPaste: isPaste, hadIME: hadIME) },
                        onReturn: { _, _ in
                            if let first = store.tree.children(of: hoisted).first { store.focus(first, caret: .start) }
                            else { store.insertChild(of: hoisted) }
                        },
                        onArrowDown: { if let first = store.tree.children(of: hoisted).first { store.focus(first, caret: .start) } }
                    )
                )
            } else {
                OutlineTextEditor(
                    nodeID: -1, text: store.title, isTitle: true, placeholder: "文档标题",
                    focusRequest: store.focusRequest,
                    callbacks: OutlineEditorCallbacks(
                        onChange: { text, isPaste, hadIME in store.rename(text, isPaste: isPaste, hadIME: hadIME) },
                        onReturn: { _, _ in
                            if let first = store.tree.roots.first { store.focus(first, caret: .start) }
                            else { store.appendTopLevel() }
                        },
                        onArrowDown: { if let first = store.tree.roots.first { store.focus(first, caret: .start) } }
                    )
                )
            }
        }
    }

    private var addRowButton: some View {
        Button {
            if let last = store.visibleRows.last(where: { $0.depth == 0 })?.id {
                store.insertSibling(after: last)
            } else {
                store.appendTopLevel()
            }
        } label: {
            Label("添加节点", systemImage: "plus")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 10)
                .padding(.leading, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Clickable path of the hoisted node.
struct BreadcrumbBar: View {
    @Bindable var store: DocumentStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button { store.hoist(nil) } label: {
                    Label(store.title, systemImage: "house").labelStyle(.titleAndIcon)
                }
                ForEach(store.breadcrumb.dropLast(), id: \.id) { crumb in
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    Button(crumb.title) { store.hoist(crumb.id) }
                }
            }
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

/// One outline row: indent guides, collapse chevron, bullet (hoist), editors, badges.
struct OutlineRowView: View {
    @Bindable var store: DocumentStore
    let row: OutlineTree.Row
    @State private var isHovering = false
    @State private var isDropTarget = false

    private var id: RowID { row.id }
    private var node: OutlineNode? { store.tree[id] }
    private let indentWidth: CGFloat = 22

    var body: some View {
        if let node {
            HStack(alignment: .top, spacing: 0) {
                indentGuides
                chevron
                bullet(node)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 6) {
                        if !node.markerList.isEmpty {
                            HStack(spacing: 3) {
                                ForEach(node.markerList) { m in
                                    NodeMarkerBadgeView(marker: m, size: 15)
                                }
                            }
                            .padding(.top, 4)
                        }
                        if let prefix = store.tree.numberPrefix(for: id), !prefix.isEmpty {
                            Text(prefix)
                                .font(.callout.weight(.bold).monospacedDigit())
                                .foregroundStyle(store.mapTheme.palette.rootFill)
                                .padding(.top, 2)
                        }
                        OutlineTextEditor(
                            nodeID: id, text: node.content, placeholder: "",
                            appearance: NodeAppearance(node: node),
                            focusRequest: store.focusRequest, callbacks: contentCallbacks
                        )
                        .padding(.top, node.heading > 0 ? 2 : 0)
                        badges(node)
                    }
                    if node.hasNote || store.expandedNotes.contains(id) {
                        OutlineTextEditor(
                            nodeID: id, text: node.note ?? "", isNote: true, placeholder: "备注（问答卡的答案）",
                            focusRequest: store.focusRequest, callbacks: noteCallbacks
                        )
                    }
                }
                .padding(.vertical, 3)
            }
            .padding(.trailing, 4)
            .background(rowBackground)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .contextMenu { NodeContextMenu(store: store, nodeID: id) }
            .draggable(DraggedNode(id: id)) {
                Text(ClozeRenderer.plainText(node.content).isEmpty ? "节点" : ClozeRenderer.plainText(node.content))
                    .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
            .dropDestination(for: DraggedNode.self) { items, _ in
                guard let dragged = items.first, dragged.id != id else { return false }
                store.move(dragged.id, to: .after(id))
                return true
            } isTargeted: { isDropTarget = $0 }
        }
    }

    private var rowBackground: some View {
        let accent = store.mapTheme.palette.rootFill
        return RoundedRectangle(cornerRadius: 6)
            .fill(store.focusedNodeID == id ? accent.opacity(0.08) : .clear)
            .overlay(alignment: .bottom) {
                if isDropTarget { Rectangle().fill(accent).frame(height: 2) }
            }
    }

    private var indentGuides: some View {
        HStack(spacing: 0) {
            ForEach(0..<row.depth, id: \.self) { _ in
                Rectangle()
                    .fill(Color.secondary.opacity(0.15))
                    .frame(width: 1)
                    .padding(.leading, indentWidth / 2 + 6)
                    .padding(.trailing, indentWidth / 2 - 7)
            }
        }
    }

    private var chevron: some View {
        Button { store.toggleCollapsed(id) } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(row.isCollapsed ? 0 : 90))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(row.hasChildren ? (chevronAlwaysVisible || isHovering || row.isCollapsed ? 1 : 0) : 0)
        .disabled(!row.hasChildren)
        .animation(.easeOut(duration: 0.12), value: row.isCollapsed)
    }

    private var chevronAlwaysVisible: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// Bullets take the colour of their top-level branch in the mind map theme,
    /// so the outline and the map read as one structure.
    private var branchTint: Color {
        let lineage = store.tree.ancestors(of: id) + [id]
        let top: RowID? = if let h = store.hoisted, let i = lineage.firstIndex(of: h) {
            i + 1 < lineage.count ? lineage[i + 1] : nil
        } else {
            lineage.first
        }
        guard let top, let index = store.tree.children(of: store.tree.parent(of: top)).firstIndex(of: top) else {
            return .primary.opacity(0.75)
        }
        return store.mapTheme.palette.branchColor(index)
    }

    private func bullet(_ node: OutlineNode) -> some View {
        let heat = store.heatmap ? (store.mastery[id] ?? MasteryLevel.noCards) : nil
        let color: Color = heat.map { $0 == .noCards ? .secondary.opacity(0.6) : $0.color } ?? branchTint
        let big = heat != nil && heat != MasteryLevel.noCards
        return Button { store.hoist(id) } label: {
            ZStack {
                if node.isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                } else {
                    if row.hasChildren && row.isCollapsed {
                        Circle().strokeBorder(color.opacity(0.55), lineWidth: 1.5).frame(width: 15, height: 15)
                    }
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color)
                        .frame(width: big ? 8 : 6, height: big ? 8 : 6)
                        .rotationEffect(.degrees(45))
                }
            }
            .frame(width: 20, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("聚焦此节点")
    }

    @ViewBuilder
    private func badges(_ node: OutlineNode) -> some View {
        let cards = store.cards(for: id)
        if !cards.isEmpty {
            let level = store.mastery[id] ?? MasteryLevel.noCards
            let tint: Color = store.heatmap ? level.color : store.mapTheme.palette.rootFill
            HStack(spacing: 4) {
                if node.qaCardMode != .none {
                    Pill(text: node.isBranchCard ? "分支卡" : "问答卡", systemImage: node.isBranchCard ? "rectangle.stack.fill" : "rectangle.on.rectangle", tint: tint)
                }
                let clozes = cards.filter { $0.cardType == .cloze }.count
                if clozes > 0 {
                    Pill(text: "挖空\(clozes > 1 ? "×\(clozes)" : "")", systemImage: "rectangle.dashed", tint: store.heatmap ? tint : Theme.clozeOrange)
                }
            }
            .padding(.top, 4)
            .fixedSize()
        }
    }

    // MARK: Callbacks

    private var contentCallbacks: OutlineEditorCallbacks {
        let store = store, id = id
        return OutlineEditorCallbacks(
            onChange: { text, isPaste, hadIME in store.setContent(id, text, isPaste: isPaste, hadIME: hadIME) },
            onReturn: { head, tail in store.split(id, head: head, tail: tail) },
            onToggleNote: { store.toggleNote(id) },
            onIndent: { store.indent(id, caret: $0) },
            onOutdent: { store.outdent(id, caret: $0) },
            onBackspaceAtStart: { isEmpty in
                if isEmpty { store.deleteIfEmpty(id) } else { store.mergeWithPrevious(id) }
            },
            onArrowUp: {
                if let p = store.tree.visiblePredecessor(of: id, hoisted: store.hoisted) { store.focus(p, caret: .end) }
                else { store.focus(store.hoisted ?? -1, caret: .end) }
            },
            onArrowDown: {
                if let n = store.tree.visibleSuccessor(of: id, hoisted: store.hoisted) { store.focus(n, caret: .start) }
            },
            onMove: { dir, caret in store.move(id, dir, caret: caret) },
            onToggleQA: { store.toggleQA(id) },
            onCloze: { text, range, same in store.wrapCloze(id, text: text, selection: range, sameCard: same) },
            onToggleCollapse: { store.toggleCollapsed(id) },
            onHoist: { store.hoist(id) },
            onFocusChange: { focused in if focused { store.focusedNodeID = id } }
        )
    }

    private var noteCallbacks: OutlineEditorCallbacks {
        let store = store, id = id
        return OutlineEditorCallbacks(
            onChange: { text, isPaste, hadIME in store.setNote(id, text, isPaste: isPaste, hadIME: hadIME) },
            onToggleNote: { store.toggleNote(id) },
            onBackspaceAtStart: { isEmpty in
                if isEmpty {
                    store.expandedNotes.remove(id)
                    store.focus(id, caret: .end)
                }
            },
            onArrowUp: { store.focus(id, caret: .end) },
            onArrowDown: {
                if let n = store.tree.visibleSuccessor(of: id, hoisted: store.hoisted) { store.focus(n, caret: .start) }
            },
            onFocusChange: { focused in if focused { store.focusedNodeID = id } },
            onEscape: { store.toggleNote(id) }
        )
    }
}

/// Drag payload for reordering nodes.
struct DraggedNode: Codable, Transferable {
    var id: RowID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data)
    }
}

/// Shared context menu for outline rows and mind-map nodes.
struct NodeContextMenu: View {
    let store: DocumentStore
    let nodeID: RowID

    var body: some View {
        let node = store.tree[nodeID]
        let cardCount = store.cardCount(inSubtreeOf: nodeID)
        Button { store.reviewBranch(nodeID) } label: {
            Label("复习此分支下的所有卡片（\(cardCount)）", systemImage: "play.rectangle")
        }
        .disabled(cardCount == 0)
        Button { store.reviewBranch(nodeID, updatesSchedule: false) } label: {
            Label("突击预览（不影响排期）", systemImage: "bolt")
        }
        .disabled(cardCount == 0)
        Divider()
        Button { store.toggleBranchCard(nodeID) } label: {
            if node?.qaCardMode == QACardMode.none {
                Label(store.tree.hasChildren(nodeID) ? "制卡（本节点及整个分支）" : "制卡（答案为备注）", systemImage: "rectangle.stack.badge.plus")
            } else {
                Label("取消制卡", systemImage: "rectangle.stack.badge.minus")
            }
        }
        if store.tree.hasChildren(nodeID) {
            Button {
                store.batchMakeCards(under: nodeID)
            } label: {
                Label("批量制卡（本分支下所有章节与备注节点）", systemImage: "rectangle.stack.fill.badge.plus")
            }
        }
        Menu {
            Button { store.setQAMode(nodeID, .children) } label: {
                cardModeLabel("分支卡：答案 = 整个分支", node?.qaCardMode == .children)
            }
            Button { store.setQAMode(nodeID, .note) } label: {
                cardModeLabel("问答卡：答案 = 备注", node?.qaCardMode == .note)
            }
            Button { store.setQAMode(nodeID, .none) } label: {
                cardModeLabel("不制卡", node?.qaCardMode == QACardMode.none)
            }
        } label: {
            Label("卡片类型", systemImage: "rectangle.on.rectangle")
        }
        Menu {
            NodeFormatMenu(store: store, ids: [nodeID])
        } label: {
            Label("样式与宽度", systemImage: "textformat")
        }
        Menu {
            NodeNumberingMenu(store: store, targetID: nodeID)
        } label: {
            Label("序号标注", systemImage: "list.number")
        }
        Menu {
            let active = Set(node?.markerList ?? [])
            Section("优先级") {
                ForEach(NodeMarker.priorities) { m in
                    Button {
                        store.toggleMarker(m, ids: [nodeID])
                    } label: {
                        Label(m.title, systemImage: active.contains(m) ? "checkmark" : m.systemImage)
                    }
                }
            }
            Section("任务进度") {
                ForEach(NodeMarker.progresses) { m in
                    Button {
                        store.toggleMarker(m, ids: [nodeID])
                    } label: {
                        Label(m.title, systemImage: active.contains(m) ? "checkmark" : m.systemImage)
                    }
                }
            }
            Section("图标与旗帜") {
                ForEach(NodeMarker.symbols) { m in
                    Button {
                        store.toggleMarker(m, ids: [nodeID])
                    } label: {
                        Label(m.title, systemImage: active.contains(m) ? "checkmark" : m.systemImage)
                    }
                }
            }
            if !active.isEmpty {
                Divider()
                Button("清除全部图标", role: .destructive) {
                    store.clearMarkers(ids: [nodeID])
                }
            }
        } label: {
            Label("图标标记", systemImage: "star.circle")
        }
        Button { store.toggleNote(nodeID) } label: { Label("编辑备注", systemImage: "note.text") }
        Divider()
        Button { store.hoist(nodeID) } label: { Label("聚焦进入", systemImage: "arrow.down.right.circle") }
        if store.tree.hasChildren(nodeID) {
            Button { store.toggleCollapsed(nodeID) } label: {
                Label(node?.isCollapsed == true ? "展开" : "折叠", systemImage: "chevron.down.circle")
            }
        }
        Button { store.insertChild(of: nodeID) } label: { Label("添加子节点", systemImage: "arrow.turn.down.right") }
        Button { store.insertSibling(after: nodeID) } label: { Label("添加同级节点", systemImage: "plus") }
        Button { store.duplicate(nodeID) } label: { Label("复制节点", systemImage: "plus.square.on.square") }
        Divider()
        Button(role: .destructive) { store.delete(nodeID) } label: { Label("删除（含子节点）", systemImage: "trash") }
    }

    @ViewBuilder
    private func cardModeLabel(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}
