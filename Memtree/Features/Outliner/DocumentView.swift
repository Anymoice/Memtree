import MindAnkiCore
import SwiftUI

/// Open mind-map / outline document workspace with iOS Liquid Glass floating
/// top-left & top-right controls and a reliable, full-hit-target view-mode switcher.
struct DocumentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: DocumentStore
    var showsBackButton = false
    var onBack: (() -> Void)? = nil
    var onToggleSidebar: (() -> Void)? = nil

    @State private var isRenaming = false
    @State private var renameText = ""
    @Namespace private var tabAnimation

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

    var body: some View {
        Group {
            if store.document == nil && store.isLoaded {
                VStack(spacing: 16) {
                    ContentUnavailableView("此文档已被删除", systemImage: "doc.questionmark")
                    if showsBackButton {
                        Button("返回文档列表") { performBack() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                ZStack(alignment: .top) {
                    workspaceContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    floatingTopBar
                        .zIndex(20)
                }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .alert("重命名导图", isPresented: $isRenaming) {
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

    private func performBack() {
        if let onBack {
            onBack()
        } else {
            dismiss()
        }
    }

    // MARK: - Main Content

    @ViewBuilder
    private var workspaceContent: some View {
        switch effectiveMode {
        case .mindMap:
            MindMapView(store: store)
        case .outline:
            OutlinerView(store: store)
                .safeAreaInset(edge: .top) { Color.clear.frame(height: 58) }
        case .split:
            HSplitViewCompat {
                OutlinerView(store: store)
                    .safeAreaInset(edge: .top) { Color.clear.frame(height: 58) }
            } trailing: {
                MindMapView(store: store)
            }
        }
    }

    // MARK: - Liquid Glass Floating Top Controls (non-overlapping hit targets)

    private var floatingTopBar: some View {
        HStack(alignment: .center, spacing: 6) {
            topLeftCapsule
            Spacer(minLength: 4)
            appleFloatingViewTab
            Spacer(minLength: 4)
            topRightCapsule
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    /// Top-left Liquid Glass controls: dedicated Back / Sidebar pill + separate Document Title menu pill.
    private var topLeftCapsule: some View {
        HStack(spacing: 6) {
            if showsBackButton {
                Button {
                    performBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 36)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .appleGlassBar(cornerRadius: 18)
                .help("返回导图列表")
            } else if let onToggleSidebar {
                #if os(iOS)
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 38, height: 36)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .appleGlassBar(cornerRadius: 18)
                .help("切换文档侧边栏")
                #endif
            }

            Menu {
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
                    Label("导入导图 / AI 结构到此处…", systemImage: "sparkles.rectangle.stack")
                }

                if store.hoisted != nil {
                    Button {
                        store.hoist(nil)
                    } label: {
                        Label("退出分支聚焦", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }

                Divider()

                Menu("展开层级") {
                    ExpandLevelMenu(store: store)
                }

                Menu("每日新卡上限") {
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
                }

                Divider()

                if effectiveMode != .outline {
                    Button {
                        store.exportPNGToken = UUID()
                    } label: {
                        Label("导出高清导图 (PNG)…", systemImage: "photo")
                    }
                }

                Button {
                    store.exportApkg()
                } label: {
                    Label("导出 Anki 牌组 (.apkg)…", systemImage: "square.and.arrow.up")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(store.title.isEmpty ? "未命名导图" : store.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: allowsSplit ? 160 : 78, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11)
                .frame(height: 36)
                .contentShape(Capsule())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .appleGlassBar(cornerRadius: 18)
        }
    }

    /// Apple Liquid Glass segmented view switcher (`导图` / `大纲` / `分屏`).
    /// Full capsule hit-shapes guarantee 100% reliable touch switching on iOS & iPadOS.
    private var appleFloatingViewTab: some View {
        let modes = DocumentViewMode.allCases.filter { $0 != .split || allowsSplit }
        return HStack(spacing: 2) {
            ForEach(modes) { mode in
                let active = effectiveMode == mode
                Button {
                    withAnimation(.spring(duration: 0.24)) {
                        store.viewMode = mode
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(mode.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, allowsSplit ? 11 : 9)
                    .frame(minHeight: 30)
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                    .background {
                        if active {
                            Capsule()
                                .fill(Theme.windowBackground.opacity(0.92))
                                .shadow(color: .black.opacity(0.10), radius: 4, y: 1)
                                .matchedGeometryEffect(id: "activeViewModePill", in: tabAnimation)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize()
        .padding(3)
        .appleGlassBar(cornerRadius: 19)
    }

    /// Top-right Liquid Glass capsule: Appearance, Heatmap, Review, and Zoom/Fit.
    private var topRightCapsule: some View {
        HStack(spacing: 1) {
            if effectiveMode != .outline {
                Menu {
                    MapAppearanceMenu(store: store)
                    Divider()
                    Section("展开层级") {
                        ExpandLevelMenu(store: store)
                    }
                } label: {
                    topIconButton("paintpalette")
                }
                .menuIndicator(.hidden)
                .help("结构、配色主题与连线样式")
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.heatmap.toggle()
                }
            } label: {
                topIconButton(store.heatmap ? "flame.fill" : "flame", tint: store.heatmap ? .orange : .primary)
            }
            .help("记忆掌握度热力图")

            Button {
                store.reviewDocument()
            } label: {
                topIconButton("play.circle.fill", tint: .accentColor)
            }
            .contextMenu {
                Button("复习今日到期卡片") { store.reviewDocument() }
                Button("突击本文档全部卡片") { app.startReview(.document(store.documentID), updatesSchedule: false) }
            }
            .help("复习本文档卡片")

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
                    topIconButton("plus.magnifyingglass")
                }
                .menuIndicator(.hidden)
                .help("缩放与视野定位")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .frame(height: 36)
        .appleGlassBar(cornerRadius: 20)
    }

    private func topIconButton(_ symbol: String, tint: Color = .primary) -> some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: allowsSplit ? 32 : 29, height: 34)
            .contentShape(Rectangle())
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
