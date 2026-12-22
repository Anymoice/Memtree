import MindAnkiCore
import SwiftUI

/// 100% Apple-native document workspace (modeled after Apple Freeform / Notes / Keynote):
/// - Genuine system `NavigationStack` navigation bar, system back button & interactive edge swipe-back
/// - Genuine `.toolbarTitleMenu` dropdown attached directly to the document title
/// - Genuine `.pickerStyle(.segmented)` / toolbar view switcher (`导图` / `大纲` / `分屏`)
/// - Genuine SwiftUI `.inspector(isPresented:)` side inspector on macOS & iPad / native sheet on iPhone
struct DocumentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: DocumentStore
    var onBackToFiles: (() -> Void)? = nil

    @State private var isRenaming = false
    @State private var renameText = ""
    @State private var showAppearanceInspector = false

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
                withAnimation(.spring(duration: 0.24)) {
                    store.viewMode = newMode
                }
            }
        )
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
        .alert("重命名文档", isPresented: $isRenaming) {
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("存储") { store.rename(renameText) }
        }
        .task(id: app.pendingReveal?.nodeID) {
            guard let reveal = app.pendingReveal, reveal.documentID == store.documentID else { return }
            for _ in 0..<20 where !store.isLoaded { try? await Task.sleep(for: .milliseconds(50)) }
            store.reveal(reveal.nodeID)
            app.pendingReveal = nil
        }
    }

    // MARK: - Main Workspace Content

    @ViewBuilder
    private var workspaceContent: some View {
        switch effectiveMode {
        case .mindMap:
            MindMapView(store: store)
        case .outline:
            OutlinerView(store: store)
        case .split:
            HSplitViewCompat {
                OutlinerView(store: store)
            } trailing: {
                MindMapView(store: store)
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

        Button {
            app.transfer.beginMindMapImport(
                targetDocument: store.documentID,
                targetParentNode: store.focusedNodeID ?? store.hoisted
            )
        } label: {
            Label("导入思维导图…", systemImage: "sparkles.rectangle.stack")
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

        Menu {
            ForEach([0, 5, 10, 20, 30, 50, 100], id: \.self) { n in
                Button {
                    app.perform { try app.outline.setDailyNewLimit(store.documentID, n) }
                } label: {
                    if store.document?.dailyNewLimit == n {
                        Label("\(n) 张/天", systemImage: "checkmark")
                    } else {
                        Text("\(n) 张/天")
                    }
                }
            }
        } label: {
            Label("每日新卡上限", systemImage: "plus.rectangle.on.rectangle")
        }

        Divider()

        if effectiveMode != .outline {
            Button {
                store.exportPNGToken = UUID()
            } label: {
                Label("导出高清导图 (PNG)…", systemImage: "photo")
            }

            Button {
                store.sharePNGToken = UUID()
            } label: {
                Label("生成并分享导图图片…", systemImage: "square.and.arrow.up.on.square")
            }
        }

        if let pngURL = store.sharedPNGURL {
            ShareLink(item: pngURL) {
                Label("隔空投送 / 分享已生成导图 PNG", systemImage: "paperplane")
            }
        }

        Button {
            store.exportApkg()
        } label: {
            Label("导出 Anki 牌组 (.apkg)…", systemImage: "square.and.arrow.up")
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
        #else
        ToolbarItemGroup(placement: .topBarTrailing) {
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
                // Instant 1-tap toggle between Mind Map and Outliner on compact iPhone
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
        #endif
    }

    @ViewBuilder
    private var trailingActionItems: some View {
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
        } label: {
            Label("复习卡片", systemImage: "play.circle")
        } primaryAction: {
            store.reviewDocument()
        }
        .help("点击开始今日复习，长按或点菜单可突击全部卡片")

        if effectiveMode != .outline {
            Menu {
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
                Label("缩放与定位", systemImage: "plus.magnifyingglass")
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
