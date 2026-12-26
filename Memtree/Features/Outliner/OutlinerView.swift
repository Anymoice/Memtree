import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

private struct OutlinerActiveRowRectKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() {
            value = next
        }
    }
}

/// Outliner: infinite nesting, hoist/zoom with breadcrumbs, full keyboard
/// control (via `OutlineTextEditor`), zero-jump floating toolbar, framed notes, card badges and heat colours.
struct OutlinerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: DocumentStore

    @State private var activeRowRect: CGRect? = nil
    @State private var viewportSize: CGSize = .zero
    @State private var lastTappedNodeID: RowID? = nil
    @State private var wikiLinkTargetNodeID: RowID? = nil

    var body: some View {
        GeometryReader { outerGeo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if store.isLocked {
                            HStack(spacing: 6) {
                                Image(systemName: "lock.fill")
                                    .font(.caption.weight(.semibold))
                                Text("当前文档已锁定为只读模式")
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Button("解锁") {
                                    store.setLocked(false)
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderless)
                            }
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .padding(.bottom, 10)
                        }
                        header
                            .padding(.bottom, 10)
                            .disabled(store.isLocked)
                        ForEach(store.visibleRows) { row in
                            OutlineRowView(
                                store: store,
                                row: row,
                                database: app.database,
                                onUserTapRow: { tappedID in
                                    lastTappedNodeID = tappedID
                                },
                                onOpenWikiLink: { targetNodeID in
                                    Task {
                                        guard let db = app.database else { return }
                                        let loc = await Task.detached(priority: .userInitiated) {
                                            try? OutlineRepository(db).nodeLocation(nodeID: targetNodeID)
                                        }.value
                                        if let loc {
                                            app.open(loc.documentID, revealing: targetNodeID)
                                        }
                                    }
                                }
                            )
                            .id(row.id)
                            .disabled(store.isLocked)
                        }
                        if !store.isLocked {
                            addRowButton
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, 26)
                    .padding(.bottom, 64)
                    .frame(maxWidth: 860, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: store.focusRequest) { _, req in
                    guard let req else { return }
                    // Never yank the scroll position when the user directly clicked a visible row or note.
                    if lastTappedNodeID == req.nodeID {
                        lastTappedNodeID = nil
                        return
                    }
                    withAnimation(.easeOut(duration: 0.16)) { proxy.scrollTo(req.nodeID, anchor: .center) }
                }
                .onChange(of: store.focusedNodeID) { _, id in
                    if id == nil {
                        activeRowRect = nil
                    }
                    guard store.viewMode == .split, let id else { return }
                    if lastTappedNodeID == id {
                        lastTappedNodeID = nil
                        return
                    }
                    withAnimation(.easeOut(duration: 0.16)) { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .coordinateSpace(name: "outlinerViewportSpace")
            .onPreferenceChange(OutlinerActiveRowRectKey.self) { newRect in
                if activeRowRect != newRect {
                    activeRowRect = newRect
                }
            }
            .overlay {
                if !store.isLocked,
                   let focusedID = store.focusedNodeID,
                   store.tree[focusedID] != nil,
                   let rowRect = activeRowRect,
                   rowRect.maxY > 4,
                   rowRect.minY < outerGeo.size.height - 8 {
                    MindMapAnchoredFloatingCallout(
                        triggerScreenRect: CGRect(
                            x: rowRect.minX + 36,
                            y: rowRect.minY,
                            width: min(rowRect.width - 40, 380),
                            height: min(rowRect.height, 34)
                        ),
                        viewportSize: outerGeo.size,
                        safeTop: 8,
                        safeBottom: 24,
                        preferredPlacement: .topLeft,
                        isDarkCanvas: colorScheme == .dark
                    ) {
                        OutlinerUnifiedFloatingBar(
                            store: store,
                            nodeID: focusedID,
                            onOpenWikiLinkPicker: { wikiLinkTargetNodeID = focusedID }
                        )
                    }
                }
            }
            .onAppear { viewportSize = outerGeo.size }
            .onChange(of: outerGeo.size) { _, newSize in viewportSize = newSize }
        }
        .background(Theme.windowBackground)
        .sheet(isPresented: Binding(
            get: { wikiLinkTargetNodeID != nil },
            set: { if !$0 { wikiLinkTargetNodeID = nil } }
        )) {
            if let db = app.database, let targetID = wikiLinkTargetNodeID {
                WikiLinkPickerSheet(database: db, excludeNodeID: targetID) { candidate in
                    if !ActiveWYSIWYGEditorController.shared.send(
                        .insertWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                    ) {
                        let token = InlineRichText.makeWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                        var current = store.tree[targetID]?.content ?? ""
                        if current.hasSuffix("[[") {
                            current = String(current.dropLast(2)) + token
                        } else {
                            current += (current.isEmpty || current.hasSuffix(" ") ? "" : " ") + token
                        }
                        store.setContent(targetID, current)
                    }
                }
            }
        }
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
                    nodeID: hoisted, text: node.content, isTitle: true, isDark: colorScheme == .dark, placeholder: "未命名",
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
                    nodeID: -1, text: store.title, isTitle: true, isDark: colorScheme == .dark, placeholder: "文档标题",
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

/// One outline row: indent guides, 6-dot paragraph handle, collapse chevron, bullet (hoist), WYSIWYG editors, framed notes, clickable card badges.
struct OutlineRowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: DocumentStore
    let row: OutlineTree.Row
    let database: AppDatabase?
    let onUserTapRow: (RowID) -> Void
    let onOpenWikiLink: (RowID) -> Void
    @State private var isHovering = false
    @State private var isDropTarget = false
    @State private var showParagraphPopover = false
    @State private var showCardPreviewPopover = false

    private var id: RowID { row.id }
    private var node: OutlineNode? { store.tree[id] }
    private let indentWidth: CGFloat = 22

    private var isRowActive: Bool {
        store.focusedNodeID == id || store.focusRequest?.nodeID == id
    }

    private var shouldShowInlineNote: Bool {
        guard let node else { return false }
        if store.expandedNotes.contains(id) { return true }
        if isRowActive && store.focusRequest?.editNote == true { return true }
        return store.mapShowNotes && node.hasNote
    }

    var body: some View {
        if let node {
            HStack(alignment: .top, spacing: 0) {
                indentGuides
                paragraphHandleButton(node)
                chevron
                bullet(node)
                VStack(alignment: .leading, spacing: 4) {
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
                                .foregroundStyle(store.mapTheme.uiIconTint(for: colorScheme))
                                .padding(.top, 2)
                        }
                        if isRowActive {
                            OutlineTextEditor(
                                nodeID: id,
                                text: node.content,
                                isDark: colorScheme == .dark,
                                placeholder: "",
                                appearance: NodeAppearance(node: node),
                                focusRequest: store.focusRequest,
                                callbacks: contentCallbacks
                            )
                            .padding(.top, node.clampedHeading > 0 ? 2 : 0)
                        } else {
                            unfocusedContentDisplay(node)
                                .padding(.top, node.clampedHeading > 0 ? 2 : 0)
                        }
                        if node.hasNote && !shouldShowInlineNote {
                            Button {
                                onUserTapRow(id)
                                store.toggleNote(id)
                            } label: {
                                MapNoteIndicatorIcon(size: 16)
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 4)
                            .help("点击展开并编辑备注")
                        }
                        badges(node)
                    }
                    let wikiLinks = InlineRichText.extractWikiLinks(node.content + "\n" + (node.note ?? ""))
                    if !wikiLinks.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(Array(wikiLinks.prefix(4).enumerated()), id: \.offset) { _, link in
                                    Button {
                                        if let tid = link.targetNodeID {
                                            onOpenWikiLink(tid)
                                        }
                                    } label: {
                                        Label(String(link.title.prefix(16)), systemImage: "arrow.up.right.square.fill")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(Color.primary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .help("跳转至双链节点「\(link.title)」")
                                }
                            }
                        }
                    }
                    if shouldShowInlineNote {
                        framedNoteContainer(node)
                    }
                }
                .padding(.vertical, 4)
            }
            .padding(.trailing, 6)
            .background(rowBackground)
            .background {
                if store.focusedNodeID == id {
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: OutlinerActiveRowRectKey.self,
                            value: geo.frame(in: .named("outlinerViewportSpace"))
                        )
                    }
                }
            }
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

    /// Unified monochrome light-fill + hairline-stroke note frame shared 1:1 between active editing and display
    /// so clicking a note produces zero vertical/horizontal layout shift.
    @ViewBuilder
    private func framedNoteContainer(_ node: OutlineNode) -> some View {
        let fill = Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.038)
        let border = Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10)
        Group {
            if isRowActive {
                OutlineTextEditor(
                    nodeID: id,
                    text: node.note ?? "",
                    isNote: true,
                    isDark: colorScheme == .dark,
                    placeholder: "备注（问答卡的答案）",
                    focusRequest: store.focusRequest,
                    callbacks: noteCallbacks
                )
            } else {
                unfocusedNoteDisplay(node)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(border, lineWidth: 0.75)
        )
        .padding(.top, 2)
    }

    private func unfocusedContentDisplay(_ node: OutlineNode) -> some View {
        #if os(macOS)
        let baseSize: CGFloat = 14.5
        #else
        let baseSize: CGFloat = 16.5
        #endif
        let fontSize = baseSize + NodeHeading.sizeBoost(node.heading)
        let isBold = node.textStyle.contains(.bold)
        let isSemibold = !isBold && node.heading > 0
        let weight: Font.Weight = isBold ? .bold : (isSemibold ? .semibold : .regular)
        let fg: Color = node.textColor?.color ?? Color.primary
        let effectiveFg = node.isDone ? fg.opacity(0.5) : fg
        let isStrike = node.textStyle.contains(.strikethrough) || node.isDone

        return Group {
            if InlineRichText.containsInlineMarkup(node.content) {
                let attr = MindMapAttributedTextCache.shared.attributedString(
                    for: node.content,
                    fontSize: fontSize,
                    isBold: isBold,
                    isSemibold: isSemibold,
                    isItalic: node.textStyle.contains(.italic),
                    isUnderline: node.textStyle.contains(.underline),
                    isStrike: isStrike,
                    baseColor: effectiveFg,
                    colorHash: (node.textColor?.rawValue.hashValue ?? 0) &+ (node.isDone ? 1 : 0),
                    isDark: colorScheme == .dark
                )
                Text(attr)
            } else {
                let plain = ClozeRenderer.plainText(node.content)
                Text(plain.isEmpty ? " " : plain)
                    .font(.system(size: fontSize, weight: weight))
                    .italic(node.textStyle.contains(.italic))
                    .underline(node.textStyle.contains(.underline))
                    .strikethrough(isStrike)
                    .foregroundStyle(effectiveFg)
            }
        }
        .lineSpacing(3)
        .padding(.vertical, 2)
        .padding(.horizontal, node.highlight != nil ? 4 : 0)
        .background {
            if let hl = node.highlight {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(hl.color.opacity(0.22))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            onUserTapRow(id)
            store.focus(id, caret: .end)
        }
    }

    private func unfocusedNoteDisplay(_ node: OutlineNode) -> some View {
        #if os(macOS)
        let noteSize: CGFloat = 12.5
        #else
        let noteSize: CGFloat = 14.0
        #endif
        let noteText = node.note ?? ""
        return Group {
            if !noteText.isEmpty && InlineRichText.containsInlineMarkup(noteText) {
                let attr = MindMapAttributedTextCache.shared.attributedString(
                    for: noteText,
                    fontSize: noteSize,
                    isBold: false,
                    isSemibold: false,
                    isItalic: false,
                    isUnderline: false,
                    isStrike: false,
                    baseColor: Color.secondary,
                    colorHash: 777,
                    isDark: colorScheme == .dark
                )
                Text(attr)
            } else {
                Text(noteText.isEmpty ? "备注（问答卡的答案）" : noteText)
                    .font(.system(size: noteSize))
                    .foregroundStyle(noteText.isEmpty ? Color.secondary.opacity(0.5) : Color.secondary)
            }
        }
        .lineSpacing(5)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            onUserTapRow(id)
            store.focus(id, caret: .end, note: true)
        }
    }

    private var rowBackground: some View {
        let isActive = store.focusedNodeID == id || showParagraphPopover
        let accent = store.mapTheme.uiIconTint(for: colorScheme)
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isActive ? Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.032) : .clear)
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

    private var paragraphHandleOpacity: Double {
        if showParagraphPopover || store.focusedNodeID == id || isHovering {
            return 1.0
        }
        #if os(macOS)
        return 0.0
        #else
        return 0.38
        #endif
    }

    private func paragraphHandleButton(_ node: OutlineNode) -> some View {
        Button {
            onUserTapRow(id)
            store.focusedNodeID = id
            showParagraphPopover.toggle()
        } label: {
            SixDotGripIcon()
                .foregroundStyle(showParagraphPopover ? Color.primary : Color.secondary)
                .frame(width: 18, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(
                            (showParagraphPopover || isHovering)
                                ? Color.primary.opacity(0.10)
                                : Color.clear
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 1)
        .opacity(paragraphHandleOpacity)
        .help("文字标题与大纲级别")
        .popover(isPresented: $showParagraphPopover, arrowEdge: .leading) {
            OutlineParagraphPopover(
                store: store,
                nodeID: id,
                onDismiss: { showParagraphPopover = false }
            )
            .presentationCompactAdaptation(.popover)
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
            let tint: Color = store.heatmap ? level.color : store.mapTheme.uiIconTint(for: colorScheme)
            Button {
                showCardPreviewPopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    if node.qaCardMode != .none {
                        Pill(text: node.isBranchCard ? "分支卡" : "问答卡", systemImage: node.isBranchCard ? "rectangle.stack.fill" : "rectangle.on.rectangle", tint: tint)
                    }
                    let clozes = cards.filter { $0.cardType == .cloze }.count
                    if clozes > 0 {
                        Pill(text: "挖空\(clozes > 1 ? "×\(clozes)" : "")", systemImage: "rectangle.dashed", tint: store.heatmap ? tint : Theme.clozeOrange)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .fixedSize()
            .help("点击直接预览闪卡正反面")
            .popover(isPresented: $showCardPreviewPopover, arrowEdge: .trailing) {
                OutlineCardQuickPreviewPopover(
                    node: node,
                    branchItems: CardProjection.branch(of: id, in: store.tree, limit: 60).0,
                    mastery: level
                )
                .presentationCompactAdaptation(.popover)
            }
        }
    }

    // MARK: Callbacks

    private var contentCallbacks: OutlineEditorCallbacks {
        let store = store, id = id, onTap = onUserTapRow
        return OutlineEditorCallbacks(
            onChange: { text, isPaste, hadIME in store.setContent(id, text, isPaste: isPaste, hadIME: hadIME) },
            onReturn: { head, tail in store.split(id, head: head, tail: tail) },
            onToggleNote: {
                onTap(id)
                store.expandedNotes.insert(id)
                store.focus(id, caret: .end, note: true)
            },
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
        let store = store, id = id, onTap = onUserTapRow
        return OutlineEditorCallbacks(
            onChange: { text, isPaste, hadIME in store.setNote(id, text, isPaste: isPaste, hadIME: hadIME) },
            onToggleNote: {
                onTap(id)
                store.focus(id, caret: .end, note: false)
            },
            onBackspaceAtStart: { isEmpty in
                if isEmpty {
                    onTap(id)
                    store.expandedNotes.remove(id)
                    store.focus(id, caret: .end)
                }
            },
            onArrowUp: {
                onTap(id)
                store.focus(id, caret: .end)
            },
            onArrowDown: {
                if let n = store.tree.visibleSuccessor(of: id, hoisted: store.hoisted) { store.focus(n, caret: .start) }
            },
            onFocusChange: { focused in if focused { store.focusedNodeID = id } },
            onEscape: {
                onTap(id)
                store.focus(id, caret: .end, note: false)
            }
        )
    }
}

/// Compact flashcard front/back preview popover launched by tapping a card badge in Outliner.
private struct OutlineCardQuickPreviewPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    let node: OutlineNode
    let branchItems: [BranchItem]
    let mastery: MasteryLevel
    @State private var showBack = false

    private var splitNote: (mnemonic: String, body: String) {
        let raw = node.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard raw.contains("【助记】") else { return ("", raw) }
        var mnemonics: [String] = []
        var bodyLines: [String] = []
        for line in raw.components(separatedBy: .newlines) {
            if let r = line.range(of: "【助记】") {
                let before = String(line[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let after = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !before.isEmpty { bodyLines.append(before) }
                if !after.isEmpty { mnemonics.append(after) }
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                bodyLines.append(line)
            }
        }
        return (mnemonics.joined(separator: "；"), bodyLines.joined(separator: "\n"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(node.isBranchCard || !branchItems.isEmpty ? "分支卡预览" : "闪卡预览", systemImage: "rectangle.stack.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(mastery.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(mastery.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(mastery.color.opacity(0.14), in: Capsule())
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // Front
                    HStack(alignment: .top, spacing: 6) {
                        if !node.markerList.isEmpty {
                            HStack(spacing: 3) {
                                ForEach(node.markerList) { m in
                                    NodeMarkerBadgeView(marker: m, size: 15)
                                }
                            }
                            .padding(.top, 2)
                        }
                        Text(
                            MindMapAttributedTextCache.shared.attributedString(
                                for: node.content,
                                fontSize: 15,
                                isBold: true,
                                isSemibold: false,
                                isItalic: false,
                                isUnderline: false,
                                isStrike: false,
                                baseColor: .primary,
                                colorHash: 11,
                                isDark: colorScheme == .dark
                            )
                        )
                        .lineSpacing(3)
                    }

                    if showBack {
                        Divider()
                        let parts = splitNote
                        if !parts.mnemonic.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Label("助记", systemImage: "lightbulb.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.orange)
                                Text(parts.mnemonic)
                                    .font(.callout)
                                    .lineSpacing(4)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        if !parts.body.isEmpty {
                            Text(
                                MindMapAttributedTextCache.shared.attributedString(
                                    for: parts.body,
                                    fontSize: 13,
                                    isBold: false,
                                    isSemibold: false,
                                    isItalic: false,
                                    isUnderline: false,
                                    isStrike: false,
                                    baseColor: .primary.opacity(0.86),
                                    colorHash: 22,
                                    isDark: colorScheme == .dark
                                )
                            )
                            .lineSpacing(5)
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.11), lineWidth: 0.75)
                            )
                        }

                        if !branchItems.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(branchItems.enumerated()), id: \.offset) { _, item in
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(alignment: .top, spacing: 5) {
                                            Text("•")
                                                .foregroundStyle(.secondary)
                                            if !item.markers.isEmpty {
                                                HStack(spacing: 2) {
                                                    ForEach(item.markers) { m in
                                                        NodeMarkerBadgeView(marker: m, size: 13)
                                                    }
                                                }
                                                .padding(.top, 2)
                                            }
                                            Text(InlineRichText.plainDisplayText(item.text))
                                                .font(.callout)
                                                .lineSpacing(3)
                                        }
                                        if let itemNote = item.note?.trimmingCharacters(in: .whitespacesAndNewlines), !itemNote.isEmpty {
                                            Text(InlineRichText.plainDisplayText(itemNote))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineSpacing(4)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 5)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.11), lineWidth: 0.7)
                                                )
                                                .padding(.leading, 12)
                                        }
                                    }
                                    .padding(.leading, CGFloat(max(0, item.depth)) * 12)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 280)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showBack.toggle()
                }
            } label: {
                Text(showBack ? "收起背面" : "预览卡片")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.monoOnInk(colorScheme))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Theme.monoInk(colorScheme), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 320)
        .background(Theme.cardBackground)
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
            Section("七彩圆标") {
                ForEach(NodeMarker.colorDots) { m in
                    Button {
                        store.toggleMarker(m, ids: [nodeID])
                    } label: {
                        Label(m.title, systemImage: active.contains(m) ? "checkmark" : m.systemImage)
                    }
                }
            }
            Section("优先级 (1–7)") {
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
            Section("七彩旗帜") {
                ForEach(NodeMarker.flags) { m in
                    Button {
                        store.toggleMarker(m, ids: [nodeID])
                    } label: {
                        Label(m.title, systemImage: active.contains(m) ? "checkmark" : m.systemImage)
                    }
                }
            }
            Section("缤纷符号") {
                ForEach(NodeMarker.symbols) { m in
                    Button {
                        store.toggleMarker(m, ids: [nodeID])
                    } label: {
                        Label(m.title, systemImage: active.contains(m) ? "checkmark" : m.systemImage)
                    }
                }
            }
            Section("趣味贴纸") {
                ForEach(NodeMarker.stickers) { m in
                    Button {
                        store.toggleMarker(m, ids: [nodeID])
                    } label: {
                        let prefix = m.stickerEmoji.map { "\($0) " } ?? ""
                        Label(prefix + m.title.replacingOccurrences(of: "贴纸：", with: ""), systemImage: active.contains(m) ? "checkmark" : m.systemImage)
                    }
                }
            }
            if !active.isEmpty {
                Divider()
                Button("清除全部符号与贴纸", role: .destructive) {
                    store.clearMarkers(ids: [nodeID])
                }
            }
        } label: {
            Label("符号与贴纸", systemImage: "face.smiling")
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

// MARK: - Outliner 6-Dot Paragraph Handle & Floating Heading / Hierarchy Popover

/// Crisp 2×3 vertical six-dot grip icon (`⋮⋮`) shown beside each outline row.
private struct SixDotGripIcon: View {
    var body: some View {
        VStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2.5) {
                    Circle().frame(width: 3, height: 3)
                    Circle().frame(width: 3, height: 3)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Compact floating paragraph popover (`T` / `H1`–`H4`, outline indent/outdent/reorder/code,
/// `段落布局` menu, and one-tap clear formatting).
private struct OutlineParagraphPopover: View {
    @Bindable var store: DocumentStore
    let nodeID: RowID
    let onDismiss: () -> Void

    private var node: OutlineNode? { store.tree[nodeID] }

    private var canOutdent: Bool {
        guard store.tree[nodeID] != nil else { return false }
        return store.tree.parent(of: nodeID) != store.hoisted
    }

    private var canIndent: Bool {
        let sibs = store.tree.siblings(of: nodeID)
        guard let idx = sibs.firstIndex(of: nodeID) else { return false }
        return idx > 0
    }

    var body: some View {
        let currentHeading = node?.clampedHeading ?? 0
        let activeStyles = node?.textStyle ?? []
        let hasNoteOpen = (node?.hasNote == true) || store.expandedNotes.contains(nodeID)

        VStack(alignment: .leading, spacing: 8) {
            // Row 1: Text & Heading Level (T / H1 / H2 / H3 / H4)
            HStack(spacing: 4) {
                ForEach(Array(NodeHeading.range), id: \.self) { level in
                    let isSelected = currentHeading == level
                    Button {
                        store.setHeading(level, ids: [nodeID])
                    } label: {
                        headingGlyph(level: level)
                            .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.78))
                            .frame(width: 36, height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(0.13) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(NodeHeading.title(level))
                }
            }

            // Row 2: Outline hierarchy level (Outdent / Indent / Move Up / Move Down) & Note toggle
            HStack(spacing: 4) {
                popoverIconButton(
                    systemImage: "decrease.indent",
                    help: "提升大纲级别（反缩进 Shift+Tab）",
                    isActive: false,
                    isDisabled: !canOutdent
                ) {
                    store.outdent(nodeID)
                }

                popoverIconButton(
                    systemImage: "increase.indent",
                    help: "降低大纲级别（缩进为子级 Tab）",
                    isActive: false,
                    isDisabled: !canIndent
                ) {
                    store.indent(nodeID)
                }

                popoverIconButton(
                    systemImage: "arrow.up",
                    help: "同级上移",
                    isActive: false
                ) {
                    store.move(nodeID, .up)
                }

                popoverIconButton(
                    systemImage: "arrow.down",
                    help: "同级下移",
                    isActive: false
                ) {
                    store.move(nodeID, .down)
                }

                popoverIconButton(
                    systemImage: "note.text",
                    help: "展开或编辑补充备注",
                    isActive: hasNoteOpen
                ) {
                    store.toggleNote(nodeID)
                }
            }

            Divider()
                .padding(.horizontal, 2)

            // Row 3: Paragraph layout menu | Clear style button
            HStack(spacing: 8) {
                Menu {
                    Section("大纲与备注") {
                        Button {
                            store.toggleNote(nodeID)
                            onDismiss()
                        } label: {
                            Label(
                                hasNoteOpen ? "收起或编辑备注" : "添加补充备注",
                                systemImage: "note.text"
                            )
                        }
                        Button {
                            store.toggleDone(ids: [nodeID])
                        } label: {
                            Label(
                                node?.isDone == true ? "取消完成标记" : "标记为已完成",
                                systemImage: node?.isDone == true ? "checkmark.circle.fill" : "checkmark.circle"
                            )
                        }
                        Button {
                            store.hoist(nodeID)
                            onDismiss()
                        } label: {
                            Label("聚焦进入此分支", systemImage: "arrow.down.right.circle")
                        }
                    }

                    Section("文字强调") {
                        let styleItems: [(String, NodeTextStyle, String)] = [
                            ("加粗", .bold, "bold"),
                            ("斜体", .italic, "italic"),
                            ("下划线", .underline, "underline"),
                            ("删除线", .strikethrough, "strikethrough"),
                        ]
                        ForEach(styleItems, id: \.0) { title, style, icon in
                            Button {
                                store.toggleStyle(style, ids: [nodeID])
                            } label: {
                                Label(title, systemImage: activeStyles.contains(style) ? "checkmark" : icon)
                            }
                        }
                    }

                    Menu {
                        Button(node?.textColor == nil ? "✓ 默认文字色" : "默认文字色") {
                            store.setTextColor(nil, ids: [nodeID])
                        }
                        Divider()
                        ForEach(NodeColor.allCases, id: \.self) { c in
                            Button {
                                store.setTextColor(c, ids: [nodeID])
                            } label: {
                                Label {
                                    Text(node?.textColor == c ? "✓ \(c.title)" : c.title)
                                } icon: {
                                    c.swatchImage
                                }
                            }
                        }
                    } label: {
                        Label("文字颜色", systemImage: "paintbrush")
                    }

                    Menu {
                        Button(node?.highlight == nil ? "✓ 无背景高亮" : "无背景高亮") {
                            store.setHighlight(nil, ids: [nodeID])
                        }
                        Divider()
                        ForEach(NodeColor.allCases, id: \.self) { c in
                            Button {
                                store.setHighlight(c, ids: [nodeID])
                            } label: {
                                Label {
                                    Text(node?.highlight == c ? "✓ \(c.title)" : c.title)
                                } icon: {
                                    c.swatchImage
                                }
                            }
                        }
                    } label: {
                        Label("荧光高亮", systemImage: "highlighter")
                    }

                    Menu {
                        NodeNumberingMenu(store: store, targetID: nodeID)
                    } label: {
                        Label("序号标注", systemImage: "list.number")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.justify.left")
                            .font(.system(size: 13, weight: .medium))
                        Text("段落布局")
                            .font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 1, height: 16)

                Button {
                    store.clearFormatting(ids: [nodeID])
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: "text.justify")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.primary)
                        Image(systemName: "xmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(.red)
                            .offset(x: 3, y: 2)
                    }
                    .frame(width: 32, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("清除标题与文字样式")
            }
        }
        .padding(10)
        .frame(width: 216)
    }

    @ViewBuilder
    private func headingGlyph(level: Int) -> some View {
        if level == 0 {
            Text("T")
                .font(.system(size: 15, weight: .medium, design: .serif))
        } else {
            HStack(alignment: .lastTextBaseline, spacing: 0.5) {
                Text("H")
                    .font(.system(size: 14.5, weight: .medium, design: .serif))
                Text("\(level)")
                    .font(.system(size: 11.5, weight: .medium, design: .serif))
            }
        }
    }

    private func popoverIconButton(
        systemImage: String,
        help: String,
        isActive: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(
                    isDisabled
                        ? Color.secondary.opacity(0.35)
                        : (isActive ? Color.primary : Color.primary.opacity(0.8))
                )
                .frame(width: 36, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? Color.primary.opacity(0.13) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(help)
    }
}

/// Compact floating action bar content rendered inside `MindMapAnchoredFloatingCallout` for Outliner.
private struct OutlinerUnifiedFloatingBar: View {
    let store: DocumentStore
    let nodeID: RowID
    let onOpenWikiLinkPicker: () -> Void

    @State private var showColorPopover = false
    @State private var showMarkerPopover = false

    private var wysiwyg: ActiveWYSIWYGEditorController {
        ActiveWYSIWYGEditorController.shared
    }

    var body: some View {
        let node = store.tree[nodeID]
        let isEditingNote = wysiwyg.activeIsNote

        if isEditingNote {
            MindMapInlineRichFormatStrip(
                draftText: Binding(
                    get: { store.tree[nodeID]?.note ?? "" },
                    set: { store.setNote(nodeID, $0) }
                ),
                selectionRange: nil,
                embeddedInCallout: true,
                showNoteExtras: true,
                onOpenWikiLinkPicker: onOpenWikiLinkPicker,
                onAppliedCloze: {}
            )
            .fixedSize()
        } else {
            let heading = node?.heading ?? 0
            let nodeStyle = node?.textStyle ?? []
            let useSelection = wysiwyg.hasActiveSelection
            let liveFmt = wysiwyg.activeFormat
            let activeBold = useSelection ? liveFmt.isBold : nodeStyle.contains(.bold)
            let activeItalic = useSelection ? liveFmt.isItalic : nodeStyle.contains(.italic)
            let activeUnderline = useSelection ? liveFmt.isUnderline : nodeStyle.contains(.underline)
            let activeStrike = useSelection ? liveFmt.isStrike : nodeStyle.contains(.strikethrough)
            let activeColor = node?.textColor
            let activeHighlight = node?.highlight
            let hasStyle = activeColor != nil || activeHighlight != nil || liveFmt.textColorHex != nil || liveFmt.highlightColorHex != nil
            let hasChildren = store.tree.hasChildren(nodeID)
            let isCollapsed = node?.isCollapsed == true

            HStack(spacing: 2) {
                Menu {
                    ForEach(Array(NodeHeading.range), id: \.self) { level in
                        Button {
                            store.setHeading(level, ids: [nodeID])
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

                fmtBtn("B", bold: true, active: activeBold) {
                    if wysiwyg.hasActiveSelection {
                        _ = wysiwyg.send(.bold)
                    } else {
                        store.toggleStyle(.bold, ids: [nodeID])
                    }
                }
                .help("加粗 (⌘B)")
                fmtBtn("I", italic: true, active: activeItalic) {
                    if wysiwyg.hasActiveSelection {
                        _ = wysiwyg.send(.italic)
                    } else {
                        store.toggleStyle(.italic, ids: [nodeID])
                    }
                }
                .help("斜体 (⌘I)")
                fmtBtn("U", underline: true, active: activeUnderline) {
                    if wysiwyg.hasActiveSelection {
                        _ = wysiwyg.send(.underline)
                    } else {
                        store.toggleStyle(.underline, ids: [nodeID])
                    }
                }
                .help("下划线 (⌘U)")
                fmtBtn("S", strike: true, active: activeStrike) {
                    if wysiwyg.hasActiveSelection {
                        _ = wysiwyg.send(.strikethrough)
                    } else {
                        store.toggleStyle(.strikethrough, ids: [nodeID])
                    }
                }
                .help("删除线 (⇧⌘X)")

                Button {
                    showColorPopover.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(liveFmt.textColorHex.map { Color(hex: $0) } ?? activeColor?.color ?? Color.white.opacity(0.88))
                            .frame(width: 11, height: 11)
                            .overlay(
                                Circle().strokeBorder(
                                    liveFmt.highlightColorHex.map { Color(hex: $0) } ?? activeHighlight?.color ?? Color.white.opacity(0.36),
                                    lineWidth: (liveFmt.highlightColorHex == nil && activeHighlight == nil) ? 0.9 : 2.1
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
                .popover(isPresented: $showColorPopover, arrowEdge: .bottom) {
                    InlineNodeStyleDrawer(store: store, nodeIDs: [nodeID], isDarkCanvas: false)
                        .padding(14)
                        .frame(width: 344)
                        .background(Theme.cardBackground)
                        .presentationCompactAdaptation(.popover)
                }
                .help("文字颜色与背景高亮")

                divider

                Menu {
                    NodeNumberingMenu(store: store, targetID: nodeID)
                } label: {
                    let numbered = (node?.numbering ?? NodeNumbering.none) != NodeNumbering.none
                    Image(systemName: "list.number")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(numbered ? Color(hex: 0x38BDF8) : Color.white)
                        .frame(width: 26, height: 24)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .help("同级或下属子主题编号排序")

                Button {
                    showMarkerPopover.toggle()
                } label: {
                    let hasMarker = !(node?.markerList.isEmpty ?? true)
                    Image(systemName: hasMarker ? "face.smiling.inverse" : "face.smiling")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(hasMarker ? Color(hex: 0x38BDF8) : Color.white)
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showMarkerPopover, arrowEdge: .bottom) {
                    NodeMarkersPopover(store: store, nodeID: nodeID)
                        .presentationCompactAdaptation(.popover)
                }
                .help("符号与趣味贴纸")

                iconOnlyBtn(
                    icon: "note.text",
                    tint: !(node?.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ? Color(hex: 0x38BDF8) : .white,
                    help: "展开或编辑备注 (⇧Return)"
                ) {
                    store.expandedNotes.insert(nodeID)
                    store.focus(nodeID, caret: .end, note: true)
                }

                iconOnlyBtn(
                    icon: (node?.isTodo == true) ? "checkmark.square.fill" : "checkmark.square",
                    tint: (node?.isTodo == true) ? Color(hex: 0x38BDF8) : .white,
                    help: "设为待办事项"
                ) {
                    store.toggleNodeTodo(nodeID)
                }

                let hasCard = (node?.qaCardMode ?? QACardMode.none) != QACardMode.none
                iconOnlyBtn(
                    icon: hasCard ? "rectangle.stack.fill" : "rectangle.stack.badge.plus",
                    tint: hasCard ? Color(hex: 0x38BDF8) : .white,
                    help: hasCard ? "已制卡（点击切换）" : "制作闪卡 (⌘K)"
                ) {
                    store.toggleBranchCard(nodeID)
                }

                iconOnlyBtn(icon: "link.badge.plus", tint: .white, help: "插入双向链接") {
                    onOpenWikiLinkPicker()
                }

                if hasChildren {
                    divider
                    iconOnlyBtn(
                        icon: isCollapsed ? "chevron.down.circle" : "chevron.right.circle",
                        tint: .white,
                        help: isCollapsed ? "展开子节点" : "收缩子节点"
                    ) {
                        store.toggleCollapsed(nodeID)
                    }
                }
            }
            .fixedSize()
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 3)
    }

    private func fmtBtn(
        _ glyph: String,
        bold: Bool = false,
        italic: Bool = false,
        underline: Bool = false,
        strike: Bool = false,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(glyph)
                .font(.system(size: 12, weight: bold ? .heavy : .semibold, design: .serif))
                .italic(italic)
                .underline(underline)
                .strikethrough(strike)
                .foregroundStyle(active ? Color(hex: 0x38BDF8) : Color.white)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(active ? Color.white.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func iconOnlyBtn(icon: String, tint: Color = .white, help: String, action: @escaping () -> Void) -> some View {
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
}

