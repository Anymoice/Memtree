import MindAnkiCore
import SwiftUI

/// Formatting commands for the focused / selected node.
struct NodeFormatMenu: View {
    let store: DocumentStore
    /// Explicit targets (context menu); `nil` = the focused node.
    var ids: [RowID]?
    var withShortcuts = false

    private var targets: [RowID] { ids ?? store.formatTargets }
    private var node: OutlineNode? { targets.first.flatMap { store.tree[$0] } }

    var body: some View {
        let node = node
        Section("标题层级") {
            ForEach(0...3, id: \.self) { level in
                Button {
                    store.setHeading(level, ids: targets)
                } label: {
                    if node?.heading == level {
                        Label(NodeHeading.title(level), systemImage: "checkmark")
                    } else {
                        Text(NodeHeading.title(level))
                    }
                }
                .shortcut(withShortcuts ? KeyEquivalent(Character("\(level)")) : nil, modifiers: [.command, .option])
            }
        }
        Section("文字样式") {
            styleButton("加粗", .bold, image: "bold", key: "b", modifiers: .command)
            styleButton("斜体", .italic, image: "italic", key: "i", modifiers: .command)
            styleButton("下划线", .underline, image: "underline", key: "u", modifiers: .command)
            styleButton("删除线", .strikethrough, image: "strikethrough", key: "x", modifiers: [.command, .shift])
            Menu {
                Button("默认") { store.setTextColor(nil, ids: targets) }
                ForEach(NodeColor.allCases, id: \.self) { color in
                    Button { store.setTextColor(color, ids: targets) } label: {
                        if node?.textColor == color {
                            Label(color.title, systemImage: "checkmark")
                        } else {
                            Text(color.title)
                        }
                    }
                }
            } label: { Label("文字颜色", systemImage: "paintbrush.pointed") }
            Menu {
                Button("无") { store.setHighlight(nil, ids: targets) }
                ForEach(NodeColor.allCases, id: \.self) { color in
                    Button { store.setHighlight(color, ids: targets) } label: {
                        if node?.highlight == color {
                            Label(color.title, systemImage: "checkmark")
                        } else {
                            Text(color.title)
                        }
                    }
                }
            } label: { Label("背景高亮", systemImage: "highlighter") }
        }
        Section {
            Button { store.toggleDone(ids: targets) } label: {
                Label(node?.isDone == true ? "取消完成" : "标记完成", systemImage: "checkmark.circle")
            }
            .shortcut(withShortcuts ? .return : nil, modifiers: .command)
            Button { store.clearFormatting(ids: targets) } label: {
                Label("清除格式", systemImage: "eraser")
            }
        }
        .disabled(targets.isEmpty)
    }

    private func styleButton(_ title: String, _ style: NodeTextStyle, image: String, key: Character, modifiers: EventModifiers) -> some View {
        let on = node?.textStyle.contains(style) == true
        return Button { store.toggleStyle(style, ids: targets) } label: {
            Label(title, systemImage: on ? "checkmark" : image)
        }
        .shortcut(withShortcuts ? KeyEquivalent(key) : nil, modifiers: modifiers)
        .disabled(targets.isEmpty)
    }
}

private extension View {
    @ViewBuilder
    func shortcut(_ key: KeyEquivalent?, modifiers: EventModifiers) -> some View {
        if let key { keyboardShortcut(key, modifiers: modifiers) } else { self }
    }
}

/// Map appearance: structure, colour theme and connector style.
struct MapAppearanceMenu: View {
    let store: DocumentStore

    var body: some View {
        Section("导图结构") {
            ForEach(MapStructure.allCases, id: \.self) { s in
                Button { store.setMapStructure(s) } label: {
                    Label(s.title, systemImage: store.mapStructure == s ? "checkmark" : s.systemImage)
                }
            }
        }
        Section("配色主题") {
            ForEach(MapTheme.allCases, id: \.self) { t in
                Button { store.setMapTheme(t) } label: {
                    if store.mapTheme == t { Label(t.title, systemImage: "checkmark") } else { Text(t.title) }
                }
            }
        }
        Section("分支连线") {
            ForEach(MapEdgeStyle.allCases, id: \.self) { e in
                Button { store.setMapEdge(e) } label: {
                    Label(e.title, systemImage: store.mapEdge == e ? "checkmark" : e.systemImage)
                }
            }
        }
    }
}

/// "Show N levels" commands.
struct ExpandLevelMenu: View {
    let store: DocumentStore

    var body: some View {
        ForEach(1...4, id: \.self) { level in
            Button("展开到第 \(level) 层") { store.expand(toLevel: level) }
        }
        Divider()
        Button("全部展开") { store.setAllCollapsed(false) }
        Button("全部收起") { store.setAllCollapsed(true) }
    }
}

/// Apple Freeform-inspired bottom-centre floating editing dock for the mind map.
struct MindMapBottomBar: View {
    let store: DocumentStore
    let selected: RowID?
    let scale: CGFloat
    let onZoom: (CGFloat) -> Void
    let onResetZoom: () -> Void
    let onEditNote: (RowID) -> Void
    let onDelete: (RowID) -> Void

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        let node = selected.flatMap { store.tree[$0] }
        let hasCard = (node?.qaCardMode ?? .none) != .none
        let hasNote = node?.hasNote == true
        let hasChildren = selected.map { store.tree.hasChildren($0) } ?? false

        HStack(spacing: compact ? 4 : 6) {
            // 1. Add Child & Sibling
            dockButton(
                title: "子主题",
                symbol: "arrow.turn.down.right",
                help: "添加子主题 (Tab)"
            ) {
                store.insertChild(of: selected ?? store.hoisted)
            }

            dockButton(
                title: "同级",
                symbol: "plus",
                help: "添加同级主题 (Return)"
            ) {
                if let selected { store.insertSibling(after: selected) }
            }
            .disabled(selected == nil)

            divider

            // 2. Make / Cancel Branch Card
            Button {
                if let selected { store.toggleBranchCard(selected) }
            } label: {
                dockLabel(
                    title: hasCard ? "已制卡" : "制卡",
                    symbol: hasCard ? "rectangle.stack.fill" : "rectangle.stack.badge.plus"
                )
                .foregroundStyle(selected == nil ? Color.secondary.opacity(0.45) : (hasCard ? .white : Color.accentColor))
                .padding(.horizontal, compact ? 8 : 11)
                .frame(height: 32)
                .background {
                    if hasCard && selected != nil {
                        Capsule().fill(Color.accentColor)
                    } else if selected != nil {
                        Capsule().fill(Color.accentColor.opacity(0.12))
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(selected == nil)
            .help("将此节点及其下属分支制作成一张闪卡 (⌘K)")

            // 3. Edit Note
            dockButton(
                title: "备注",
                symbol: hasNote ? "note.text" : "note.text.badge.plus",
                tint: hasNote ? .accentColor : .primary,
                help: "添加或编辑节点备注"
            ) {
                if let selected { onEditNote(selected) }
            }
            .disabled(selected == nil)

            // 4. Node Format Menu
            Menu {
                NodeFormatMenu(store: store, ids: selected.map { [$0] } ?? [], withShortcuts: true)
            } label: {
                dockItemSurface(title: "样式", symbol: "textformat")
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .disabled(selected == nil)
            .help("文字大小、加粗、颜色、高亮与完成标记")

            // 5. Collapse / Expand
            if hasChildren, let selected {
                dockButton(
                    title: node?.isCollapsed == true ? "展开" : "收起",
                    symbol: node?.isCollapsed == true ? "chevron.right.circle" : "chevron.down.circle",
                    help: "折叠或展开下属分支 (⌘.)"
                ) {
                    store.toggleCollapsed(selected)
                }
            }

            divider

            // 6. Compact Zoom Control (macOS & iPad, or menu on compact iPhone)
            if !compact {
                HStack(spacing: 2) {
                    Button { onZoom(1 / 1.2) } label: {
                        Image(systemName: "minus")
                            .font(.caption.weight(.semibold))
                            .frame(width: 26, height: 30)
                    }
                    .keyboardShortcut("-", modifiers: .command)
                    .help("缩小 (⌘-)")

                    Button(action: onResetZoom) {
                        Text("\(Int((scale * 100).rounded()))%")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 40, minHeight: 30)
                    }
                    .help("点击重置为 100%")

                    Button { onZoom(1.2) } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                            .frame(width: 26, height: 30)
                    }
                    .keyboardShortcut("=", modifiers: .command)
                    .help("放大 (⌘=)")
                }
                .buttonStyle(.plain)
            }

            // 7. Delete Node
            Button(role: .destructive) {
                if let selected { onDelete(selected) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected == nil ? Color.secondary.opacity(0.4) : .red)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(selected == nil)
            .help("删除选中节点及其子节点 (Delete)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .appleGlassBar(cornerRadius: 24)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var divider: some View {
        Divider()
            .frame(height: 18)
            .padding(.horizontal, 2)
    }

    @ViewBuilder
    private func dockLabel(title: String, symbol: String) -> some View {
        if compact {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
        } else {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .medium))
                Text(title)
                    .font(.subheadline.weight(.medium))
            }
        }
    }

    private func dockItemSurface(title: String, symbol: String, tint: Color = .primary) -> some View {
        dockLabel(title: title, symbol: symbol)
            .foregroundStyle(selected == nil && title != "子主题" ? Color.secondary.opacity(0.45) : tint)
            .padding(.horizontal, compact ? 8 : 9)
            .frame(height: 32)
            .contentShape(Capsule())
    }

    private func dockButton(
        title: String,
        symbol: String,
        tint: Color = .primary,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            dockItemSurface(title: title, symbol: symbol, tint: tint)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
