import MindAnkiCore
import SwiftUI

/// Formatting commands for the focused / selected node. Shared by the
/// document toolbar (with keyboard shortcuts), the floating map toolbar and
/// node context menus.
struct NodeFormatMenu: View {
    let store: DocumentStore
    /// Explicit targets (context menu); `nil` = the focused node.
    var ids: [RowID]?
    var withShortcuts = false

    private var targets: [RowID] { ids ?? store.formatTargets }
    private var node: OutlineNode? { targets.first.flatMap { store.tree[$0] } }

    var body: some View {
        let node = node
        Section("层级标题") {
            ForEach(0...3, id: \.self) { level in
                Button {
                    store.setHeading(level, ids: targets)
                } label: {
                    if node?.heading == level { Label(NodeHeading.title(level), systemImage: "checkmark") } else { Text(NodeHeading.title(level)) }
                }
                .shortcut(withShortcuts ? KeyEquivalent(Character("\(level)")) : nil, modifiers: [.command, .option])
            }
        }
        Section("文字") {
            styleButton("加粗", .bold, image: "bold", key: "b", modifiers: .command)
            styleButton("斜体", .italic, image: "italic", key: "i", modifiers: .command)
            styleButton("下划线", .underline, image: "underline", key: "u", modifiers: .command)
            styleButton("删除线", .strikethrough, image: "strikethrough", key: "x", modifiers: [.command, .shift])
            Menu {
                Button("默认") { store.setTextColor(nil, ids: targets) }
                ForEach(NodeColor.allCases, id: \.self) { color in
                    Button { store.setTextColor(color, ids: targets) } label: {
                        if node?.textColor == color { Label(color.title, systemImage: "checkmark") } else { Text(color.title) }
                    }
                }
            } label: { Label("文字颜色", systemImage: "paintbrush.pointed") }
            Menu {
                Button("无") { store.setHighlight(nil, ids: targets) }
                ForEach(NodeColor.allCases, id: \.self) { color in
                    Button { store.setHighlight(color, ids: targets) } label: {
                        if node?.highlight == color { Label(color.title, systemImage: "checkmark") } else { Text(color.title) }
                    }
                }
            } label: { Label("背景高亮", systemImage: "highlighter") }
        }
        Section {
            Button { store.toggleDone(ids: targets) } label: {
                Label(node?.isDone == true ? "取消完成" : "标记完成", systemImage: "checkmark.circle")
            }
            .shortcut(withShortcuts ? .return : nil, modifiers: .command)
            Button { store.clearFormatting(ids: targets) } label: { Label("清除格式", systemImage: "eraser") }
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

/// Map appearance: structure, theme and connector style.
struct MapAppearanceMenu: View {
    let store: DocumentStore

    var body: some View {
        Section("结构") {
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
        Section("连线") {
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

/// Floating command bar of the mind map.
struct MindMapToolbar: View {
    let store: DocumentStore
    let selected: RowID?
    let onExport: () -> Void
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: compact ? 4 : 6) {
                item("子主题", "arrow.turn.down.right", help: "添加子主题 (Tab)") {
                    store.insertChild(of: selected ?? store.hoisted)
                }
                item("同级", "plus", help: "添加同级主题 (Return)") {
                    if let selected { store.insertSibling(after: selected) }
                }
                .disabled(selected == nil)
                separator
                Button {
                    if let selected { store.toggleBranchCard(selected) }
                } label: {
                    label(node?.qaCardMode == QACardMode.none || node == nil ? "制卡" : "取消制卡",
                          node?.qaCardMode == QACardMode.none || node == nil ? "rectangle.stack.badge.plus" : "rectangle.stack.badge.minus")
                        .foregroundStyle(selected == nil ? Color.secondary : Color(hex: 0xF26B3A))
                }
                .disabled(selected == nil)
                .help("把选中主题及其整个分支做成一张卡片 (⌘K)")
                separator
                Menu { NodeFormatMenu(store: store, ids: selected.map { [$0] } ?? []) } label: { label("样式", "textformat") }
                    .disabled(selected == nil)
                Menu { ExpandLevelMenu(store: store) } label: { label("层级", "square.3.layers.3d.down.right") }
                Menu { MapAppearanceMenu(store: store) } label: { label("外观", "paintpalette") }
                separator
                Menu {
                    Button("导出为图片 (PNG)…", action: onExport)
                    Button("导出为 Anki 牌组 (.apkg)…") { store.exportApkg() }
                } label: { label("导出", "square.and.arrow.up") }
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .fixedSize(horizontal: !compact, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        .padding(.top, 10)
        .padding(.horizontal, 12)
    }

    private var separator: some View {
        Divider().frame(height: 18).padding(.horizontal, 2)
    }

    @ViewBuilder
    private func label(_ title: String, _ image: String) -> some View {
        if compact {
            Image(systemName: image).frame(minWidth: 26, minHeight: 24)
        } else {
            Label(title, systemImage: image).labelStyle(.titleAndIcon).font(.callout)
        }
    }

    private func item(_ title: String, _ image: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, image) }.help(help)
    }
}
