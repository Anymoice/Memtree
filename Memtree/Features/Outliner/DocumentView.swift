import MindAnkiCore
import SwiftUI

/// A document: outline, mind map, or live split of both.
struct DocumentView: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: DocumentStore
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        Group {
            if store.document == nil && store.isLoaded {
                ContentUnavailableView("文档已删除", systemImage: "doc.questionmark")
            } else {
                content
            }
        }
        .navigationTitle(store.title.isEmpty ? "未命名文档" : store.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .task(id: app.pendingReveal?.nodeID) {
            guard let reveal = app.pendingReveal, reveal.documentID == store.documentID else { return }
            // Wait for the first snapshot before revealing.
            for _ in 0..<20 where !store.isLoaded { try? await Task.sleep(for: .milliseconds(50)) }
            store.reveal(reveal.nodeID)
            app.pendingReveal = nil
        }
    }

    private var allowsSplit: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    @ViewBuilder
    private var content: some View {
        let mode = (store.viewMode == .split && !allowsSplit) ? .outline : store.viewMode
        switch mode {
        case .outline:
            OutlinerView(store: store)
        case .mindMap:
            MindMapView(store: store)
        case .split:
            HSplitViewCompat {
                OutlinerView(store: store)
            } trailing: {
                MindMapView(store: store)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("视图", selection: $store.viewMode) {
                ForEach(DocumentViewMode.allCases.filter { $0 != .split || allowsSplit }) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .help("思维导图 / 大纲 / 分屏")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if allowsSplit {
                formatItems
            }
            heatmapAndMore
        }
    }

    @ViewBuilder
    private var formatItems: some View {
            Menu {
                NodeFormatMenu(store: store, withShortcuts: true)
            } label: {
                Label("样式", systemImage: "textformat")
            }
            .help("标题层级、加粗、颜色、高亮、完成标记")
            Button {
                if let id = store.focusedNodeID { store.toggleBranchCard(id) }
            } label: {
                Label(store.focusedNode.map { $0.qaCardMode != .none } == true ? "取消制卡" : "制卡",
                      systemImage: "rectangle.stack.badge.plus")
            }
            .disabled(store.focusedNodeID == nil)
            .help("把当前节点及其整个分支做成一张卡片 (⌘K)")
    }

    @ViewBuilder
    private var heatmapAndMore: some View {
            Toggle(isOn: $store.heatmap) {
                Label("记忆热力图", systemImage: "flame")
            }
            .help("记忆掌握度热力图")
            Button { store.reviewDocument() } label: {
                Label("复习本文档", systemImage: "play.rectangle")
            }
            .help("复习本文档今日到期的卡片")
            Menu {
                Menu("展开层级") { ExpandLevelMenu(store: store) }
                Menu("导图外观") { MapAppearanceMenu(store: store) }
                if store.hoisted != nil {
                    Button("退出聚焦") { store.hoist(nil) }
                }
                Divider()
                Menu("每日新卡上限") {
                    ForEach([0, 5, 10, 20, 30, 50, 100], id: \.self) { n in
                        Button {
                            app.perform { try app.outline.setDailyNewLimit(store.documentID, n) }
                        } label: {
                            if store.document?.dailyNewLimit == n { Label("\(n)", systemImage: "checkmark") } else { Text("\(n)") }
                        }
                    }
                }
                Button("突击整个文档（不影响排期）") { app.startReview(.document(store.documentID), updatesSchedule: false) }
                Divider()
                Button("导出为 Anki 牌组 (.apkg)…") { app.transfer.beginExport(documentIDs: [store.documentID]) }
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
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
            leading.frame(minWidth: 320)
            trailing.frame(minWidth: 320)
        }
        #else
        GeometryReader { geo in
            HStack(spacing: 0) {
                leading.frame(width: geo.size.width * 0.45)
                Divider()
                trailing
            }
        }
        #endif
    }
}
