import CoreGraphics
import MindAnkiCore
import SwiftUI

// MARK: - 12-Direction Collision-Flipping & Clamping Popover Engine

enum MindMapPopoverPlacement: String, CaseIterable, Sendable, Equatable {
    case top
    case bottom
    case left
    case right
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case leftTop
    case leftBottom
    case rightTop
    case rightBottom

    var flippedVertically: MindMapPopoverPlacement {
        switch self {
        case .top: .bottom
        case .bottom: .top
        case .topLeft: .bottomLeft
        case .bottomLeft: .topLeft
        case .topRight: .bottomRight
        case .bottomRight: .topRight
        default: self
        }
    }

    var flippedHorizontally: MindMapPopoverPlacement {
        switch self {
        case .left: .right
        case .right: .left
        case .topLeft: .topRight
        case .topRight: .topLeft
        case .bottomLeft: .bottomRight
        case .bottomRight: .bottomLeft
        case .leftTop: .rightTop
        case .rightTop: .leftTop
        case .leftBottom: .rightBottom
        case .rightBottom: .leftBottom
        default: self
        }
    }

    var isTopFamily: Bool {
        self == .top || self == .topLeft || self == .topRight
    }

    var isBottomFamily: Bool {
        self == .bottom || self == .bottomLeft || self == .bottomRight
    }
}

struct ResolvedMindMapPopoverPosition: Sendable, Equatable {
    var placement: MindMapPopoverPlacement
    /// Top-left origin of the floating toolbar inside the viewport.
    var origin: CGPoint
    /// Center point for SwiftUI `.position(...)`.
    var center: CGPoint
    /// Horizontal offset of the pointer arrow from `origin.x`.
    var arrowX: CGFloat
    /// Whether the pointer arrow sits on the bottom edge of the popover (pointing down to the node) or top edge.
    var arrowPointsDown: Bool
}

enum MindMapPopoverPositionEngine {
    /// Resolves 12-direction placement with automatic vertical/horizontal overflow flipping and horizontal screen-edge clamping.
    static func resolve(
        triggerRect: CGRect,
        popoverSize: CGSize,
        viewportSize: CGSize,
        safeTop: CGFloat = 14,
        safeBottom: CGFloat = 110,
        horizontalMargin: CGFloat = 10,
        preferred: MindMapPopoverPlacement = .top,
        marginOffset: CGFloat = 10,
        arrowPointAtCenter: Bool = false
    ) -> ResolvedMindMapPopoverPosition {
        let tipW = max(popoverSize.width, 40)
        let tipH = max(popoverSize.height, 28)
        let vw = max(viewportSize.width, tipW + horizontalMargin * 2)
        let vh = max(viewportSize.height, tipH + 40)

        func candidate(_ p: MindMapPopoverPlacement) -> CGPoint {
            switch p {
            case .top:
                CGPoint(x: triggerRect.midX - tipW * 0.5, y: triggerRect.minY - tipH - marginOffset)
            case .bottom:
                CGPoint(x: triggerRect.midX - tipW * 0.5, y: triggerRect.maxY + marginOffset)
            case .left:
                CGPoint(x: triggerRect.minX - tipW - marginOffset, y: triggerRect.midY - tipH * 0.5)
            case .right:
                CGPoint(x: triggerRect.maxX + marginOffset, y: triggerRect.midY - tipH * 0.5)
            case .topLeft:
                CGPoint(
                    x: arrowPointAtCenter ? (triggerRect.midX - 18) : triggerRect.minX,
                    y: triggerRect.minY - tipH - marginOffset
                )
            case .topRight:
                CGPoint(
                    x: arrowPointAtCenter ? (triggerRect.midX - (tipW - 18)) : (triggerRect.maxX - tipW),
                    y: triggerRect.minY - tipH - marginOffset
                )
            case .bottomLeft:
                CGPoint(
                    x: arrowPointAtCenter ? (triggerRect.midX - 18) : triggerRect.minX,
                    y: triggerRect.maxY + marginOffset
                )
            case .bottomRight:
                CGPoint(
                    x: arrowPointAtCenter ? (triggerRect.midX - (tipW - 18)) : (triggerRect.maxX - tipW),
                    y: triggerRect.maxY + marginOffset
                )
            case .leftTop:
                CGPoint(
                    x: triggerRect.minX - tipW - marginOffset,
                    y: arrowPointAtCenter ? (triggerRect.midY - 18) : triggerRect.minY
                )
            case .leftBottom:
                CGPoint(
                    x: triggerRect.minX - tipW - marginOffset,
                    y: arrowPointAtCenter ? (triggerRect.midY - (tipH - 18)) : (triggerRect.maxY - tipH)
                )
            case .rightTop:
                CGPoint(
                    x: triggerRect.maxX + marginOffset,
                    y: arrowPointAtCenter ? (triggerRect.midY - 18) : triggerRect.minY
                )
            case .rightBottom:
                CGPoint(
                    x: triggerRect.maxX + marginOffset,
                    y: arrowPointAtCenter ? (triggerRect.midY - (tipH - 18)) : (triggerRect.maxY - tipH)
                )
            }
        }

        var active = preferred
        let initial = candidate(preferred)

        // 1. Vertical overflow auto-flip (top <-> bottom)
        if initial.y < safeTop {
            active = active.flippedVertically
        } else if initial.y + tipH > vh - safeBottom {
            active = active.flippedVertically
        }

        // 2. Horizontal overflow auto-flip for side placements
        let afterVFlip = candidate(active)
        if !active.isTopFamily && !active.isBottomFamily {
            if afterVFlip.x < horizontalMargin {
                active = active.flippedHorizontally
            } else if afterVFlip.x + tipW > vw - horizontalMargin {
                active = active.flippedHorizontally
            }
        }

        var box = candidate(active)

        // 3. Horizontal & vertical viewport clamping so the floating toolbar never clips offscreen
        let minX = horizontalMargin
        let maxX = max(minX, vw - tipW - horizontalMargin)
        box.x = min(max(box.x, minX), maxX)

        let minY = safeTop
        let maxY = max(minY, vh - safeBottom - tipH)
        box.y = min(max(box.y, minY), maxY)

        let clampedArrowX = min(max(triggerRect.midX - box.x, 18), max(18, tipW - 18))
        return ResolvedMindMapPopoverPosition(
            placement: active,
            origin: CGPoint(x: floor(box.x), y: floor(box.y)),
            center: CGPoint(x: floor(box.x) + tipW * 0.5, y: floor(box.y) + tipH * 0.5),
            arrowX: clampedArrowX,
            arrowPointsDown: active.isTopFamily
        )
    }
}

// MARK: - Shared Floating Callout Container

private struct MindMapPopoverSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 1 && next.height > 1 {
            value = next
        }
    }
}

private struct MindMapPopoverPointerTriangle: Shape {
    let pointsDown: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if pointsDown {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        } else {
            p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        p.closeSubpath()
        return p
    }
}

struct MindMapAnchoredFloatingCallout<Content: View>: View {
    let triggerScreenRect: CGRect
    let viewportSize: CGSize
    var safeTop: CGFloat = 14
    var safeBottom: CGFloat = 116
    var preferredPlacement: MindMapPopoverPlacement = .top
    var isDarkCanvas: Bool
    var cornerRadius: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    @State private var measuredSize = CGSize(width: 228, height: 38)

    var body: some View {
        let resolved = MindMapPopoverPositionEngine.resolve(
            triggerRect: triggerScreenRect,
            popoverSize: measuredSize,
            viewportSize: viewportSize,
            safeTop: safeTop,
            safeBottom: safeBottom,
            preferred: preferredPlacement,
            marginOffset: 18
        )
        let surfaceBg = isDarkCanvas ? Color(hex: 0x262932) : Color(hex: 0x1F2229)
        let borderTint = Color.white.opacity(0.14)

        VStack(alignment: .leading, spacing: 0) {
            if !resolved.arrowPointsDown {
                MindMapPopoverPointerTriangle(pointsDown: false)
                    .fill(surfaceBg)
                    .frame(width: 11, height: 5.5)
                    .offset(x: max(12, resolved.arrowX - 5.5))
            }

            content()
                .padding(.horizontal, cornerRadius == nil ? 8 : 11)
                .padding(.vertical, cornerRadius == nil ? 5 : 9)
                .background {
                    if let cr = cornerRadius {
                        RoundedRectangle(cornerRadius: cr, style: .continuous).fill(surfaceBg)
                    } else {
                        Capsule(style: .continuous).fill(surfaceBg)
                    }
                }
                .overlay {
                    if let cr = cornerRadius {
                        RoundedRectangle(cornerRadius: cr, style: .continuous)
                            .strokeBorder(borderTint, lineWidth: 0.85)
                    } else {
                        Capsule(style: .continuous)
                            .strokeBorder(borderTint, lineWidth: 0.8)
                    }
                }

            if resolved.arrowPointsDown {
                MindMapPopoverPointerTriangle(pointsDown: true)
                    .fill(surfaceBg)
                    .frame(width: 11, height: 5.5)
                    .offset(x: max(12, resolved.arrowX - 5.5))
            }
        }
        .foregroundStyle(Color.white)
        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: MindMapPopoverSizeKey.self, value: geo.size)
            }
        )
        .onPreferenceChange(MindMapPopoverSizeKey.self) { newSize in
            if abs(newSize.width - measuredSize.width) > 1 || abs(newSize.height - measuredSize.height) > 1 {
                measuredSize = newSize
            }
        }
        .position(resolved.center)
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
    }
}

// MARK: - 1. Topic Node Floating Toolbar (`收起 / 展开 / 进入主题 / 编辑 / 备注 / •••`)

struct MindMapTopicFloatingToolbar: View {
    let store: DocumentStore
    let nodeID: RowID?
    let isVirtualRoot: Bool
    let triggerScreenRect: CGRect
    let viewportSize: CGSize
    let safeBottom: CGFloat
    let isDarkCanvas: Bool
    let onEditTitle: () -> Void
    let onEditNote: (RowID) -> Void
    let onAddChild: () -> Void
    let onAddSiblingBefore: (RowID) -> Void
    let onAddSiblingAfter: (RowID) -> Void
    let onPickImage: (RowID) -> Void
    let onStartArrow: (RowID) -> Void
    let onCreateBoundary: (RowID) -> Void
    let onCreateSummary: (RowID) -> Void
    let onCopyText: (String) -> Void
    let onCutBranch: (RowID) -> Void
    let onDeleteSingle: (RowID) -> Void
    let onDeleteBranch: (RowID) -> Void

    @State private var showColorPopover = false
    @State private var showMarkerPopover = false

    private var node: OutlineNode? {
        nodeID.flatMap { store.tree[$0] }
    }

    private var hasChildren: Bool {
        guard let nodeID else { return false }
        return store.tree.hasChildren(nodeID)
    }

    private var isCollapsed: Bool {
        node?.isCollapsed == true
    }

    var body: some View {
        MindMapAnchoredFloatingCallout(
            triggerScreenRect: triggerScreenRect,
            viewportSize: viewportSize,
            safeBottom: safeBottom,
            preferredPlacement: .top,
            isDarkCanvas: isDarkCanvas
        ) {
            HStack(spacing: 2) {
                if isVirtualRoot {
                    if store.hoisted != nil {
                        iconOnlyBarButton(icon: "arrow.uturn.backward", help: "返回上级主题") {
                            store.hoist(store.hoisted.flatMap { store.tree.parent(of: $0) })
                        }
                        barDivider
                    }
                    iconOnlyBarButton(icon: "character.cursor.ibeam", help: "编辑中心主题") {
                        onEditTitle()
                    }
                    barDivider
                    iconOnlyBarButton(icon: "plus", help: "添加子主题") {
                        onAddChild()
                    }
                } else if let id = nodeID {
                    let style = node?.textStyle ?? []
                    let heading = node?.heading ?? 0
                    let activeColor = node?.textColor
                    let activeHighlight = node?.highlight
                    let hasStyle = activeColor != nil || activeHighlight != nil
                    let numbered = (node?.numbering ?? NodeNumbering.none) != NodeNumbering.none
                    let hasMarker = !(node?.markerList.isEmpty ?? true)
                    let hasNote = !(node?.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    let isTodo = node?.isTodo == true
                    let hasCard = (node?.qaCardMode ?? QACardMode.none) != QACardMode.none

                    Menu {
                        ForEach(Array(NodeHeading.range), id: \.self) { level in
                            Button {
                                store.setHeading(level, ids: [id])
                            } label: {
                                if heading == level {
                                    Label(NodeHeading.title(level), systemImage: "checkmark")
                                } else {
                                    Text(NodeHeading.title(level))
                                }
                            }
                        }
                    } label: {
                        Text(heading > 0 ? "H\(heading)" : "T")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(heading > 0 ? Color(hex: 0x38BDF8) : Color.white)
                            .frame(width: 24, height: 24)
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help("标题字号 (H1-H4 / 正文)")

                    inlineFmtBtn("B", bold: true, active: style.contains(.bold)) { store.toggleStyle(.bold, ids: [id]) }
                        .help("加粗")
                    inlineFmtBtn("I", italic: true, active: style.contains(.italic)) { store.toggleStyle(.italic, ids: [id]) }
                        .help("斜体")
                    inlineFmtBtn("U", underline: true, active: style.contains(.underline)) { store.toggleStyle(.underline, ids: [id]) }
                        .help("下划线")
                    inlineFmtBtn("S", strike: true, active: style.contains(.strikethrough)) { store.toggleStyle(.strikethrough, ids: [id]) }
                        .help("删除线")

                    Button {
                        showColorPopover.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(activeColor?.color ?? Color.white.opacity(0.88))
                                .frame(width: 11, height: 11)
                                .overlay(
                                    Circle().strokeBorder(
                                        activeHighlight?.color ?? Color.white.opacity(0.36),
                                        lineWidth: activeHighlight == nil ? 0.9 : 2.1
                                    )
                                )
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.75))
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill((showColorPopover || hasStyle) ? Color.white.opacity(0.16) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("文字颜色与背景高亮")
                    .popover(isPresented: $showColorPopover, arrowEdge: .bottom) {
                        InlineNodeStyleDrawer(
                            store: store,
                            nodeIDs: [id],
                            isDarkCanvas: false
                        )
                        .padding(14)
                        .frame(width: 344)
                        .background(Theme.cardBackground)
                        .presentationCompactAdaptation(.popover)
                    }

                    barDivider

                    // 1. 编号 (right after text color button)
                    Menu {
                        NodeNumberingMenu(store: store, targetID: id)
                    } label: {
                        Image(systemName: "list.number")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(numbered ? Color(hex: 0x38BDF8) : Color.white)
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help("同级或下属子主题编号排序")

                    // 2. 贴纸 (right after numbering)
                    Button {
                        showMarkerPopover.toggle()
                    } label: {
                        Image(systemName: hasMarker ? "face.smiling.inverse" : "face.smiling")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(hasMarker ? Color(hex: 0x38BDF8) : Color.white)
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("符号与趣味贴纸")
                    .popover(isPresented: $showMarkerPopover, arrowEdge: .bottom) {
                        NodeMarkersPopover(store: store, nodeID: id)
                            .presentationCompactAdaptation(.popover)
                    }

                    // 3. 备注
                    iconOnlyBarButton(
                        icon: "note.text",
                        tint: hasNote ? Color(hex: 0x38BDF8) : .white,
                        help: "编辑节点备注"
                    ) {
                        onEditNote(id)
                    }

                    // 4. 待办
                    iconOnlyBarButton(
                        icon: isTodo ? "checkmark.square.fill" : "checkmark.square",
                        tint: isTodo ? Color(hex: 0x38BDF8) : .white,
                        help: "设为待办事项（与首页待办同步）"
                    ) {
                        store.toggleNodeTodo(id)
                    }

                    // 5. 制卡 (right after todo)
                    iconOnlyBarButton(
                        icon: hasCard ? "rectangle.stack.fill" : "rectangle.stack.badge.plus",
                        tint: hasCard ? Color(hex: 0x38BDF8) : .white,
                        help: hasCard ? "已制卡（点击取消或切换）" : "将此节点及分支制作成闪卡 (⌘K)"
                    ) {
                        store.toggleBranchCard(id)
                    }

                    barDivider

                    // Native `•••` menu exposing command-filtered node operations
                        Menu {
                            Section("视图聚焦") {
                                if store.hoisted == id {
                                    Button {
                                        store.hoist(store.tree.parent(of: id))
                                    } label: {
                                        Label("退出主题聚焦", systemImage: "arrow.uturn.backward")
                                    }
                                } else {
                                    Button {
                                        store.hoist(id)
                                    } label: {
                                        Label("进入主题聚焦", systemImage: "arrow.down.right.and.arrow.up.left")
                                    }
                                }
                                if hasChildren {
                                    Button {
                                        store.toggleCollapsed(id)
                                    } label: {
                                        Label(
                                            isCollapsed ? "展开子节点" : "收起子节点",
                                            systemImage: isCollapsed ? "chevron.down.circle" : "chevron.right.circle"
                                        )
                                    }
                                }
                            }
                            Section("结构插入") {
                                Button {
                                    onAddChild()
                                } label: {
                                    Label("添加子主题", systemImage: "arrow.turn.down.right")
                                }
                                Button {
                                    onAddSiblingBefore(id)
                                } label: {
                                    Label("在上方插入同级主题", systemImage: "arrow.up.to.line")
                                }
                                Button {
                                    onAddSiblingAfter(id)
                            } label: {
                                Label("在下方插入同级主题", systemImage: "arrow.down.to.line")
                            }
                        }

                        Section("剪贴与克隆") {
                            Button {
                                onCopyText(ClozeRenderer.plainText(node?.content ?? ""))
                            } label: {
                                Label("复制主题文本", systemImage: "doc.on.doc")
                            }
                            Button {
                                onCutBranch(id)
                            } label: {
                                Label("剪切此分支", systemImage: "scissors")
                            }
                            Button {
                                store.duplicate(id)
                            } label: {
                                Label("克隆此分支", systemImage: "plus.square.on.square")
                            }
                        }

                        Section("增强与标注") {
                            Button {
                                store.toggleBranchCard(id)
                            } label: {
                                Label(
                                    (node?.qaCardMode ?? QACardMode.none) == QACardMode.none ? "设为导图闪卡" : "取消导图闪卡",
                                    systemImage: "rectangle.stack.badge.plus"
                                )
                            }
                            Button {
                                onPickImage(id)
                            } label: {
                                Label("插入图片…", systemImage: "photo.badge.plus")
                            }
                            Button {
                                onStartArrow(id)
                            } label: {
                                Label("引出跨分支连线…", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            }
                            Button {
                                onCreateSummary(id)
                            } label: {
                                Label("添加大括号概要", systemImage: "curlybraces")
                            }
                            Button {
                                onCreateBoundary(id)
                            } label: {
                                Label("添加虚线外框", systemImage: "rectangle.dashed")
                            }
                        }

                        Section {
                            if hasChildren {
                                Button {
                                    onDeleteSingle(id)
                                } label: {
                                    Label("仅删除当前节点（保留子级）", systemImage: "arrow.up.and.person.rectangle.portrait")
                                }
                            }
                            Button(role: .destructive) {
                                onDeleteBranch(id)
                            } label: {
                                Label(hasChildren ? "删除整棵分支" : "删除节点", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help("更多节点操作")

                    if hasChildren {
                        barDivider
                        iconOnlyBarButton(
                            icon: isCollapsed ? "chevron.down.circle" : "chevron.right.circle",
                            help: isCollapsed ? "展开子节点" : "收缩子节点"
                        ) {
                            store.toggleCollapsed(id)
                        }
                    }
                }
            }
        }
        .onChange(of: nodeID) { _, _ in
            showColorPopover = false
            showMarkerPopover = false
        }
    }

    private func iconOnlyBarButton(
        icon: String,
        tint: Color = .white,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func inlineFmtBtn(
        _ label: String,
        bold: Bool = false,
        italic: Bool = false,
        underline: Bool = false,
        strike: Bool = false,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12.5, weight: bold ? .heavy : .semibold, design: .serif))
                .italic(italic)
                .underline(underline)
                .strikethrough(strike)
                .foregroundStyle(active ? Color(hex: 0x38BDF8) : Color.white)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? Color.white.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var barDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 0.8, height: 14)
            .padding(.horizontal, 2)
    }
}

// MARK: - 2. Summary Brace / Boundary Inline Floating Toolbar & In-Place Editor (Zero Modal Jump!)

struct MindMapSummaryFloatingToolbar: View {
    let group: MindMapGroup
    let isEditingInline: Bool
    let triggerScreenRect: CGRect
    let viewportSize: CGSize
    let safeBottom: CGFloat
    let isDarkCanvas: Bool
    let onToggleInlineEdit: (Bool) -> Void
    let onUpdateGroup: (MindMapGroup) -> Void
    let onDelete: () -> Void

    @State private var draftTitle: String = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        MindMapAnchoredFloatingCallout(
            triggerScreenRect: triggerScreenRect,
            viewportSize: viewportSize,
            safeBottom: safeBottom,
            preferredPlacement: .top,
            isDarkCanvas: isDarkCanvas,
            cornerRadius: isEditingInline ? 16 : nil
        ) {
            if isEditingInline {
                inlineEditorContent
            } else {
                compactBarContent
            }
        }
        .onAppear {
            draftTitle = group.title
            if isEditingInline {
                DispatchQueue.main.async { titleFocused = true }
            }
        }
        .onChange(of: group.id) { _, _ in
            draftTitle = group.title
        }
        .onChange(of: isEditingInline) { _, editing in
            draftTitle = group.title
            if editing {
                DispatchQueue.main.async { titleFocused = true }
            } else {
                titleFocused = false
            }
        }
    }

    private var compactBarContent: some View {
        HStack(spacing: 3) {
            Button {
                onToggleInlineEdit(true)
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "character.cursor.ibeam")
                        .font(.system(size: 11, weight: .semibold))
                    Text("编辑")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            divider

            Menu {
                ForEach(NodeColor.allCases, id: \.self) { c in
                    Button {
                        var updated = group
                        updated.color = c
                        onUpdateGroup(updated)
                    } label: {
                        Label(group.color == c ? "✓ \(c.title)" : c.title, systemImage: "circle.fill")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(group.color.color)
                        .frame(width: 11, height: 11)
                    Text("颜色")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)

            divider

            Button(role: .destructive, action: onDelete) {
                HStack(spacing: 3) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .semibold))
                    Text("删除")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color(hex: 0xFF7B78))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
    }

    private var inlineEditorContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Row 1: Title TextField + Commit button
            HStack(spacing: 6) {
                Image(systemName: group.kind == .summary ? "curlybraces" : "rectangle.dashed")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(group.color.color)
                TextField(
                    group.kind == .summary ? "输入概要总结…" : "输入外框分组名称…",
                    text: $draftTitle
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.white)
                .focused($titleFocused)
                .onSubmit {
                    commitTitleAndClose()
                }
                .frame(minWidth: 136, maxWidth: 196)

                Button {
                    commitTitleAndClose()
                } label: {
                    Text("完成")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(hex: 0x1F2229))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
            }

            // Row 2: Kind switcher (`虚线外框` / `大括号概要`) + `包含子分支` toggle + Delete
            HStack(spacing: 6) {
                ForEach(MindMapGroup.Kind.allCases, id: \.self) { kind in
                    let active = group.kind == kind
                    Button {
                        var updated = group
                        updated.title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.kind = kind
                        onUpdateGroup(updated)
                    } label: {
                        Text(kind == .summary ? "大括号" : "虚线框")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(active ? Color(hex: 0x1F2229) : Color.white.opacity(0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(active ? Color.white : Color.white.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    var updated = group
                    updated.title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.includeSubtrees.toggle()
                    onUpdateGroup(updated)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: group.includeSubtrees ? "checkmark.square.fill" : "square")
                            .font(.system(size: 10.5))
                        Text("含子级")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 2)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFF7B78))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help("删除此标注")
            }

            // Row 3: 8 inline color dots
            HStack(spacing: 7) {
                ForEach(NodeColor.allCases, id: \.self) { c in
                    let selected = group.color == c
                    Button {
                        var updated = group
                        updated.title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.color = c
                        onUpdateGroup(updated)
                    } label: {
                        Circle()
                            .fill(c.color)
                            .frame(width: 16, height: 16)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(Color.white, lineWidth: 2)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 248, alignment: .leading)
    }

    private func commitTitleAndClose() {
        var updated = group
        updated.title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        onUpdateGroup(updated)
        onToggleInlineEdit(false)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 0.8, height: 14)
    }
}

// MARK: - 3. Free Connection Line Floating Toolbar (`编辑文字 / 重置弧度 / 颜色 / 删除连接线`)

struct MindMapConnectionFloatingToolbar: View {
    let relation: MindMapRelation
    let triggerScreenRect: CGRect
    let viewportSize: CGSize
    let safeBottom: CGFloat
    let isDarkCanvas: Bool
    let onEditLabel: () -> Void
    let onResetCurve: () -> Void
    let onChangeColor: (NodeColor) -> Void
    let onDelete: () -> Void

    var body: some View {
        MindMapAnchoredFloatingCallout(
            triggerScreenRect: triggerScreenRect,
            viewportSize: viewportSize,
            safeBottom: safeBottom,
            preferredPlacement: .bottom,
            isDarkCanvas: isDarkCanvas
        ) {
            HStack(spacing: 3) {
                Button(action: onEditLabel) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "character.cursor.ibeam")
                            .font(.system(size: 11, weight: .semibold))
                        Text("编辑")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)

                if relation.hasCustomControlPoints {
                    divider
                    Button(action: onResetCurve) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 11, weight: .semibold))
                            Text("重置弧度")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }

                divider

                Menu {
                    ForEach(NodeColor.allCases, id: \.self) { c in
                        Button {
                            onChangeColor(c)
                        } label: {
                            Label {
                                Text(relation.color == c ? "✓ \(c.title)" : c.title)
                            } icon: {
                                c.swatchImage
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(relation.color.color)
                            .frame(width: 11, height: 11)
                        Text("颜色")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)

                divider

                Button(role: .destructive, action: onDelete) {
                    HStack(spacing: 3) {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .semibold))
                        Text("删除")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: 0xFF7B78))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 0.8, height: 14)
    }
}

// MARK: - 4. Contextual Floating Text-Format Toolbar (`T / B / I / U / S / 颜色弹窗`)

struct MindMapTextFormatFloatingBar: View {
    let store: DocumentStore
    let nodeIDs: [RowID]
    let triggerScreenRect: CGRect
    let viewportSize: CGSize
    let safeBottom: CGFloat
    var preferredPlacement: MindMapPopoverPlacement = .bottom
    let isDarkCanvas: Bool

    @State private var showStylePopover = false

    private var primaryNode: OutlineNode? {
        nodeIDs.first.flatMap { store.tree[$0] }
    }

    var body: some View {
        let node = primaryNode
        let heading = node?.heading ?? 0
        let style = node?.textStyle ?? []
        let activeColor: NodeColor? = node?.textColor
        let activeHighlight: NodeColor? = node?.highlight
        let hasStyle = activeColor != nil || activeHighlight != nil || node?.customWidth != nil

        MindMapAnchoredFloatingCallout(
            triggerScreenRect: triggerScreenRect,
            viewportSize: viewportSize,
            safeBottom: safeBottom,
            preferredPlacement: preferredPlacement,
            isDarkCanvas: isDarkCanvas
        ) {
            HStack(spacing: 3) {
                Menu {
                    Button { store.setHeading(0, ids: nodeIDs) } label: {
                        Label(heading == 0 ? "✓ 正文" : "正文", systemImage: "textformat")
                    }
                    ForEach(1...4, id: \.self) { level in
                        Button { store.setHeading(level, ids: nodeIDs) } label: {
                            Label(heading == level ? "✓ 标题 \(level)" : "标题 \(level)", systemImage: "textformat.size")
                        }
                    }
                } label: {
                    Text(heading == 0 ? "T" : "H\(heading)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(heading > 0 ? Color(hex: 0x38BDF8) : Color.white)
                        .frame(minWidth: 26, minHeight: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(heading > 0 ? Color.white.opacity(0.14) : Color.clear)
                        )
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)

                divider

                fmtButton("B", bold: true, active: style.contains(.bold)) {
                    store.toggleStyle(.bold, ids: nodeIDs)
                }
                fmtButton("I", italic: true, active: style.contains(.italic)) {
                    store.toggleStyle(.italic, ids: nodeIDs)
                }
                fmtButton("U", underline: true, active: style.contains(.underline)) {
                    store.toggleStyle(.underline, ids: nodeIDs)
                }
                fmtButton("S", strike: true, active: style.contains(.strikethrough)) {
                    store.toggleStyle(.strikethrough, ids: nodeIDs)
                }

                divider

                Button {
                    showStylePopover.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(activeColor?.color ?? Color.white.opacity(0.82))
                            .frame(width: 11, height: 11)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        activeHighlight?.color ?? Color.white.opacity(0.28),
                                        lineWidth: activeHighlight == nil ? 0.8 : 2.0
                                    )
                            )
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.75))
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill((showStylePopover || hasStyle) ? Color.white.opacity(0.16) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showStylePopover, arrowEdge: .bottom) {
                    InlineNodeStyleDrawer(
                        store: store,
                        nodeIDs: nodeIDs,
                        isDarkCanvas: false
                    )
                    .padding(14)
                    .frame(width: 344)
                    .background(Theme.cardBackground)
                    .presentationCompactAdaptation(.popover)
                }
            }
        }
    }

    private func fmtButton(
        _ label: String,
        bold: Bool = false,
        italic: Bool = false,
        underline: Bool = false,
        strike: Bool = false,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12.5, weight: bold ? .heavy : .semibold, design: .serif))
                .italic(italic)
                .underline(underline)
                .strikethrough(strike)
                .foregroundStyle(active ? Color(hex: 0x38BDF8) : Color.white)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? Color.white.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 0.8, height: 14)
    }
}

// MARK: - 5. Floating Note Preview Popover (Triggered by tapping Note Badge when inline notes are hidden)

struct MindMapNotePreviewPopover: View {
    let noteText: String
    let isLocked: Bool
    let triggerScreenRect: CGRect
    let viewportSize: CGSize
    let safeBottom: CGFloat
    let isDarkCanvas: Bool
    let onEdit: () -> Void
    let onClose: () -> Void

    var body: some View {
        MindMapAnchoredFloatingCallout(
            triggerScreenRect: triggerScreenRect,
            viewportSize: viewportSize,
            safeBottom: safeBottom,
            preferredPlacement: .top,
            isDarkCanvas: isDarkCanvas,
            cornerRadius: 12
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "note.text")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x10B981))
                    Text("节点备注")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.78))
                    Spacer(minLength: 8)
                    if !isLocked {
                        Button(action: onEdit) {
                            Text("编辑")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x38BDF8))
                        }
                        .buttonStyle(.plain)
                    }
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }

                ScrollView {
                    if InlineRichText.containsInlineMarkup(noteText) {
                        let attr = MindMapAttributedTextCache.shared.attributedString(
                            for: noteText,
                            fontSize: 12.5,
                            isBold: false,
                            isSemibold: false,
                            isItalic: false,
                            isUnderline: false,
                            isStrike: false,
                            baseColor: Color.white.opacity(0.95),
                            colorHash: 991,
                            isDark: true
                        )
                        Text(attr)
                            .lineSpacing(5)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(noteText)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.95))
                            .lineSpacing(5)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: 180)
            }
            .frame(width: 268, alignment: .leading)
        }
    }
}

// MARK: - 6. Floating Flashcard Preview Popover (Triggered by tapping Orange Card Badge)

struct MindMapCardPreviewPopover: View {
    let frontText: String
    let frontMarkers: [NodeMarker]
    let branchItems: [BranchItem]
    let noteText: String
    let isBranchCard: Bool
    let masteryLevel: MasteryLevel
    let triggerScreenRect: CGRect
    let viewportSize: CGSize
    let safeBottom: CGFloat
    let isDarkCanvas: Bool
    let onClose: () -> Void

    @State private var showBack = false

    private var masteryLabel: (String, Color) {
        switch masteryLevel {
        case .mastered: ("已熟练", .green)
        case .learning: ("学习中", .blue)
        case .weak: ("待巩固", .orange)
        case .fresh: ("未学新卡", Color(hex: 0x38BDF8))
        case .noCards: ("闪卡", Color(hex: 0xFF6B2B))
        }
    }

    var body: some View {
        let badge = masteryLabel
        MindMapAnchoredFloatingCallout(
            triggerScreenRect: triggerScreenRect,
            viewportSize: viewportSize,
            safeBottom: safeBottom,
            preferredPlacement: .top,
            isDarkCanvas: isDarkCanvas,
            cornerRadius: 14
        ) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: (isBranchCard || !branchItems.isEmpty) ? "rectangle.stack.fill" : "rectangle.on.rectangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFF6B2B))
                    Text((isBranchCard || !branchItems.isEmpty) ? "分支卡片预览" : "卡片预览")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                    Text(badge.0)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badge.1.opacity(0.85), in: Capsule())
                    Spacer(minLength: 6)
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 5) {
                        if !frontMarkers.isEmpty {
                            HStack(spacing: 3) {
                                ForEach(frontMarkers, id: \.self) { m in
                                    NodeMarkerBadgeView(marker: m, size: 15)
                                }
                            }
                        }
                        Text(frontText.isEmpty ? "（无题干）" : frontText)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if showBack {
                        let previewMnemonic = MnemonicCodec.extract(from: noteText)
                        let cleanParentNote = MnemonicCodec.bodyWithoutMnemonic(from: noteText) ?? ""
                        Divider().background(Color.white.opacity(0.2))
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                // 0. Card mnemonic ALWAYS appears first on the back
                                if !previewMnemonic.isEmpty {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "lightbulb.fill")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(.orange)
                                            .padding(.top, 1.5)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("助记")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.orange)
                                            Text(previewMnemonic)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(Color.white.opacity(0.92))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.8)
                                    )
                                }

                                // 1. Node's own note framed with monochrome light fill + thin stroke
                                if !cleanParentNote.isEmpty {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("备注")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(Color.white.opacity(0.60))
                                        Text(
                                            MindMapAttributedTextCache.shared.attributedString(
                                                for: cleanParentNote,
                                                fontSize: 11.5,
                                                isBold: false,
                                                isSemibold: false,
                                                isItalic: false,
                                                isUnderline: false,
                                                isStrike: false,
                                                baseColor: Color.white.opacity(0.90),
                                                colorHash: 3,
                                                isDark: true
                                            )
                                        )
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                                    )
                                }

                                // 2. Followed by Child 1 -> Child 1 note -> Child 2 -> Child 2 note ...
                                if !branchItems.isEmpty {
                                    ForEach(Array(branchItems.enumerated()), id: \.offset) { _, item in
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(alignment: .center, spacing: 4) {
                                                Text("•")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(Color.white.opacity(0.55))
                                                if !item.markers.isEmpty {
                                                    HStack(spacing: 3) {
                                                        ForEach(item.markers, id: \.self) { m in
                                                            NodeMarkerBadgeView(marker: m, size: 13)
                                                        }
                                                    }
                                                }
                                                Text(
                                                    MindMapAttributedTextCache.shared.attributedString(
                                                        for: item.text,
                                                        fontSize: 12,
                                                        isBold: false,
                                                        isSemibold: false,
                                                        isItalic: false,
                                                        isUnderline: false,
                                                        isStrike: false,
                                                        baseColor: Color.white.opacity(0.92),
                                                        colorHash: 1,
                                                        isDark: true
                                                    )
                                                )
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            if let childNote = item.note?.trimmingCharacters(in: .whitespacesAndNewlines), !childNote.isEmpty {
                                                Text(
                                                    MindMapAttributedTextCache.shared.attributedString(
                                                        for: childNote,
                                                        fontSize: 11,
                                                        isBold: false,
                                                        isSemibold: false,
                                                        isItalic: false,
                                                        isUnderline: false,
                                                        isStrike: false,
                                                        baseColor: Color.white.opacity(0.76),
                                                        colorHash: 2,
                                                        isDark: true
                                                    )
                                                )
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 4)
                                                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                                )
                                                .padding(.leading, 12)
                                            }
                                        }
                                        .padding(.leading, CGFloat(min(item.depth, 4)) * 12)
                                    }
                                }
                                if branchItems.isEmpty && cleanParentNote.isEmpty && previewMnemonic.isEmpty {
                                    Text("（暂无备注或子分支答案）")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.white.opacity(0.6))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 176)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                HStack {
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(.snappy(duration: 0.16)) { showBack.toggle() }
                    } label: {
                        Label(showBack ? "收起预览" : "预览卡片", systemImage: showBack ? "chevron.up" : "rectangle.on.rectangle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .background(Color(hex: 0xFF6B2B), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 292, alignment: .leading)
        }
    }
}

// MARK: - 7. Snappy 120ms Hover Tooltip Modifier (macOS & iPadOS Pointer)

struct FastHoverTooltipModifier: ViewModifier {
    let text: String
    let edge: Edge
    @State private var isHovering = false
    @State private var showTip = false
    @State private var delayTask: Task<Void, Never>? = nil

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                isHovering = hovering
                delayTask?.cancel()
                if hovering {
                    delayTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        if !Task.isCancelled && isHovering {
                            withAnimation(.easeOut(duration: 0.12)) { showTip = true }
                        }
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.08)) { showTip = false }
                }
            }
            .overlay(alignment: alignmentForEdge) {
                if showTip {
                    Text(text)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.95))
                                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                        )
                        .offset(offsetForEdge)
                        .allowsHitTesting(false)
                        .zIndex(999)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
    }

    private var alignmentForEdge: Alignment {
        switch edge {
        case .leading: .trailing
        case .trailing: .leading
        case .top: .bottom
        case .bottom: .top
        }
    }

    private var offsetForEdge: CGSize {
        switch edge {
        case .leading: CGSize(width: -38, height: 0)
        case .trailing: CGSize(width: 38, height: 0)
        case .top: CGSize(width: 0, height: -34)
        case .bottom: CGSize(width: 0, height: 34)
        }
    }
}

extension View {
    func fastHoverTooltip(_ text: String, edge: Edge = .leading) -> some View {
        self.modifier(FastHoverTooltipModifier(text: text, edge: edge))
    }
}



