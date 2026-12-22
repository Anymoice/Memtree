import MindAnkiCore
import SwiftUI

/// Formatting commands for context menus and keyboard shortcuts.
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
            ForEach(Array(NodeHeading.range), id: \.self) { level in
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
                        Label {
                            Text(node?.textColor == color ? "✓ \(color.title)" : color.title)
                        } icon: {
                            color.swatchImage
                        }
                    }
                }
            } label: { Label("文字颜色", systemImage: "paintbrush.pointed") }
            Menu {
                Button("无") { store.setHighlight(nil, ids: targets) }
                ForEach(NodeColor.allCases, id: \.self) { color in
                    Button { store.setHighlight(color, ids: targets) } label: {
                        Label {
                            Text(node?.highlight == color ? "✓ \(color.title)" : color.title)
                        } icon: {
                            color.swatchImage
                        }
                    }
                }
            } label: { Label("背景高亮", systemImage: "highlighter") }
        }
        Section("节点宽度") {
            Button("自动宽度") { store.setCustomWidth(nil, ids: targets) }
            ForEach([140, 200, 280, 360, 480], id: \.self) { w in
                Button {
                    store.setCustomWidth(w, ids: targets)
                } label: {
                    if node?.customWidth == w {
                        Label("\(w) pt", systemImage: "checkmark")
                    } else {
                        Text("\(w) pt")
                    }
                }
            }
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

/// Reusable sequence numbering menu for both the Mind Map dock and Outliner context menus.
struct NodeNumberingMenu: View {
    let store: DocumentStore
    let targetID: RowID?

    private var currentNode: OutlineNode? { targetID.flatMap { store.tree[$0] } }
    private var firstChildNode: OutlineNode? {
        store.tree.children(of: targetID).first.flatMap { store.tree[$0] }
    }

    var body: some View {
        if let targetID {
            Section("当前同级主题编号") {
                ForEach(NodeNumbering.allCases, id: \.self) { style in
                    Button {
                        store.applyNumbering(style, target: targetID, scope: .siblings)
                    } label: {
                        if currentNode?.numbering == style {
                            Label(style.title, systemImage: "checkmark")
                        } else {
                            Label(style.title, systemImage: style.systemImage)
                        }
                    }
                }
            }
        }

        let hasKids = !store.tree.children(of: targetID).isEmpty
        if hasKids {
            Section(targetID == nil ? "一级主题编号" : "下属子主题编号") {
                ForEach(NodeNumbering.allCases, id: \.self) { style in
                    Button {
                        store.applyNumbering(style, target: targetID, scope: .children)
                    } label: {
                        if firstChildNode?.numbering == style {
                            Label(style.title, systemImage: "checkmark")
                        } else {
                            Label(style.title, systemImage: style.systemImage)
                        }
                    }
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func shortcut(_ key: KeyEquivalent?, modifiers: EventModifiers) -> some View {
        if let key { keyboardShortcut(key, modifiers: modifiers) } else { self }
    }
}

/// Map appearance menu (used in context / menu bar fallback) with real colour swatches.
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
                    Label {
                        Text(store.mapTheme == t ? "✓ \(t.title)" : t.title)
                    } icon: {
                        t.swatchImage
                    }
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

// MARK: - Popover Panels (Style/Width & XMind Markers)

private struct NodeStyleAndWidthPopover: View {
    let store: DocumentStore
    let nodeID: RowID

    private var node: OutlineNode? { store.tree[nodeID] }

    var body: some View {
        let node = node
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("文字颜色").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if node?.textColor != nil {
                        Button("恢复默认") { store.setTextColor(nil, ids: [nodeID]) }
                            .font(.caption)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(NodeColor.allCases, id: \.self) { c in
                        let selected = node?.textColor == c
                        Button {
                            store.setTextColor(selected ? nil : c, ids: [nodeID])
                        } label: {
                            Circle()
                                .fill(c.color)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("文字：\(c.title)")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("背景高亮").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if node?.highlight != nil {
                        Button("无高亮") { store.setHighlight(nil, ids: [nodeID]) }
                            .font(.caption)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(NodeColor.allCases, id: \.self) { c in
                        let selected = node?.highlight == c
                        Button {
                            store.setHighlight(selected ? nil : c, ids: [nodeID])
                        } label: {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(c.highlightColor)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(selected ? c.color : Color.primary.opacity(0.16), lineWidth: selected ? 2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("高亮：\(c.title)")
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("节点宽度")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let w = node?.customWidth {
                        Text("\(w) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("自动") {
                            store.setCustomWidth(nil, ids: [nodeID])
                        }
                        .font(.caption.weight(.medium))
                    } else {
                        Text("自动（亦可拖节点右缘调整）")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Slider(
                    value: Binding(
                        get: { Double(node?.customWidth ?? 220) },
                        set: { store.setCustomWidth(Int($0.rounded()), ids: [nodeID]) }
                    ),
                    in: Double(NodeWidth.min)...Double(NodeWidth.max),
                    step: 10
                )
            }

            Divider()

            HStack {
                Button {
                    store.toggleDone(ids: [nodeID])
                } label: {
                    Label(node?.isDone == true ? "取消完成" : "标记完成", systemImage: node?.isDone == true ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.caption.weight(.medium))
                }
                .nativeGlassButton()
                .controlSize(.small)

                Spacer()

                Button(role: .destructive) {
                    store.clearFormatting(ids: [nodeID])
                    store.setCustomWidth(nil, ids: [nodeID])
                } label: {
                    Label("清除样式", systemImage: "eraser")
                        .font(.caption.weight(.medium))
                }
                .nativeGlassButton()
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 268)
    }
}

struct NodeMarkersPopover: View {
    let store: DocumentStore
    let nodeID: RowID

    private var activeMarkers: [NodeMarker] { store.tree[nodeID]?.markerList ?? [] }

    var body: some View {
        let active = Set(activeMarkers)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("图标与标记")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !active.isEmpty {
                    Button("清除全部") {
                        store.clearMarkers(ids: [nodeID])
                    }
                    .font(.caption)
                }
            }

            markerRow(title: "优先级", items: NodeMarker.priorities, active: active)
            markerRow(title: "任务进度", items: NodeMarker.progresses, active: active)

            VStack(alignment: .leading, spacing: 6) {
                Text("符号与旗帜")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                    ForEach(NodeMarker.symbols) { m in
                        markerCell(m, isSelected: active.contains(m))
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 248)
    }

    private func markerRow(title: String, items: [NodeMarker], active: Set<NodeMarker>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(items) { m in
                    markerCell(m, isSelected: active.contains(m))
                }
            }
        }
    }

    private func markerCell(_ marker: NodeMarker, isSelected: Bool) -> some View {
        Button {
            store.toggleMarker(marker, ids: [nodeID])
        } label: {
            NodeMarkerBadgeView(marker: marker, size: 19)
                .frame(width: 36, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isSelected ? marker.color.opacity(0.18) : Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? marker.color : Color.clear, lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .help(marker.title)
    }
}

// MARK: - High-Contrast Adaptive Liquid Glass Bottom Editing Dock

/// Bottom-center Liquid Glass editing bar ordered strictly as:
/// 1. First-level Text Styles (`H`, `B`, `I`, `U`, `S`, `颜色/高亮/宽度`) — grouped in a distinct style pill well
/// 2. Node Note (`备注`, inline editing!) & Make Flashcard (`制卡`)
/// 3. Topic & XMind Annotations (`子主题`, `同级`, `序号`, `图标`, `箭头`, `打组`, `收起`, `删除`)
struct MindMapBottomBar: View {
    let store: DocumentStore
    let selected: RowID?
    let isEditingTitleInline: Bool
    let isEditingNoteInline: Bool
    let isLinkingArrow: Bool
    let isBoxSelecting: Bool
    let onToggleInlineTitle: (RowID) -> Void
    let onToggleInlineNote: (RowID) -> Void
    let onStartArrowLink: (RowID) -> Void
    let onCancelModes: () -> Void
    let onToggleBoxSelect: () -> Void
    let onGroupCurrentBranch: (RowID) -> Void
    let onCreateSummaryBrace: (RowID) -> Void
    let onPickImage: (RowID) -> Void
    let onDelete: (RowID) -> Void

    @State private var showStylePopover = false
    @State private var showMarkerPopover = false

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

    private var isDarkCanvas: Bool {
        store.mapTheme.palette.isDark
    }

    private var activeInk: Color {
        isDarkCanvas ? Color.white : Color(red: 0.08, green: 0.08, blue: 0.09)
    }

    private var activeOnInk: Color {
        isDarkCanvas ? Color(red: 0.08, green: 0.08, blue: 0.09) : Color.white
    }

    private var wellBackground: Color {
        isDarkCanvas ? Color.white.opacity(0.08) : Color.black.opacity(0.048)
    }

    private var wellBorder: Color {
        isDarkCanvas ? Color.white.opacity(0.12) : Color.black.opacity(0.07)
    }

    var body: some View {
        let node = selected.flatMap { store.tree[$0] }
        let hasCard = (node?.qaCardMode ?? .none) != .none
        let hasNote = node?.hasNote == true
        let hasChildren = selected.map { store.tree.hasChildren($0) } ?? false
        let heading = node?.heading ?? 0
        let textStyle = node?.textStyle ?? []

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: compact ? 6 : 8) {
                // =========================================================
                // 0. DIRECT IME TEXT EDITING TRIGGER (编辑书写)
                // =========================================================
                dockButton(
                    title: isEditingTitleInline ? "完成" : "编辑",
                    symbol: isEditingTitleInline ? "checkmark" : "character.cursor.ibeam",
                    tint: isEditingTitleInline ? activeOnInk : .primary,
                    activeBackground: isEditingTitleInline ? activeInk : wellBackground,
                    alwaysShowTitle: true,
                    help: "调用输入法编辑当前节点文字（单击已选节点或按空格亦可直接书写）"
                ) {
                    if let selected { onToggleInlineTitle(selected) }
                }
                .disabled(selected == nil)

                // =========================================================
                // 1. FIRST-LEVEL TEXT STYLES (黑白功能胶囊，深浅色下均层次分明)
                // =========================================================
                HStack(spacing: 2) {
                    Menu {
                        ForEach(Array(NodeHeading.range), id: \.self) { level in
                            Button {
                                store.setHeading(level, ids: selected.map { [$0] })
                            } label: {
                                if heading == level {
                                    Label(NodeHeading.title(level), systemImage: "checkmark")
                                } else {
                                    Text(NodeHeading.title(level))
                                }
                            }
                        }
                    } label: {
                        Text(heading == 0 ? "T" : "H\(heading)")
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(selected == nil ? Color.secondary.opacity(0.45) : (heading > 0 ? activeOnInk : Color.primary))
                            .frame(width: 30, height: 30)
                            .background {
                                if heading > 0 && selected != nil {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(activeInk)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .disabled(selected == nil)
                    .help("标题字号层级 (T / H1–H4)")

                    inlineStyleToggle(symbol: "bold", active: textStyle.contains(.bold), help: "加粗 (⌘B)") {
                        store.toggleStyle(.bold, ids: selected.map { [$0] })
                    }
                    inlineStyleToggle(symbol: "italic", active: textStyle.contains(.italic), help: "斜体 (⌘I)") {
                        store.toggleStyle(.italic, ids: selected.map { [$0] })
                    }
                    inlineStyleToggle(symbol: "underline", active: textStyle.contains(.underline), help: "下划线 (⌘U)") {
                        store.toggleStyle(.underline, ids: selected.map { [$0] })
                    }
                    inlineStyleToggle(symbol: "strikethrough", active: textStyle.contains(.strikethrough), help: "删除线 (⌘⇧X)") {
                        store.toggleStyle(.strikethrough, ids: selected.map { [$0] })
                    }

                    Button {
                        showStylePopover.toggle()
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Image(systemName: "paintbrush.pointed")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(selected == nil ? Color.secondary.opacity(0.45) : (node?.textColor?.color ?? Color.primary))
                                .frame(width: 30, height: 30)
                            if let swatch = node?.highlight?.color ?? node?.textColor?.color {
                                Circle()
                                    .fill(swatch)
                                    .frame(width: 7, height: 7)
                                    .offset(x: -3, y: -3)
                            }
                        }
                        .background {
                            if (node?.textColor != nil || node?.highlight != nil || node?.customWidth != nil) && selected != nil {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill((node?.textColor?.color ?? node?.highlight?.color ?? Color.primary).opacity(0.16))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selected == nil)
                    .popover(isPresented: $showStylePopover) {
                        if let selected {
                            NodeStyleAndWidthPopover(store: store, nodeID: selected)
                        }
                    }
                    .help("文字颜色、背景高亮与自定义节点宽度")
                }
                .padding(3)
                .background(Capsule().fill(wellBackground))
                .overlay(Capsule().strokeBorder(wellBorder, lineWidth: 0.7))

                // =========================================================
                // 2. INLINE NODE NOTE (节点备注 — 直接在导图节点内编辑)
                // =========================================================
                dockButton(
                    title: "备注",
                    symbol: hasNote || isEditingNoteInline ? "note.text" : "note.text.badge.plus",
                    tint: isEditingNoteInline ? activeOnInk : .primary,
                    activeBackground: isEditingNoteInline ? activeInk : (hasNote ? (isDarkCanvas ? Color.white.opacity(0.16) : Color.black.opacity(0.10)) : wellBackground),
                    alwaysShowTitle: true,
                    help: "直接在当前导图节点内编辑备注 (⇧Return)"
                ) {
                    if let selected { onToggleInlineNote(selected) }
                }
                .disabled(selected == nil)

                // =========================================================
                // 3. MAKE FLASHCARD (制卡 — 纯黑白功能胶囊)
                // =========================================================
                Button {
                    if let selected { store.toggleBranchCard(selected) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: hasCard ? "rectangle.stack.fill" : "rectangle.stack.badge.plus")
                            .font(.system(size: 13, weight: .semibold))
                        Text(hasCard ? "已制卡" : "制卡")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(selected == nil ? Color.secondary.opacity(0.45) : (hasCard ? activeOnInk : Color.primary))
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background {
                        if hasCard && selected != nil {
                            Capsule().fill(activeInk)
                        } else if selected != nil {
                            Capsule()
                                .fill(wellBackground)
                                .overlay(Capsule().strokeBorder(isDarkCanvas ? Color.white.opacity(0.24) : Color.black.opacity(0.16), lineWidth: 0.8))
                        } else {
                            Capsule().fill(wellBackground)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(selected == nil)
                .help("将此节点及其下属分支制作成一张闪卡 (⌘K)")

                // =========================================================
                // 4. TOPIC STRUCTURE, MEDIA & XMIND ANNOTATIONS (分组胶囊槽)
                // =========================================================
                HStack(spacing: 3) {
                    dockButton(
                        title: "子主题",
                        symbol: "arrow.turn.down.right",
                        enabledWhenUnselected: true,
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

                    dockButton(
                        title: "插图",
                        symbol: "photo.badge.plus",
                        help: "向节点插入图片（与闪卡及 Anki .apkg 媒体互通）"
                    ) {
                        if let selected { onPickImage(selected) }
                    }
                    .disabled(selected == nil)

                    Menu {
                        NodeNumberingMenu(store: store, targetID: selected ?? store.hoisted)
                    } label: {
                        let numbered = (node?.numbering ?? .none) != .none
                        dockItemSurface(
                            title: "序号",
                            symbol: "list.number",
                            tint: numbered ? activeOnInk : .primary,
                            activeBackground: numbered ? activeInk : nil,
                            enabledWhenUnselected: true
                        )
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help("序号标注（数字、多级 1.1、圆圈、字母、罗马数字）")

                    Button {
                        showMarkerPopover.toggle()
                    } label: {
                        let hasMarker = !(node?.markerList.isEmpty ?? true)
                        dockItemSurface(
                            title: "图标",
                            symbol: hasMarker ? "star.circle.fill" : "star.circle",
                            tint: hasMarker ? activeOnInk : .primary,
                            activeBackground: hasMarker ? activeInk : nil
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(selected == nil)
                    .popover(isPresented: $showMarkerPopover) {
                        if let selected {
                            NodeMarkersPopover(store: store, nodeID: selected)
                        }
                    }
                    .help("添加优先级、进度与图标标记")

                    dockButton(
                        title: isLinkingArrow ? "选目标…" : "箭头",
                        symbol: "point.topleft.down.curvedto.point.bottomright.up",
                        tint: isLinkingArrow ? activeOnInk : .primary,
                        activeBackground: isLinkingArrow ? activeInk : nil,
                        alwaysShowTitle: isLinkingArrow,
                        help: "添加跨分支箭头引用（点击后再点目标节点）"
                    ) {
                        if isLinkingArrow {
                            onCancelModes()
                        } else if let selected {
                            onStartArrowLink(selected)
                        }
                    }
                    .disabled(selected == nil && !isLinkingArrow)

                    Menu {
                        Button {
                            onToggleBoxSelect()
                        } label: {
                            Label(
                                isBoxSelecting ? "退出拖拽框选模式" : "拖拽框选多个节点打组",
                                systemImage: isBoxSelecting ? "xmark.circle" : "selection.pin.in.out"
                            )
                        }
                        if let selected {
                            Button {
                                onGroupCurrentBranch(selected)
                            } label: {
                                Label("为当前分支添加虚线外框", systemImage: "rectangle.dashed")
                            }
                            Button {
                                onCreateSummaryBrace(selected)
                            } label: {
                                Label("为当前同级/分支添加大括号概要", systemImage: "curlybraces")
                            }
                        }
                    } label: {
                        dockItemSurface(
                            title: isBoxSelecting ? "框选中" : "打组/概要",
                            symbol: "rectangle.dashed",
                            tint: isBoxSelecting ? activeOnInk : .primary,
                            activeBackground: isBoxSelecting ? activeInk : nil,
                            enabledWhenUnselected: true,
                            alwaysShowTitle: isBoxSelecting
                        )
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help("框选打组、虚线外框或右侧大括号概要总结")

                    if hasChildren, let selected {
                        dockButton(
                            title: node?.isCollapsed == true ? "展开" : "收起",
                            symbol: node?.isCollapsed == true ? "chevron.right.circle" : "chevron.down.circle",
                            help: "折叠或展开下属分支 (⌘.)"
                        ) {
                            store.toggleCollapsed(selected)
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Capsule().fill(wellBackground))
                .overlay(Capsule().strokeBorder(wellBorder, lineWidth: 0.7))

                // Delete Node (monochrome functional circle)
                Button(role: .destructive) {
                    if let selected { onDelete(selected) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(selected == nil ? Color.secondary.opacity(0.4) : .primary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(wellBackground))
                        .overlay(Circle().strokeBorder(wellBorder, lineWidth: 0.7))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(selected == nil)
                .help("删除选中节点及其子节点 (Delete)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .fixedSize(horizontal: !compact, vertical: true)
        .nativeGlassSurface(in: Capsule(), interactive: true, overDarkCanvas: isDarkCanvas)
        .frame(maxWidth: compact ? .infinity : nil)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func inlineStyleToggle(
        symbol: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: active ? .bold : .semibold))
                .foregroundStyle(selected == nil ? Color.secondary.opacity(0.45) : (active ? activeOnInk : Color.primary))
                .frame(width: 29, height: 30)
                .background {
                    if active && selected != nil {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(activeInk)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selected == nil)
        .help(help)
    }

    @ViewBuilder
    private func dockLabel(title: String, symbol: String, alwaysShowTitle: Bool = false) -> some View {
        if compact && !alwaysShowTitle {
            Image(systemName: symbol)
                .font(.system(size: 14.5, weight: .medium))
        } else {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
        }
    }

    private func dockItemSurface(
        title: String,
        symbol: String,
        tint: Color = .primary,
        activeBackground: Color? = nil,
        enabledWhenUnselected: Bool = false,
        alwaysShowTitle: Bool = false
    ) -> some View {
        let disabled = selected == nil && !enabledWhenUnselected
        return dockLabel(title: title, symbol: symbol, alwaysShowTitle: alwaysShowTitle)
            .foregroundStyle(disabled ? Color.secondary.opacity(0.42) : tint)
            .padding(.horizontal, (compact && !alwaysShowTitle) ? 7 : 9)
            .frame(height: 30)
            .background {
                if let activeBackground, !disabled {
                    Capsule().fill(activeBackground)
                }
            }
            .contentShape(Capsule())
    }

    private func dockButton(
        title: String,
        symbol: String,
        tint: Color = .primary,
        activeBackground: Color? = nil,
        enabledWhenUnselected: Bool = false,
        alwaysShowTitle: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            dockItemSurface(
                title: title,
                symbol: symbol,
                tint: tint,
                activeBackground: activeBackground,
                enabledWhenUnselected: enabledWhenUnselected,
                alwaysShowTitle: alwaysShowTitle
            )
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
