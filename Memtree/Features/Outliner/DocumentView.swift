import MindAnkiCore
import SwiftUI

/// Open mind-map / outline document workspace with Apple Freeform-style
/// floating top-left & top-right glass controls and a floating view-mode tab pill.
struct DocumentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: DocumentStore
    var showsBackButton = false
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
                ContentUnavailableView("此文档已被删除", systemImage: "doc.questionmark")
            } else {
                ZStack(alignment: .top) {
                    workspaceContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    floatingTopBar
                }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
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

    // MARK: - Main Content

    @ViewBuilder
    private var workspaceContent: some View {
        switch effectiveMode {
        case .mindMap:
            MindMapView(store: store)
        case .outline:
            OutlinerView(store: store)
                .safeAreaInset(edge: .top) { Color.clear.frame(height: 54) }
        case .split:
            HSplitViewCompat {
                OutlinerView(store: store)
                    .safeAreaInset(edge: .top) { Color.clear.frame(height: 54) }
            } trailing: {
                MindMapView(store: store)
            }
        }
    }

    // MARK: - Apple Freeform-style Floating Top Controls

    private var floatingTopBar: some View {
        ZStack {
            if allowsSplit {
                appleFloatingViewTab
            }

            HStack(alignment: .center, spacing: 8) {
                topLeftCapsule
                if !allowsSplit {
                    appleFloatingViewTab
                }
                Spacer(minLength: 8)
                topRightCapsule
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    /// Top-left Apple glass capsule: Back / Sidebar + Document menu.
    private var topLeftCapsule: some View {
        HStack(spacing: 4) {
            if showsBackButton {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("返回导图列表")
            } else if let onToggleSidebar {
                #if os(iOS)
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.left")
                        .font(.body)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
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
                HStack(spacing: 5) {
                    Text(store.title.isEmpty ? "未命名导图" : store.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: allowsSplit ? 180 : 120, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, showsBackButton ? 2 : 10)
                .padding(.trailing, 10)
                .frame(height: 36)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        .appleGlassBar(cornerRadius: 20)
    }

    /// Apple-designed floating segmented view switcher (`导图` / `大纲` / `分屏`).
    private var appleFloatingViewTab: some View {
        let modes = DocumentViewMode.allCases.filter { $0 != .split || allowsSplit }
        return HStack(spacing: 2) {
            ForEach(modes) { mode in
                let active = effectiveMode == mode
                Button {
                    withAnimation(.spring(duration: 0.25)) {
                        store.viewMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.systemImage)
                            .font(.caption.weight(.semibold))
                        if allowsSplit || active {
                            Text(mode.title)
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                    .background {
                        if active {
                            Capsule()
                                .fill(Theme.windowBackground)
                                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "activeViewModePill", in: tabAnimation)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .appleGlassBar(cornerRadius: 18)
    }

    /// Top-right Apple glass capsule: Appearance, Memory Heatmap, Review, Canvas View controls.
    private var topRightCapsule: some View {
        HStack(spacing: 2) {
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

            Menu {
                Button {
                    store.reviewDocument()
                } label: {
                    Label("复习今日到期卡片", systemImage: "play.fill")
                }
                Button {
                    app.startReview(.document(store.documentID), updatesSchedule: false)
                } label: {
                    Label("突击本文档全部卡片", systemImage: "bolt")
                }
            } label: {
                topIconButton("play.circle.fill", tint: .accentColor)
            } primaryAction: {
                store.reviewDocument()
            }
            .menuIndicator(.hidden)
            .help("复习本文档卡片")

            if effectiveMode != .outline {
                Menu {
                    Button {
                        store.centerRootToken = UUID()
                    } label: {
                        Label("回到中心主题", systemImage: "scope")
                    }
                    Button {
                        store.fitViewportToken = UUID()
                    } label: {
                        Label("适应窗口大小", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                    }
                    Divider()
                    ExpandLevelMenu(store: store)
                } label: {
                    topIconButton("viewfinder")
                }
                .menuIndicator(.hidden)
                .help("视野与层级定位")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .frame(height: 36)
        .appleGlassBar(cornerRadius: 20)
    }

    private func topIconButton(_ symbol: String, tint: Color = .primary) -> some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .contentShape(Circle())
    }
}

/// Resizable side-by-side split on macOS / iPad.
struct HSplitViewCompat<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        #if os(macOS)
        HSplitView {
            leading.frame(minWidth: 320)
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
