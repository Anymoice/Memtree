import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Mubu-style outliner: infinite nesting, hoist/zoom with breadcrumbs,
/// full keyboard control (via `OutlineTextEditor`), card badges and heat colours.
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
                        onChange: { store.setContent(hoisted, $0) },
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
                        onChange: { store.rename($0) },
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
                        OutlineTextEditor(
                            nodeID: id, text: node.content, placeholder: "",
                            focusRequest: store.focusRequest, callbacks: contentCallbacks
                        )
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
        RoundedRectangle(cornerRadius: 6)
            .fill(store.focusedNodeID == id ? Color.accentColor.opacity(0.06) : .clear)
            .overlay(alignment: .bottom) {
                if isDropTarget { Rectangle().fill(Color.accentColor).frame(height: 2) }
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

    private func bullet(_ node: OutlineNode) -> some View {
        let heat = store.heatmap ? (store.mastery[id] ?? MasteryLevel.noCards) : nil
        let color: Color = heat.map { $0 == .noCards ? .secondary.opacity(0.6) : $0.color } ?? .primary.opacity(0.75)
        return Button { store.hoist(id) } label: {
            ZStack {
                if row.hasChildren && row.isCollapsed {
                    Circle().fill(color.opacity(0.22)).frame(width: 16, height: 16)
                }
                Circle().fill(color).frame(width: heat != nil && heat != MasteryLevel.noCards ? 8 : 6,
                                           height: heat != nil && heat != MasteryLevel.noCards ? 8 : 6)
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
            let tint: Color = store.heatmap ? level.color : .accentColor
            HStack(spacing: 4) {
                if node.qaCardMode != .none {
                    Pill(text: node.qaCardMode == .note ? "问答" : "问答·子", systemImage: "rectangle.on.rectangle", tint: tint)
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
            onChange: { store.setContent(id, $0) },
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
            onChange: { store.setNote(id, $0) },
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
        Menu {
            Button("关闭") { store.setQAMode(nodeID, .none) }
            Button("答案 = 备注") { store.setQAMode(nodeID, .note) }
            Button("答案 = 子节点") { store.setQAMode(nodeID, .children) }
        } label: {
            Label(node?.qaCardMode == QACardMode.none ? "设为问答卡" : "问答卡模式", systemImage: "rectangle.on.rectangle")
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
}
