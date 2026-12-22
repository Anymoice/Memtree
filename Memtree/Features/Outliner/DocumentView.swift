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
/// - Multi-step Undo / Redo (`⌘Z` / `⌘⇧Z`), In-Map Live Search (`⌘F`), Recall Mask Mode, & Bird's-Eye Minimap
/// - Genuine `.toolbarTitleMenu` dropdown with Batch Card Creation & PNG / Vector PDF / Markdown / OPML / `.apkg` export
/// - Genuine `.inspector(isPresented:)` side inspector on macOS & iPad / native sheet on iPhone
struct DocumentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: DocumentStore
    var onBackToFiles: (() -> Void)? = nil

    @State private var isRenaming = false
    @State private var renameText = ""
    @State private var showAppearanceInspector = false
    @State private var hasVisitedOutline = false

    private enum TextExportKind {
        case markdown
        case opml

        var contentType: UTType {
            switch self {
            case .markdown: .plainText
            case .opml: .xml
            }
        }

        var fileExtension: String {
            switch self {
            case .markdown: "md"
            case .opml: "opml"
            }
        }
    }

    @State private var isExportingText = false
    @State private var textExportDocument = TextExportDocument()
    @State private var textExportKind: TextExportKind = .markdown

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

    private var exportBaseFilename: String {
        TransferController.sanitize(store.title.isEmpty ? "未命名导图" : store.title)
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
        .navigationTitle(store.title.isEmpty ? "未命名导图" : store.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbarTitleMenu {
            documentTitleMenuItems
        }
        .toolbar {
            documentToolbarContent
        }
        .inspector(isPresented: $showAppearanceInspector) {
            MapAppearanceInspector(store: store)
                .inspectorColumnWidth(min: 272, ideal: 304, max: 350)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                #endif
        }
        .nativeSelectionFeedback(trigger: effectiveMode, enabled: app.preferences.enableHaptics)
        .nativeSelectionFeedback(trigger: store.heatmap, enabled: app.preferences.enableHaptics)
        .nativeSelectionFeedback(trigger: store.isRecallMode, enabled: app.preferences.enableHaptics)
        .alert("重命名文档", isPresented: $isRenaming) {
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("存储") { store.rename(renameText) }
        }
        .fileExporter(
            isPresented: $isExportingText,
            document: textExportDocument,
            contentType: textExportKind.contentType,
            defaultFilename: "\(exportBaseFilename).\(textExportKind.fileExtension)"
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

    private var isCardDeck: Bool {
        store.document?.isCardDeck == true
    }

    // MARK: - Main Workspace Content (Warm Dual-Layer Mode Switching)

    @ViewBuilder
    private var workspaceContent: some View {
        if isCardDeck {
            ImportedDeckDetailView(store: store)
        } else if effectiveMode == .split {
            HSplitViewCompat {
                OutlinerView(store: store)
            } trailing: {
                MindMapView(store: store)
            }
        } else {
            ZStack {
                MindMapView(store: store)
                    .opacity(effectiveMode == .mindMap ? 1 : 0)
                    .allowsHitTesting(effectiveMode == .mindMap)
                    .accessibilityHidden(effectiveMode != .mindMap)

                if effectiveMode == .outline || hasVisitedOutline {
                    OutlinerView(store: store)
                        .opacity(effectiveMode == .outline ? 1 : 0)
                        .allowsHitTesting(effectiveMode == .outline)
                        .accessibilityHidden(effectiveMode != .outline)
                }
            }
        }
    }

    // MARK: - Native Document `.toolbarTitleMenu`

    @ViewBuilder
    private var documentTitleMenuItems: some View {
        Button {
            renameText = store.title
            isRenaming = true
        } label: {
            Label("重命名…", systemImage: "pencil")
        }

        if !isCardDeck {
            Button {
                store.batchMakeCards(under: store.hoisted)
            } label: {
                Label("一键批量智能制卡（章节与备注节点）", systemImage: "rectangle.stack.badge.plus")
            }

            Button {
                app.transfer.beginMindMapImport(
                    targetDocument: store.documentID,
                    targetParentNode: store.focusedNodeID ?? store.hoisted
                )
            } label: {
                Label("导入思维导图 / AI 结构…", systemImage: "sparkles.rectangle.stack")
            }

            if store.hoisted != nil {
                Button {
                    store.hoist(nil)
                } label: {
                    Label("退出分支聚焦", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            }

            Divider()

            Menu {
                ExpandLevelMenu(store: store)
            } label: {
                Label("展开层级", systemImage: "list.bullet.indent")
            }
        }

        Divider()

        if isCardDeck {
            Button {
                store.exportApkg()
            } label: {
                Label("导出 Anki 牌组 (.apkg)…", systemImage: "square.and.arrow.up")
            }
        } else {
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

            if let pngURL = store.sharedPNGURL {
                ShareLink(item: pngURL) {
                    Label("隔空投送 / 分享已生成导图 PNG", systemImage: "paperplane")
                }
            }
        }
    }

    private func beginTextExport(_ kind: TextExportKind) {
        do {
            let content = switch kind {
            case .markdown: try store.exportMarkdownText()
            case .opml: try store.exportOPMLText()
            }
            textExportKind = kind
            textExportDocument = TextExportDocument(text: content)
            isExportingText = true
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
                        Label(mode.title, systemImage: mode.systemImage)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                .help("切换导图 / 大纲 / 左右分屏视图")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                trailingActionItems
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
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

                if allowsSplit {
                    Menu {
                        Picker("视图模式", selection: effectiveModeBinding) {
                            ForEach(DocumentViewMode.allCases) { mode in
                                Label(mode.title, systemImage: mode.systemImage).tag(mode)
                            }
                        }
                    } label: {
                        Label("视图模式", systemImage: effectiveMode.systemImage)
                    }
                } else {
                    Button {
                        withAnimation(.spring(duration: 0.24)) {
                            store.viewMode = (effectiveMode == .mindMap) ? .outline : .mindMap
                        }
                    } label: {
                        Label(
                            effectiveMode == .mindMap ? "切换为大纲" : "切换为导图",
                            systemImage: effectiveMode == .mindMap ? "list.bullet.indent" : "point.3.connected.trianglepath.dotted"
                        )
                    }
                }

                trailingActionItems
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.exportApkg()
                } label: {
                    Label("导出牌组", systemImage: "square.and.arrow.up")
                }
            }
        }
        #endif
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

    @ViewBuilder
    private var trailingActionItems: some View {
        if effectiveMode != .outline {
            Button {
                withAnimation(.spring(duration: 0.22)) {
                    store.isSearchingMap.toggle()
                }
            } label: {
                Label("导图内搜索", systemImage: "magnifyingglass")
            }
            .keyboardShortcut("f", modifiers: .command)
            .help("在思维导图中搜索并定位节点 (⌘F)")

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.isRecallMode.toggle()
                }
            } label: {
                Label("背诵自测遮罩", systemImage: store.isRecallMode ? "eye.slash.fill" : "eye.slash")
            }
            .tint(store.isRecallMode ? .indigo : nil)
            .help("开启导图背诵自测遮罩（点击或按空格逐个揭晓子分支）")
        }

        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                store.heatmap.toggle()
            }
        } label: {
            Label("记忆热力图", systemImage: store.heatmap ? "flame.fill" : "flame")
        }
        .tint(store.heatmap ? .orange : nil)
        .help("记忆掌握度热力图")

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
            Divider()
            Button {
                store.batchMakeCards(under: store.hoisted)
            } label: {
                Label("一键批量制卡", systemImage: "rectangle.stack.badge.plus")
            }
        } label: {
            Label("复习卡片", systemImage: "play.circle")
        } primaryAction: {
            store.reviewDocument()
        }
        .help("点击开始今日复习，长按或点菜单可突击全部卡片或批量制卡")

        if effectiveMode != .outline {
            Menu {
                Toggle(isOn: $store.showMinimap.animation(.easeInOut(duration: 0.2))) {
                    Label("显示鸟瞰小地图", systemImage: "map")
                }
                Divider()
                Button {
                    store.zoomByToken = 1.25
                    store.zoomTrigger = UUID()
                } label: {
                    Label("放大画布", systemImage: "plus.magnifyingglass")
                }
                Button {
                    store.zoomByToken = 0.8
                    store.zoomTrigger = UUID()
                } label: {
                    Label("缩小画布", systemImage: "minus.magnifyingglass")
                }
                Button {
                    store.zoomByToken = 0
                    store.zoomTrigger = UUID()
                } label: {
                    Label("重置为 100%", systemImage: "1.magnifyingglass")
                }
                Button {
                    store.fitViewportToken = UUID()
                } label: {
                    Label("适应屏幕大小", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                }
                Button {
                    store.centerRootToken = UUID()
                } label: {
                    Label("回到中心主题", systemImage: "scope")
                }
            } label: {
                Label("缩放与鸟瞰图", systemImage: store.showMinimap ? "map.fill" : "plus.magnifyingglass")
            }

            Button {
                showAppearanceInspector.toggle()
            } label: {
                Label("导图样式与主题检查器", systemImage: "paintpalette")
            }
            .help("打开导图配色主题、结构与连线检查器")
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
                trailing
            }
        }
        #endif
    }
}
