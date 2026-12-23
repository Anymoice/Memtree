import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// UTF-8 text document wrapper for exporting `.md` and `.opml` outlines via native `.fileExporter`.
struct TextExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText, .xml] }
    var text: String

    init(text: String = "") { self.text = text }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents {
            text = String(decoding: data, as: UTF8.self)
        } else {
            text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// 100% Apple-native document workspace:
/// - Genuine system `NavigationStack` navigation bar, system back button & interactive edge swipe-back
/// - Canvas-luminance-matched Liquid Glass chrome in Mind Map mode (never darkens glass over light canvases)
/// - Harmonious native `list.bullet` & `MindMapSwitchIcon` mode switchers
/// - Unified top-right `更多 (···)` menu consolidating Expand Levels (+ Note visibility) & Export/Share
struct DocumentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemColorScheme
    @Bindable var store: DocumentStore
    var onBackToFiles: (() -> Void)? = nil

    @State private var showAppearanceInspector = false
    @State private var hasVisitedOutline = false

    private enum TextExportKind {
        case markdown
        case opml
        case freemind

        var contentType: UTType {
            switch self {
            case .markdown: .plainText
            case .opml, .freemind: .xml
            }
        }

        var fileExtension: String {
            switch self {
            case .markdown: "md"
            case .opml: "opml"
            case .freemind: "mm"
            }
        }
    }

    @State private var isExportingText = false
    @State private var textExportDocument = TextExportDocument()
    @State private var textExportKind: TextExportKind = .markdown
    @State private var isExportingXMind = false
    @State private var xmindExportDocument = BinaryExportDocument(data: Data())

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var allowsSplit: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    private var effectiveMode: DocumentViewMode {
        (store.viewMode == .split && !allowsSplit) ? .mindMap : store.viewMode
    }

    private var effectiveModeBinding: Binding<DocumentViewMode> {
        Binding(
            get: { effectiveMode },
            set: { newMode in
                if newMode == .outline {
                    hasVisitedOutline = true
                }
                var tx = Transaction(animation: nil)
                tx.disablesAnimations = true
                withTransaction(tx) {
                    store.viewMode = newMode
                }
            }
        )
    }

    private var isCardDeck: Bool {
        app.document(store.documentID)?.isCardDeck ?? (store.document?.isCardDeck == true)
    }

    /// When viewing a mind map canvas directly, synchronize top navigation bar & Liquid Glass
    /// controls with the actual canvas luminance so glass stays crystal-clear over light maps.
    private var canvasMatchedScheme: ColorScheme? {
        guard !isCardDeck, effectiveMode == .mindMap else { return nil }
        return store.hasDarkCanvas ? .dark : .light
    }

    private var activeWorkspaceScheme: ColorScheme {
        canvasMatchedScheme ?? systemColorScheme
    }

    private var exportBaseFilename: String {
        TransferController.sanitize(store.title.isEmpty ? "未命名导图" : store.title)
    }

    private var resolvedMindMapCanvasColor: Color {
        store.mapTheme.palette.resolved(
            customBackgroundHex: store.mapBackgroundHex,
            rainbowScheme: store.mapRainbowScheme,
            branchColorMode: store.mapBranchColorMode
        ).canvas
    }

    var body: some View {
        Group {
            if store.document == nil && store.isLoaded {
                VStack(spacing: 16) {
                    ContentUnavailableView("此文件已被删除", systemImage: "doc.questionmark")
                    Button("返回文件列表") {
                        if let onBackToFiles {
                            onBackToFiles()
                        } else {
                            dismiss()
                        }
                    }
                    .nativeGlassButton(prominent: true)
                }
            } else {
                workspaceContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background {
            if !isCardDeck && effectiveMode == .mindMap {
                resolvedMindMapCanvasColor
                    .ignoresSafeArea()
            }
        }
        .environment(\.colorScheme, activeWorkspaceScheme)
        .navigationTitle(store.title.isEmpty ? "未命名导图" : store.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            (!isCardDeck && effectiveMode == .mindMap) ? .hidden : .automatic,
            for: .navigationBar
        )
        .toolbarColorScheme(canvasMatchedScheme, for: .navigationBar)
        .preferredColorScheme(app.preferences.appearance == .system ? canvasMatchedScheme : app.preferences.appearance.colorScheme)
        #endif
        .toolbar {
            documentToolbarContent
        }
        .inspector(isPresented: $showAppearanceInspector) {
            MapAppearanceInspector(store: store)
                .environment(\.colorScheme, systemColorScheme)
                .inspectorColumnWidth(min: 288, ideal: 320, max: 360)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                #endif
        }
        .onChange(of: store.isPresentingAppearanceInspector) { _, requested in
            if requested != showAppearanceInspector {
                showAppearanceInspector = requested
            }
        }
        .onChange(of: showAppearanceInspector) { _, shown in
            if store.isPresentingAppearanceInspector != shown {
                store.isPresentingAppearanceInspector = shown
            }
        }
        .nativeSelectionFeedback(trigger: effectiveMode, enabled: app.preferences.enableHaptics)
        .nativeSelectionFeedback(trigger: store.heatmap, enabled: app.preferences.enableHaptics)
        .nativeSelectionFeedback(trigger: store.isRecallMode, enabled: app.preferences.enableHaptics)
        .fileExporter(
            isPresented: $isExportingText,
            document: textExportDocument,
            contentType: textExportKind.contentType,
            defaultFilename: "\(exportBaseFilename).\(textExportKind.fileExtension)"
        ) { result in
            if case .failure(let error) = result { store.reportError(error) }
        }
        .fileExporter(
            isPresented: $isExportingXMind,
            document: xmindExportDocument,
            contentType: .zip,
            defaultFilename: "\(exportBaseFilename).xmind"
        ) { result in
            if case .failure(let error) = result { store.reportError(error) }
        }
        .onChange(of: effectiveMode, initial: true) { _, mode in
            if mode == .outline {
                hasVisitedOutline = true
            }
        }
        .task(id: app.pendingReveal?.nodeID) {
            guard let reveal = app.pendingReveal, reveal.documentID == store.documentID else { return }
            for _ in 0..<20 where !store.isLoaded { try? await Task.sleep(for: .milliseconds(50)) }
            store.reveal(reveal.nodeID)
            app.pendingReveal = nil
        }
    }

    // MARK: - Main Workspace Content (Warm Dual-Layer Mode Switching)

    @ViewBuilder
    private var workspaceContent: some View {
        if isCardDeck {
            ImportedDeckDetailView(store: store)
        } else if effectiveMode == .split {
            HSplitViewCompat {
                OutlinerView(store: store)
                    .environment(\.colorScheme, systemColorScheme)
            } trailing: {
                MindMapView(store: store)
                    .environment(\.colorScheme, store.hasDarkCanvas ? .dark : .light)
            }
        } else {
            ZStack {
                MindMapView(store: store)
                    .opacity(effectiveMode == .mindMap ? 1 : 0)
                    .allowsHitTesting(effectiveMode == .mindMap)
                    .accessibilityHidden(effectiveMode != .mindMap)

                if effectiveMode == .outline || hasVisitedOutline {
                    OutlinerView(store: store)
                        .environment(\.colorScheme, systemColorScheme)
                        .opacity(effectiveMode == .outline ? 1 : 0)
                        .allowsHitTesting(effectiveMode == .outline)
                        .accessibilityHidden(effectiveMode != .outline)
                }
            }
        }
    }

    private func beginTextExport(_ kind: TextExportKind) {
        do {
            let content = switch kind {
            case .markdown: try store.exportMarkdownText()
            case .opml: try store.exportOPMLText()
            case .freemind: try store.exportFreeMindText()
            }
            textExportKind = kind
            textExportDocument = TextExportDocument(text: content)
            isExportingText = true
        } catch {
            store.reportError(error)
        }
    }

    private func beginXMindExport() {
        do {
            let data = try store.exportXMindData()
            xmindExportDocument = BinaryExportDocument(data: data)
            isExportingXMind = true
        } catch {
            store.reportError(error)
        }
    }

    // MARK: - Genuine Apple Platform Toolbars

    @ToolbarContentBuilder
    private var documentToolbarContent: some ToolbarContent {
        #if os(macOS)
        if let onBackToFiles {
            ToolbarItem(placement: .navigation) {
                Button(action: onBackToFiles) {
                    Label("返回文件", systemImage: "chevron.backward")
                }
                .help("返回文件列表")
            }
        }

        if !isCardDeck {
            ToolbarItemGroup(placement: .navigation) {
                undoRedoButtons
            }

            ToolbarItem(placement: .principal) {
                Picker("视图模式", selection: effectiveModeBinding) {
                    ForEach(DocumentViewMode.allCases) { mode in
                        Label {
                            Text(mode.title)
                        } icon: {
                            mode.iconImage
                        }
                        .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("切换导图 / 大纲 / 左右分屏视图")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                macPrimaryActionItems
                moreOverflowMenu
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    app.presentNewStandaloneCard(deckID: store.documentID)
                } label: {
                    Label("新建卡片", systemImage: "plus")
                }
                .help("在此牌组中新建卡片")

                Button {
                    store.exportApkg()
                } label: {
                    Label("导出牌组", systemImage: "square.and.arrow.up")
                }
                .help("导出为标准 Anki (.apkg) 牌组")
            }
        }
        #else
        if !isCardDeck {
            ToolbarItemGroup(placement: .topBarTrailing) {
                undoRedoButtons
                modeSwitchToolbarItem
                if allowsSplit {
                    Button {
                        showAppearanceInspector.toggle()
                    } label: {
                        Label("结构与配色", systemImage: "paintpalette")
                    }
                }
                moreOverflowMenu
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    app.presentNewStandaloneCard(deckID: store.documentID)
                } label: {
                    Image(systemName: "plus")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.exportApkg()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        #endif
    }

    @ViewBuilder
    private var modeSwitchToolbarItem: some View {
        if allowsSplit {
            Menu {
                Picker("视图模式", selection: effectiveModeBinding) {
                    ForEach(DocumentViewMode.allCases) { mode in
                        Label {
                            Text(mode.title)
                        } icon: {
                            mode.iconImage
                        }
                        .tag(mode)
                    }
                }
            } label: {
                Label {
                    Text("视图模式")
                } icon: {
                    effectiveMode.iconImage
                }
            }
        } else {
            Button {
                withAnimation(.spring(duration: 0.24)) {
                    store.viewMode = (effectiveMode == .mindMap) ? .outline : .mindMap
                }
            } label: {
                if effectiveMode == .mindMap {
                    Label {
                        Text("切换为大纲")
                    } icon: {
                        Image.outlineModeIcon
                    }
                } else {
                    Label {
                        Text("切换为思维导图")
                    } icon: {
                        Image.mindMapModeIcon
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var undoRedoButtons: some View {
        Button {
            store.undo()
        } label: {
            Label("撤销", systemImage: "arrow.uturn.backward")
        }
        .disabled(!store.canUndo)
        .keyboardShortcut("z", modifiers: .command)
        .help("撤销上一步修改 (⌘Z)")

        Button {
            store.redo()
        } label: {
            Label("重做", systemImage: "arrow.uturn.forward")
        }
        .disabled(!store.canRedo)
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .help("重做修改 (⇧⌘Z)")
    }

    #if os(macOS)
    @ViewBuilder
    private var macPrimaryActionItems: some View {
        if effectiveMode != .outline {
            Button {
                withAnimation(.spring(duration: 0.22)) {
                    store.isSearchingMap.toggle()
                }
            } label: {
                Label("搜索", systemImage: "magnifyingglass")
            }
            .keyboardShortcut("f", modifiers: .command)
            .help("在思维导图中搜索并定位节点 (⌘F)")

            Button {
                showAppearanceInspector.toggle()
            } label: {
                Label("结构与配色", systemImage: "paintpalette")
            }
            .help("打开导图结构与配色面板")
        }

        Button {
            store.reviewDocument()
        } label: {
            Label("复习卡片", systemImage: "play.circle")
        }
        .help("开始复习本文档到期卡片")
    }
    #endif

    // MARK: - Unified Top-Right `更多 (···)` Menu (Includes Expand Levels, Note Toggle, & Export/Share)

    private var moreOverflowMenu: some View {
        Menu {
            if effectiveMode != .outline {
                Button {
                    showAppearanceInspector.toggle()
                } label: {
                    Label("结构与配色", systemImage: "paintpalette")
                }

                Button {
                    withAnimation(.spring(duration: 0.22)) {
                        store.isSearchingMap.toggle()
                    }
                } label: {
                    Label("导图内搜索", systemImage: "magnifyingglass")
                }
            }

            if store.hoisted != nil {
                Button {
                    store.hoist(nil)
                } label: {
                    Label("退出分支聚焦", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            }

            Menu {
                ExpandLevelMenu(store: store)
            } label: {
                Label("展开层级与备注", systemImage: "list.bullet")
            }

            Divider()

            if effectiveMode != .outline {
                Toggle(isOn: Binding(
                    get: { store.isRecallMode },
                    set: { val in withAnimation(.easeInOut(duration: 0.2)) { store.isRecallMode = val } }
                )) {
                    Label("背诵自测遮罩", systemImage: store.isRecallMode ? "eye.slash.fill" : "eye.slash")
                }

                Toggle(isOn: Binding(
                    get: { store.showMinimap },
                    set: { val in withAnimation(.easeInOut(duration: 0.2)) { store.showMinimap = val } }
                )) {
                    Label("显示鸟瞰小地图", systemImage: "map")
                }
            }

            Toggle(isOn: Binding(
                get: { store.heatmap },
                set: { val in withAnimation(.easeInOut(duration: 0.2)) { store.heatmap = val } }
            )) {
                Label("记忆热力图", systemImage: store.heatmap ? "flame.fill" : "flame")
            }

            Menu {
                Button {
                    store.reviewDocument()
                } label: {
                    Label("复习今日到期卡片", systemImage: "play")
                }
                Button {
                    app.startReview(.document(store.documentID), updatesSchedule: false)
                } label: {
                    Label("突击本文档全部卡片", systemImage: "bolt")
                }
            } label: {
                Label("复习本文档卡片", systemImage: "play.circle")
            }

            Divider()

            exportAndShareSubmenu

            if let pngURL = store.sharedPNGURL {
                ShareLink(item: pngURL) {
                    Label("分享已生成导图 PNG", systemImage: "paperplane")
                }
            }
        } label: {
            Label("更多", systemImage: "ellipsis")
        }
        .help("更多导图操作、展开层级与导出分享")
    }

    private var exportAndShareSubmenu: some View {
        Menu {
            if effectiveMode != .outline {
                Button {
                    store.exportPDFToken = UUID()
                } label: {
                    Label("导出矢量导图 (PDF)…", systemImage: "doc.richtext")
                }

                Button {
                    store.exportPNGToken = UUID()
                } label: {
                    Label("导出高清图片 (PNG)…", systemImage: "photo")
                }

                Button {
                    store.sharePNGToken = UUID()
                } label: {
                    Label("生成并系统分享图片…", systemImage: "square.and.arrow.up.on.square")
                }
            }

            Button {
                beginXMindExport()
            } label: {
                Label("导出 XMind 导图 (.xmind)…", systemImage: "point.3.connected.trianglepath.dotted")
            }

            Button {
                beginTextExport(.freemind)
            } label: {
                Label("导出 FreeMind 导图 (.mm)…", systemImage: "chevron.left.forwardslash.chevron.right")
            }

            Button {
                beginTextExport(.markdown)
            } label: {
                Label("导出 Markdown 大纲 (.md)…", systemImage: "doc.plaintext")
            }

            Button {
                beginTextExport(.opml)
            } label: {
                Label("导出通用大纲 (.opml)…", systemImage: "list.bullet.rectangle")
            }

            Divider()

            Button {
                store.exportApkg()
            } label: {
                Label("导出 Anki 牌组 (.apkg)…", systemImage: "square.and.arrow.up")
            }
        } label: {
            Label("导出与分享", systemImage: "square.and.arrow.up")
        }
    }
}

/// Resizable side-by-side split on macOS / iPad.
struct HSplitViewCompat<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        #if os(macOS)
        HSplitView {
            leading.frame(minWidth: 300)
            trailing.frame(minWidth: 360)
        }
        #else
        GeometryReader { geo in
            HStack(spacing: 0) {
                leading.frame(width: geo.size.width * 0.42)
                Divider()
                trailing.frame(maxWidth: .infinity)
            }
        }
        #endif
    }
}
