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

private struct InlineNodeStyleDrawer: View {
    let store: DocumentStore
    let nodeIDs: [RowID]
    let isDarkCanvas: Bool

    private var node: OutlineNode? { nodeIDs.first.flatMap { store.tree[$0] } }

    var body: some View {
        let node = node
        let dividerColor = isDarkCanvas ? Color.white.opacity(0.14) : Color.black.opacity(0.10)

        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.75)

            // Row 1: Text color swatches
            HStack(spacing: 7) {
                Text("文字")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)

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

            // Row 3: Compact node width & clear formatting
            HStack(spacing: 8) {
                Text("宽度")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { Double(node?.customWidth ?? 220) },
                        set: { store.setCustomWidth(Int($0.rounded()), ids: nodeIDs) }
                    ),
                    in: Double(NodeWidth.min)...Double(NodeWidth.max),
                    step: 10
                )
                .controlSize(.mini)

                if let w = node?.customWidth {
                    Button("\(w)pt·自动") {
                        store.setCustomWidth(nil, ids: nodeIDs)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                }

                Button {
                    store.clearFormatting(ids: nodeIDs)
                    store.setCustomWidth(nil, ids: nodeIDs)
                } label: {
                    Image(systemName: "eraser")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help("清除文字样式与自定义宽度")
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
        case status = "标旗·进度"
        case symbols = "缤纷符号"
        case stickers = "精选贴纸"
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
        let sevenCols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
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

            switch tab {
            case .status:
                markerSection(title: "七彩圆标", items: NodeMarker.colorDots, columns: sevenCols, active: active)
                markerSection(title: "优先级 (1–7)", items: NodeMarker.priorities, columns: sevenCols, active: active)
                markerSection(title: "任务进度", items: NodeMarker.progresses, columns: sevenCols, active: active)
                markerSection(title: "七彩旗帜", items: NodeMarker.flags, columns: sevenCols, active: active)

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
        .padding(14)
        .frame(width: 298)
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
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Label("已框选 \(multiSelected.count) 个节点", systemImage: "selection.pin.in.out")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(hex: 0x2AA8F2))
                Spacer(minLength: 6)
                Button("取消选择") {
                    onCancelModes()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            HStack(spacing: 6) {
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
        let hasNote = node?.hasNote == true
        let hasMarker = !(node?.markerList.isEmpty ?? true)
        let heading = node?.heading ?? 0
        let textStyle = node?.textStyle ?? []
        let activeSwatchColor = node?.textColor?.color ?? node?.highlight?.color

        return VStack(spacing: 6) {
            // ROW 1: 子级 · 同级 · 备注 · 制卡 · 贴纸 · 样式 (ALL sharing identical 34pt capsule height & 0.95pt border!)
            HStack(spacing: 5) {
                uniformActionCapsule(
                    title: "子级",
                    symbol: "arrow.turn.down.right",
                    isActive: false,
                    disabled: selected == nil && !isRootSelected,
                    help: "添加子主题 (Tab)"
                ) {
                    onAddChild()
                }

                if selected != nil {
                    uniformActionCapsule(
                        title: "同级",
                        symbol: "return",
                        isActive: false,
                        disabled: selected == nil,
                        help: "在下方插入同级主题 (Return)"
                    ) {
                        onAddSiblingAfter()
                    }
                }

                uniformActionCapsule(
                    title: "备注",
                    symbol: hasNote || isEditingNoteInline ? "note.text" : "note.text.badge.plus",
                    isActive: isEditingNoteInline,
                    isSubtleHighlighted: hasNote && !isEditingNoteInline,
                    disabled: selected == nil,
                    help: "直接在导图节点内编辑备注 (⇧Return)"
                ) {
                    if let selected { onToggleInlineNote(selected) }
                }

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
                .help("添加七彩符号、优先级、进度与趣味贴纸")

                Button {
                    store.isPresentingAppearanceInspector = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: Self.capsuleHeight, height: Self.capsuleHeight)
                        .background(Circle().fill(wellBackground))
                        .overlay(Circle().strokeBorder(uniformBorderColor, lineWidth: 0.95))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("打开导图「结构 / 配色」面板")
            }

            // ROW 2: [文字样式: T · B · I · U · 同心圆色标] + [插图 · 序号 · 连线 · 框选 · 概要 · 删除]
            // Both groups share the EXACT SAME 34pt capsule height and 0.95pt border as Row 1!
            HStack(spacing: 6) {
                HStack(spacing: 1) {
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
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(selected == nil ? Color.secondary.opacity(0.45) : (heading > 0 ? activeOnInk : Color.primary))
                            .frame(width: 27, height: 26)
                            .background {
                                if heading > 0 && selected != nil {
                                    Circle().fill(activeInk)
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

                    // Concentric Double-Circle Color Button (`同心圆样式`) — expands inline drawer directly below Row 2
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            showStylePopover.toggle()
                        }
                    } label: {
                        ConcentricColorSwatchView(
                            activeColor: activeSwatchColor,
                            fallbackColor: selected == nil ? Color.secondary.opacity(0.4) : Color.primary
                        )
                        .background {
                            if showStylePopover && selected != nil {
                                Circle().fill(isDarkCanvas ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
                            }
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selected == nil)
                    .help("展开或收起文字颜色、高亮与节点宽度")
                }
                .padding(.horizontal, 5)
                .frame(height: Self.capsuleHeight)
                .background(Capsule().fill(wellBackground))
                .overlay(Capsule().strokeBorder(uniformBorderColor, lineWidth: 0.95))

                HStack(spacing: 1) {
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
            }

            if showStylePopover, let selected {
                InlineNodeStyleDrawer(
                    store: store,
                    nodeIDs: [selected],
                    isDarkCanvas: isDarkCanvas
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onChange(of: selected) { _, newValue in
            if newValue == nil && showStylePopover {
                showStylePopover = false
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
