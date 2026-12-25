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

/// Map appearance menu (used in context / menu bar fallback) with real colour swatches and layout toggles.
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
        Section("节点外框") {
            ForEach(MapNodeShape.allCases, id: \.self) { shape in
                Button { store.setMapNodeShape(shape) } label: {
                    Label(shape.title, systemImage: store.mapNodeShape == shape ? "checkmark" : shape.systemImage)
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
        Section("七色彩虹色板") {
            ForEach(MapRainbowScheme.allCases, id: \.self) { scheme in
                Button { store.setMapRainbowScheme(scheme) } label: {
                    Label(
                        scheme.title,
                        systemImage: store.mapRainbowScheme == scheme ? "checkmark" : "paintpalette"
                    )
                }
            }
            if store.mapRainbowScheme != .none {
                ForEach(MapBranchColorMode.allCases, id: \.self) { mode in
                    Button { store.setMapBranchColorMode(mode) } label: {
                        Label(
                            mode.title,
                            systemImage: store.mapBranchColorMode == mode ? "checkmark" : "paintbrush"
                        )
                    }
                }
            }
        }
        Section("配色体系") {
            ForEach(MapTheme.allCases, id: \.self) { t in
                Button { store.setMapTheme(t) } label: {
                    Label {
                        Text(store.mapTheme == t ? "✓ \(t.title)" : t.title)
                    } icon: {
                        t.swatchImage
                    }
                }
            }
            if store.mapBackgroundHex != nil {
                Button("恢复主题默认背景色") {
                    store.setMapBackgroundHex(nil)
                }
            }
        }
        Section("排版与显示") {
            ForEach(MapLayoutMode.allCases, id: \.self) { mode in
                Button { store.setMapLayoutMode(mode) } label: {
                    Label(
                        mode.title,
                        systemImage: store.mapLayoutMode == mode ? "checkmark" : "square.stack.3d.down.right"
                    )
                }
            }
            Button {
                store.setMapShowNotes(!store.mapShowNotes)
            } label: {
                Label("显示节点备注正文", systemImage: store.mapShowNotes ? "checkmark" : "note.text")
            }
            Button {
                store.setMapUniformWidth(!store.mapUniformWidth)
            } label: {
                Label("统一同级主题长度", systemImage: store.mapUniformWidth ? "checkmark" : "arrow.left.and.right.square")
            }
            Button {
                store.setMapCompact(!store.mapCompact)
            } label: {
                Label("紧凑导图布局", systemImage: store.mapCompact ? "checkmark" : "rectangle.compress.vertical")
            }
        }
    }
}

/// "Show N levels" + note visibility toggle commands.
struct ExpandLevelMenu: View {
    let store: DocumentStore

    var body: some View {
        ForEach(1...4, id: \.self) { level in
            Button("展开到第 \(level) 层") { store.expand(toLevel: level) }
        }
        Divider()
        Button("全部展开") { store.setAllCollapsed(false) }
        Button("全部收起") { store.setAllCollapsed(true) }
        Divider()
        Toggle(
            isOn: Binding(
                get: { store.mapShowNotes },
                set: { store.setMapShowNotes($0) }
            )
        ) {
            Label("显示备注", systemImage: "note.text")
        }
    }
}

// MARK: - Inline Expandable Color & Highlight Drawer (Item #6: Expands directly below floating bar)

struct InlineNodeStyleDrawer: View {
    let store: DocumentStore
    let nodeIDs: [RowID]
    let isDarkCanvas: Bool

    private var node: OutlineNode? { nodeIDs.first.flatMap { store.tree[$0] } }

    var body: some View {
        let node = node

        VStack(alignment: .leading, spacing: 10) {
            // Row 1: Text color swatches
            HStack(spacing: 7) {
                Text("文字")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 30, alignment: .leading)

                Button {
                    store.setTextColor(nil, ids: nodeIDs)
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(
                                node?.textColor == nil
                                    ? (isDarkCanvas ? Color.white : Color.black)
                                    : Color.secondary.opacity(0.38),
                                lineWidth: node?.textColor == nil ? 1.9 : 1.1
                            )
                            .frame(width: 23, height: 23)
                        Text("A")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.primary)
                    }
                }
                .buttonStyle(.plain)
                .help("默认文字颜色")

                ForEach(NodeColor.allCases, id: \.self) { c in
                    let selected = node?.textColor == c
                    Button {
                        store.setTextColor(selected ? nil : c, ids: nodeIDs)
                    } label: {
                        ZStack {
                            Circle()
                                .strokeBorder(c.color, lineWidth: selected ? 2.2 : 1.2)
                                .frame(width: 23, height: 23)
                            Circle()
                                .fill(c.color)
                                .frame(width: selected ? 14 : 12.5, height: selected ? 14 : 12.5)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("文字：\(c.title)")
                }

                Spacer(minLength: 0)
            }

            // Row 2: Highlight swatches
            HStack(spacing: 7) {
                Text("高亮")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)

                Button {
                    store.setHighlight(nil, ids: nodeIDs)
                } label: {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            node?.highlight == nil
                                ? (isDarkCanvas ? Color.white : Color.black)
                                : Color.secondary.opacity(0.35),
                            lineWidth: node?.highlight == nil ? 1.8 : 1.0
                        )
                        .frame(width: 23, height: 20)
                        .overlay {
                            Image(systemName: "nosign")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                }
                .buttonStyle(.plain)
                .help("无背景高亮")

                ForEach(NodeColor.allCases, id: \.self) { c in
                    let selected = node?.highlight == c
                    Button {
                        store.setHighlight(selected ? nil : c, ids: nodeIDs)
                    } label: {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(c.highlightColor)
                            .frame(width: 23, height: 20)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        selected ? c.color : Color.primary.opacity(0.16),
                                        lineWidth: selected ? 2.0 : 0.9
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .help("高亮：\(c.title)")
                }

                Spacer(minLength: 0)
            }

            // Row 3: Clear text formatting
            HStack {
                Spacer(minLength: 0)
                Button {
                    store.clearFormatting(ids: nodeIDs)
                } label: {
                    Label("清除文字颜色与高亮", systemImage: "eraser")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("清除文字颜色、高亮与样式")
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 2)
    }
}

/// Visual 64-item Marker & Sticker Picker harmonized to the vivid 7-color palette (`image5.png`).
struct NodeMarkersPopover: View {
    enum Tab: String, CaseIterable {
        case status = "旗标"
        case symbols = "符号"
        case stickers = "贴纸"
    }

    let store: DocumentStore
    let nodeIDs: [RowID]

    @State private var tab: Tab = .status

    init(store: DocumentStore, nodeID: RowID) {
        self.store = store
        self.nodeIDs = [nodeID]
    }

    init(store: DocumentStore, nodeIDs: [RowID]) {
        self.store = store
        self.nodeIDs = nodeIDs
    }

    private var activeMarkers: [NodeMarker] {
        nodeIDs.first.flatMap { store.tree[$0]?.markerList } ?? []
    }

    var body: some View {
        let active = Set(activeMarkers)
        let nineCols = Array(repeating: GridItem(.flexible(), spacing: 5), count: 9)
        let sixCols = Array(repeating: GridItem(.flexible(), spacing: 7), count: 6)
        let fourCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("符号与贴纸")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !active.isEmpty {
                    Button("清除全部") {
                        store.clearMarkers(ids: nodeIDs)
                    }
                    .font(.caption.weight(.medium))
                }
            }

            Picker("分类", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(height: 28)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    switch tab {
                    case .status:
                        markerSection(title: "九色圆标", items: NodeMarker.colorDots, columns: nineCols, active: active, badgeSize: 16.5)
                        markerSection(title: "优先级 (1–9)", items: NodeMarker.priorities, columns: nineCols, active: active, badgeSize: 17)
                        markerSection(title: "任务进度", items: NodeMarker.progresses, columns: nineCols, active: active, badgeSize: 16.5)
                        markerSection(title: "九色旗帜", items: NodeMarker.flags, columns: nineCols, active: active, badgeSize: 16.5)

                    case .symbols:
                        markerSection(title: "学习与逻辑符号", items: NodeMarker.symbols, columns: sixCols, active: active, badgeSize: 19)

                    case .stickers:
                        VStack(alignment: .leading, spacing: 6) {
                            Text("趣味记忆贴纸")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: fourCols, spacing: 8) {
                                ForEach(NodeMarker.stickers) { m in
                                    Button {
                                        store.toggleMarker(m, ids: nodeIDs)
                                    } label: {
                                        VStack(spacing: 3) {
                                            NodeMarkerBadgeView(marker: m, size: 24)
                                            Text(m.title.replacingOccurrences(of: "贴纸：", with: ""))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(active.contains(m) ? m.color.opacity(0.18) : Color.primary.opacity(0.045))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(active.contains(m) ? m.color : Color.clear, lineWidth: 1.5)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .help(m.title)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(14)
        .frame(width: 344, height: 342)
    }

    private func markerSection(
        title: String,
        items: [NodeMarker],
        columns: [GridItem],
        active: Set<NodeMarker>,
        badgeSize: CGFloat = 17.5
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(items) { m in
                    markerCell(m, isSelected: active.contains(m), badgeSize: badgeSize)
                }
            }
        }
    }

    private func markerCell(_ marker: NodeMarker, isSelected: Bool, badgeSize: CGFloat) -> some View {
        Button {
            store.toggleMarker(marker, ids: nodeIDs)
        } label: {
            NodeMarkerBadgeView(marker: marker, size: badgeSize)
                .frame(maxWidth: .infinity)
                .frame(height: 31)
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

// MARK: - Concentric Double-Circle Color Swatch (`同心圆`)

/// True concentric double-circle color button replacing the off-center corner dot (`image7.jpeg`).
private struct ConcentricColorSwatchView: View {
    let activeColor: Color?
    let fallbackColor: Color

    var body: some View {
        let ringColor = activeColor ?? fallbackColor
        ZStack {
            Circle()
                .strokeBorder(ringColor, lineWidth: 1.8)
                .frame(width: 19, height: 19)
            Circle()
                .fill(ringColor)
                .frame(width: 10.5, height: 10.5)
        }
        .frame(width: 26, height: 26)
    }
}

// MARK: - Floating Node-Selected Single-Screen Editing Dock (`image7.jpeg`)

/// Floating Liquid Glass editing palette shown ONLY when a node (or marquee multi-selection) is active:
/// - Fits 100% on ONE screen on iPhone, iPad, and Mac without horizontal scrolling (`不分页`).
/// - Identical `34 pt` capsule height & border stroke across `编辑`, `文字样式`, `备注`, `制卡` (`按钮框线一致`).
/// - Concentric double-circle color selector (`同心圆样式`).
/// - Direct multi-selection linkage for `外框描述`, `概要描述`, and `批量制卡` (`image3.png`).
struct MindMapBottomBar: View {
    let store: DocumentStore
    let selected: RowID?
    var isRootSelected: Bool = false
    var multiSelected: [RowID] = []
    let isEditingTitleInline: Bool
    let isEditingNoteInline: Bool
    let isLinkingArrow: Bool
    let isBoxSelecting: Bool
    var onAddChild: () -> Void = {}
    var onAddSiblingAfter: () -> Void = {}
    let onToggleInlineTitle: (RowID) -> Void
    let onToggleInlineNote: (RowID) -> Void
    let onStartArrowLink: (RowID) -> Void
    let onCancelModes: () -> Void
    let onToggleBoxSelect: () -> Void
    let onGroupCurrentBranch: (RowID) -> Void
    let onCreateSummaryBrace: (RowID) -> Void
    var onGroupSelectedNodes: ([RowID], MindMapGroup.Kind) -> Void = { _, _ in }
    var onBatchMakeCardsForSelected: ([RowID]) -> Void = { _ in }
    var onDeleteSelectedNodes: ([RowID]) -> Void = { _ in }
    let onPickImage: (RowID) -> Void
    let onDelete: (RowID) -> Void

    @State private var showStylePopover = false
    @State private var showMarkerPopover = false
    @State private var showLinkPopover = false
    @State private var showTablePopover = false

    private var isDarkCanvas: Bool {
        store.mapTheme.palette.resolved(
            customBackgroundHex: store.mapBackgroundHex,
            rainbowScheme: store.mapRainbowScheme,
            branchColorMode: store.mapBranchColorMode
        ).isDark
    }

    private var activeInk: Color {
        isDarkCanvas ? Color.white : Color(red: 0.08, green: 0.08, blue: 0.09)
    }

    private var activeOnInk: Color {
        isDarkCanvas ? Color(red: 0.08, green: 0.08, blue: 0.09) : Color.white
    }

    private var wellBackground: Color {
        isDarkCanvas ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
    }

    /// Single shared border color & thickness used across `编辑`, `文字样式`, `备注`, `制卡`, `贴纸`, and tool groups!
    private var uniformBorderColor: Color {
        isDarkCanvas ? Color.white.opacity(0.20) : Color.black.opacity(0.14)
    }

    private static let capsuleHeight: CGFloat = 34

    var body: some View {
        if multiSelected.count > 1 {
            multiSelectDock
        } else {
            singleNodeDock
        }
    }

    // MARK: Marquee Multi-Selection Linked Bar (`image3.png`)

    private var multiSelectDock: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Label("已选 \(multiSelected.count) 项", systemImage: "selection.pin.in.out")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(hex: 0x2AA8F2))
                Button("取消") {
                    onCancelModes()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            HStack(spacing: 5) {
                uniformActionCapsule(
                    title: "外框描述",
                    symbol: "rectangle.dashed",
                    isActive: false,
                    help: "为框选的节点添加虚线外框与标题描述"
                ) {
                    onGroupSelectedNodes(multiSelected, .boundary)
                }

                uniformActionCapsule(
                    title: "概要描述",
                    symbol: "curlybraces",
                    isActive: false,
                    help: "为框选的节点添加大括号概要总结"
                ) {
                    onGroupSelectedNodes(multiSelected, .summary)
                }

                uniformActionCapsule(
                    title: "批量制卡",
                    symbol: "rectangle.stack.badge.plus",
                    isActive: false,
                    help: "将所选节点一键批量转换为闪卡"
                ) {
                    onBatchMakeCardsForSelected(multiSelected)
                }

                Menu {
                    Section("批量文字颜色") {
                        Button("默认颜色") { store.setTextColor(nil, ids: multiSelected) }
                        ForEach(NodeColor.allCases, id: \.self) { c in
                            Button {
                                store.setTextColor(c, ids: multiSelected)
                            } label: {
                                Label { Text(c.title) } icon: { c.swatchImage }
                            }
                        }
                    }
                    Section("批量荧光高亮") {
                        Button("清除高亮") { store.setHighlight(nil, ids: multiSelected) }
                        ForEach(NodeColor.allCases, id: \.self) { h in
                            Button {
                                store.setHighlight(h, ids: multiSelected)
                            } label: {
                                Label { Text(h.title) } icon: { h.swatchImage }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("改色")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 9)
                    .frame(height: Self.capsuleHeight)
                    .background(Capsule().fill(wellBackground))
                    .overlay(Capsule().strokeBorder(uniformBorderColor, lineWidth: 0.95))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("批量修改所选节点颜色或高亮")

                Menu {
                    Button {
                        store.batchMoveNodes(multiSelected, toParentID: nil)
                        onCancelModes()
                    } label: {
                        Label("移至中心主题下", systemImage: "house")
                    }
                    Divider()
                    let moveTargets = Array(store.tree.nodes.values.filter { n in
                        guard let nid = n.id else { return false }
                        return !multiSelected.contains(nid)
                    }.prefix(25))
                    ForEach(moveTargets, id: \.id) { target in
                        if let tid = target.id {
                            Button {
                                store.batchMoveNodes(multiSelected, toParentID: tid)
                                onCancelModes()
                            } label: {
                                Text(String(InlineRichText.plainDisplayText(target.content).prefix(26)))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "arrow.right.arrow.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text("移动")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 9)
                    .frame(height: Self.capsuleHeight)
                    .background(Capsule().fill(wellBackground))
                    .overlay(Capsule().strokeBorder(uniformBorderColor, lineWidth: 0.95))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("将框选节点批量迁移至其他分支")

                Button {
                    showMarkerPopover.toggle()
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("贴纸")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 9)
                    .frame(height: Self.capsuleHeight)
                    .background(Capsule().fill(wellBackground))
                    .overlay(Capsule().strokeBorder(uniformBorderColor, lineWidth: 0.95))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showMarkerPopover) {
                    NodeMarkersPopover(store: store, nodeIDs: multiSelected)
                }

                Button(role: .destructive) {
                    onDeleteSelectedNodes(multiSelected)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.red)
                        .frame(width: Self.capsuleHeight, height: Self.capsuleHeight)
                        .background(Circle().fill(wellBackground))
                        .overlay(Circle().strokeBorder(uniformBorderColor, lineWidth: 0.95))
                }
                .buttonStyle(.plain)
                .help("删除所选节点")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .nativeGlassSurface(
            in: RoundedRectangle(cornerRadius: 22, style: .continuous),
            interactive: true,
            overDarkCanvas: isDarkCanvas
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    // MARK: Single-Node 2-Row Non-Scrolling Floating Palette (`image7.jpeg`)

    private var singleNodeDock: some View {
        let node = selected.flatMap { store.tree[$0] }
        let hasCard = (node?.qaCardMode ?? QACardMode.none) != QACardMode.none
        let hasMarker = !(node?.markerList.isEmpty ?? true)

        let row = HStack(spacing: 5) {
            uniformActionCapsule(
                title: hasCard ? "已制卡" : "制卡",
                symbol: hasCard ? "rectangle.stack.fill" : "rectangle.stack.badge.plus",
                isActive: hasCard,
                disabled: selected == nil,
                help: "将此节点及其下属分支制作成闪卡 (⌘K)"
            ) {
                if let selected { store.toggleBranchCard(selected) }
            }

            Button {
                showMarkerPopover.toggle()
            } label: {
                capsuleSurface(
                    title: "贴纸",
                    symbol: hasMarker ? "face.smiling.inverse" : "face.smiling",
                    isActive: hasMarker,
                    disabled: selected == nil
                )
            }
            .buttonStyle(.plain)
            .disabled(selected == nil)
            .popover(isPresented: $showMarkerPopover) {
                if let selected {
                    NodeMarkersPopover(store: store, nodeID: selected)
                }
            }
            .help("添加九色旗标、符号与趣味贴纸")

            HStack(spacing: 1) {
                compactIconTool(
                    symbol: (node?.isTodo == true) ? "checkmark.square.fill" : "checkmark.square",
                    isActive: node?.isTodo == true,
                    disabled: selected == nil,
                    help: "将此节点设为待办事项（与首页待办清单双向同步）"
                ) {
                    if let selected { store.toggleNodeTodo(selected) }
                }

                Button {
                    showLinkPopover = true
                } label: {
                    let hasLink = (node?.linkURL?.isEmpty == false)
                    iconCircle(symbol: "link", isActive: hasLink, disabled: selected == nil)
                }
                .buttonStyle(.plain)
                .disabled(selected == nil)
                .sheet(isPresented: $showLinkPopover) {
                    if let selected {
                        NodeLinkEditorPopover(store: store, nodeID: selected)
                    }
                }
                .help("为节点添加网页或文档链接")

                Button {
                    showTablePopover = true
                } label: {
                    let hasTable = (node?.nodeTable != nil)
                    iconCircle(symbol: "tablecells", isActive: hasTable, disabled: selected == nil)
                }
                .buttonStyle(.plain)
                .disabled(selected == nil)
                .sheet(isPresented: $showTablePopover) {
                    if let selected {
                        NodeTableEditorPopover(store: store, nodeID: selected)
                    }
                }
                .help("在节点内插入或编辑表格")

                compactIconTool(
                    symbol: "photo",
                    isActive: false,
                    disabled: selected == nil,
                    help: "插入节点图片"
                ) {
                    if let selected { onPickImage(selected) }
                }

                Menu {
                    NodeNumberingMenu(store: store, targetID: selected ?? store.hoisted)
                } label: {
                    let numbered = (node?.numbering ?? NodeNumbering.none) != NodeNumbering.none
                    iconCircle(symbol: "list.number", isActive: numbered, disabled: false)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .help("同级或下属子主题编号")

                compactIconTool(
                    symbol: "point.topleft.down.curvedto.point.bottomright.up",
                    isActive: isLinkingArrow,
                    disabled: selected == nil && !isLinkingArrow,
                    help: "添加跨分支箭头引用"
                ) {
                    if isLinkingArrow {
                        onCancelModes()
                    } else if let selected {
                        onStartArrowLink(selected)
                    }
                }

                compactIconTool(
                    symbol: "selection.pin.in.out",
                    isActive: isBoxSelecting,
                    disabled: false,
                    help: "拖拽蓝色选框圈选多个节点（联动外框描述/概要描述/批量制卡）"
                ) {
                    onToggleBoxSelect()
                }

                Menu {
                    if let selected {
                        Button {
                            onGroupCurrentBranch(selected)
                        } label: {
                            Label("为当前分支添加外框描述", systemImage: "rectangle.dashed")
                        }
                        Button {
                            onCreateSummaryBrace(selected)
                        } label: {
                            Label("为当前分支添加概要描述", systemImage: "curlybraces")
                        }
                    }
                    Button {
                        onToggleBoxSelect()
                    } label: {
                        Label(
                            isBoxSelecting ? "退出拖拽框选模式" : "拖拽框选多个节点添加外框/概要",
                            systemImage: "selection.pin.in.out"
                        )
                    }
                } label: {
                    iconCircle(symbol: "curlybraces", isActive: false, disabled: false)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .help("添加外框描述或大括号概要描述")

                compactIconTool(
                    symbol: "trash",
                    isActive: false,
                    disabled: selected == nil,
                    help: "删除选中节点及其子节点 (Delete)"
                ) {
                    if let selected { onDelete(selected) }
                }
            }
            .padding(.horizontal, 5)
            .frame(height: Self.capsuleHeight)
            .background(Capsule().fill(wellBackground))
            .overlay(Capsule().strokeBorder(uniformBorderColor, lineWidth: 0.95))

            Button {
                store.isPresentingAppearanceInspector.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(store.isPresentingAppearanceInspector ? activeOnInk : Color.primary)
                    .frame(width: Self.capsuleHeight, height: Self.capsuleHeight)
                    .background(Circle().fill(store.isPresentingAppearanceInspector ? activeInk : wellBackground))
                    .overlay(Circle().strokeBorder(uniformBorderColor, lineWidth: 0.95))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("展开或收起导图「结构 / 配色」面板")
        }

        return Group {
            #if os(iOS)
            ScrollView(.horizontal, showsIndicators: false) {
                row
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .fixedSize(horizontal: false, vertical: true)
            #else
            row
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            #endif
        }
        .onChange(of: selected) { _, newValue in
            if newValue == nil && showStylePopover {
                showStylePopover = false
            }
        }
        .nativeGlassSurface(
            in: RoundedRectangle(cornerRadius: 22, style: .continuous),
            interactive: true,
            overDarkCanvas: isDarkCanvas
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    // MARK: Uniform Geometry Building Blocks

    private func capsuleSurface(
        title: String,
        symbol: String,
        isActive: Bool,
        isSubtleHighlighted: Bool = false,
        disabled: Bool
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(disabled ? Color.secondary.opacity(0.42) : (isActive ? activeOnInk : Color.primary))
        .padding(.horizontal, 10)
        .frame(height: Self.capsuleHeight)
        .background {
            if isActive && !disabled {
                Capsule().fill(activeInk)
            } else if isSubtleHighlighted && !disabled {
                Capsule().fill(isDarkCanvas ? Color.white.opacity(0.15) : Color.black.opacity(0.09))
            } else {
                Capsule().fill(wellBackground)
            }
        }
        .overlay {
            Capsule()
                .strokeBorder(isActive && !disabled ? activeInk : uniformBorderColor, lineWidth: 0.95)
        }
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Capsule())
    }

    private func uniformActionCapsule(
        title: String,
        symbol: String,
        isActive: Bool,
        isSubtleHighlighted: Bool = false,
        disabled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            capsuleSurface(
                title: title,
                symbol: symbol,
                isActive: isActive,
                isSubtleHighlighted: isSubtleHighlighted,
                disabled: disabled
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private func inlineStyleToggle(
        symbol: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            iconCircle(symbol: symbol, isActive: active, disabled: selected == nil)
        }
        .buttonStyle(.plain)
        .disabled(selected == nil)
        .help(help)
    }

    private func compactIconTool(
        symbol: String,
        isActive: Bool,
        disabled: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            iconCircle(symbol: symbol, isActive: isActive, disabled: disabled)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private func iconCircle(symbol: String, isActive: Bool, disabled: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: isActive ? .bold : .semibold))
            .foregroundStyle(disabled ? Color.secondary.opacity(0.42) : (isActive ? activeOnInk : Color.primary))
            .frame(width: 27, height: 26)
            .background {
                if isActive && !disabled {
                    Circle().fill(activeInk)
                }
            }
            .contentShape(Rectangle())
    }
}

// MARK: - Node Link Editor Popover

struct NodeLinkEditorPopover: View {
    let store: DocumentStore
    let nodeID: RowID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var urlText = ""
    @State private var titleText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("添加链接", systemImage: "link")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let existing = store.tree[nodeID]?.linkURL,
                   let url = resolvedURL(from: existing) {
                    Button {
                        openURL(url)
                    } label: {
                        Label("打开", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("链接地址")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("https://example.com", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("显示名称（可选）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("例如：参考资料", text: $titleText)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                if store.tree[nodeID]?.linkURL != nil {
                    Button("移除链接", role: .destructive) {
                        store.setNodeLink(nodeID, url: nil, title: nil)
                        dismiss()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("保存") {
                    let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        store.setNodeLink(nodeID, url: nil, title: nil)
                        dismiss()
                        return
                    }
                    let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
                    store.setNodeLink(nodeID, url: normalized, title: titleText)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear {
            urlText = store.tree[nodeID]?.linkURL ?? ""
            titleText = store.tree[nodeID]?.linkTitle ?? ""
        }
    }

    private func resolvedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)")
    }
}

// MARK: - Node Inline Table Editor Popover

struct NodeTableEditorPopover: View {
    let store: DocumentStore
    let nodeID: RowID

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [[String]] = [
        ["列 1", "列 2"],
        ["", ""]
    ]
    @State private var activeCell: (row: Int, col: Int) = (0, 0)

    private var colCount: Int {
        max(1, rows.map(\.count).max() ?? 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("编辑节点表格", systemImage: "tablecells")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(rows.count) 行 × \(colCount) 列")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Button("+ 行") {
                    guard rows.count < 8 else { return }
                    rows.append(Array(repeating: "", count: colCount))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("- 行") {
                    guard rows.count > 1 else { return }
                    rows.removeLast()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(rows.count <= 1)

                Button("+ 列") {
                    guard colCount < 6 else { return }
                    for i in rows.indices {
                        rows[i].append(i == 0 ? "列 \(colCount + 1)" : "")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("- 列") {
                    guard colCount > 1 else { return }
                    for i in rows.indices where rows[i].count > 1 {
                        rows[i].removeLast()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(colCount <= 1)
            }

            // Cell text styling bar for active cell
            HStack(spacing: 5) {
                Text("单元格样式")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                cellStyleButton("B", tint: .primary, bold: true) {
                    applyStyleToActiveCell(.bold)
                }
                cellStyleButton("高亮", tint: Color(hex: 0xD97706)) {
                    applyStyleToActiveCell(.highlight)
                }
                cellStyleButton("红字", tint: Color(hex: 0xE53935)) {
                    applyStyleToActiveCell(.color(0xE53935))
                }
                cellStyleButton("蓝字", tint: Color(hex: 0x2563EB)) {
                    applyStyleToActiveCell(.color(0x2563EB))
                }
                cellStyleButton("绿字", tint: Color(hex: 0x10B981)) {
                    applyStyleToActiveCell(.color(0x10B981))
                }
                cellStyleButton("清除", tint: .secondary) {
                    clearActiveCellStyle()
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            ScrollView([.horizontal, .vertical]) {
                VStack(spacing: 4) {
                    ForEach(rows.indices, id: \.self) { r in
                        HStack(spacing: 4) {
                            ForEach(0..<colCount, id: \.self) { c in
                                let isSelected = activeCell.row == r && activeCell.col == c
                                TextField(r == 0 ? "表头" : "内容", text: cellBinding(row: r, col: c))
                                    .font(r == 0 ? .caption.weight(.semibold) : .caption)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 90)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.2)
                                    )
                                    .onTapGesture {
                                        activeCell = (r, c)
                                    }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 220)

            HStack {
                if store.tree[nodeID]?.nodeTable != nil {
                    Button("移除表格", role: .destructive) {
                        store.setNodeTable(nodeID, table: nil)
                        dismiss()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("保存") {
                    let normalized = rows.map { row -> [String] in
                        var padded = row
                        while padded.count < colCount { padded.append("") }
                        return padded
                    }
                    store.setNodeTable(nodeID, table: MindMapNodeTable(rows: normalized))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(minWidth: 360)
        .onAppear {
            if let existing = store.tree[nodeID]?.nodeTable, !existing.isEmpty {
                rows = existing.rows
            }
        }
    }

    private func cellStyleButton(_ title: String, tint: Color, bold: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: bold ? .heavy : .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(tint.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func applyStyleToActiveCell(_ style: InlineRichStyleKind) {
        let r = activeCell.row
        let c = activeCell.col
        guard rows.indices.contains(r) else { return }
        while rows[r].count <= c { rows[r].append("") }
        let cur = rows[r][c]
        guard !cur.isEmpty else { return }
        rows[r][c] = InlineRichText.applyStyle(style, to: cur, utf16Range: nil).newText
    }

    private func clearActiveCellStyle() {
        let r = activeCell.row
        let c = activeCell.col
        guard rows.indices.contains(r), rows[r].indices.contains(c) else { return }
        rows[r][c] = InlineRichText.plainDisplayText(rows[r][c])
    }

    private func cellBinding(row: Int, col: Int) -> Binding<String> {
        Binding(
            get: {
                guard rows.indices.contains(row), rows[row].indices.contains(col) else { return "" }
                return rows[row][col]
            },
            set: { newValue in
                guard rows.indices.contains(row) else { return }
                while rows[row].count <= col { rows[row].append("") }
                rows[row][col] = newValue
                activeCell = (row, col)
            }
        )
    }
}

