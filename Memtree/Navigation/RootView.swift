import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Chooses the platform-appropriate Apple-native 4-tab shell once the database is ready.
struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.launchState {
            case .launching:
                ProgressView("正在打开资料库…")
            case let .failed(message):
                ContentUnavailableView(
                    "无法打开本地数据库",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(message)
                )
            case .ready:
                platformShell
                    .modifier(SessionPresenter())
                    .modifier(TransferPresenter())
            }
        }
        .overlay(alignment: .top) { BannerOverlay() }
    }

    @ViewBuilder
    private var platformShell: some View {
        #if os(macOS)
        MacTabShellView()
        #else
        IOSTabShellView()
        #endif
    }
}

// MARK: - iOS & iPadOS 4-Tab Shell

#if os(iOS)
struct IOSTabShellView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Group {
                if horizontalSizeClass == .regular {
                    MindMapSplitWorkspace()
                } else {
                    MindMapCompactWorkspace()
                }
            }
            .tabItem {
                Label(AppSection.mindMap.title, systemImage: AppSection.mindMap.systemImage)
            }
            .tag(AppSection.mindMap)

            NavigationStack {
                CardsView()
            }
            .tabItem {
                Label(AppSection.cards.title, systemImage: AppSection.cards.systemImage)
            }
            .badge(app.totalDue)
            .tag(AppSection.cards)

            NavigationStack {
                StatisticsView()
            }
            .tabItem {
                Label(AppSection.statistics.title, systemImage: AppSection.statistics.systemImage)
            }
            .tag(AppSection.statistics)

            NavigationStack {
                SettingsView(embeddedInTab: true)
            }
            .tabItem {
                Label(AppSection.settings.title, systemImage: AppSection.settings.systemImage)
            }
            .tag(AppSection.settings)
        }
    }
}

/// Compact (iPhone) mind-map tab: folders & documents list pushing into the canvas.
struct MindMapCompactWorkspace: View {
    @Environment(AppModel.self) private var app
    @State private var path: [RowID] = []

    var body: some View {
        NavigationStack(path: $path) {
            LibraryView()
                .navigationDestination(for: RowID.self) { docID in
                    DocumentView(store: app.store(for: docID), showsBackButton: true)
                        .id(docID)
                        .toolbar(.hidden, for: .navigationBar)
                        .toolbar(.hidden, for: .tabBar)
                }
        }
        .onChange(of: app.openDocumentToken) { _, _ in
            guard let id = app.selectedDocumentID else { return }
            if path.last != id {
                path = [id]
            }
        }
    }
}
#endif

// MARK: - macOS Unified 4-Tab Shell

#if os(macOS)
struct MacTabShellView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.tab {
            case .mindMap:
                MindMapSplitWorkspace()
            case .cards:
                NavigationStack {
                    CardsView()
                        .modifier(MacPrincipalTabToolbar())
                }
            case .statistics:
                NavigationStack {
                    StatisticsView()
                        .modifier(MacPrincipalTabToolbar())
                }
            case .settings:
                NavigationStack {
                    SettingsView(embeddedInTab: true)
                        .modifier(MacPrincipalTabToolbar())
                }
            }
        }
    }
}

/// Places the 4-tab Apple segmented control in the unified macOS window toolbar.
struct MacPrincipalTabToolbar: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content.toolbar {
            ToolbarItem(placement: .principal) {
                Picker("页面", selection: $app.tab) {
                    ForEach(AppSection.allCases) { section in
                        if section == .cards, app.totalDue > 0 {
                            Label("\(section.labelText) (\(app.totalDue))", systemImage: section.systemImage)
                                .tag(section)
                        } else {
                            Label(section.labelText, systemImage: section.systemImage)
                                .tag(section)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .frame(minWidth: 340, idealWidth: 420)
            }
        }
    }
}
#endif

// MARK: - Regular-width Mind Map Split Workspace (macOS & iPad)

struct MindMapSplitWorkspace: View {
    @Environment(AppModel.self) private var app
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var prompt: NamePrompt?
    @State private var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $app.selectedDocumentID) {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section("搜索结果") {
                        if hits.isEmpty {
                            Text("没有匹配的节点")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(hits) { hit in
                            Button {
                                app.open(hit.documentID, revealing: hit.nodeID)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ClozeRenderer.plainText(hit.content))
                                        .lineLimit(2)
                                    Text(hit.documentTitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    LibrarySidebarSection(prompt: $prompt, deleteTarget: $deleteTarget)
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "搜索导图节点或 #标签")
            .onChange(of: query) { _, q in hits = (try? app.search.search(q)) ?? [] }
            .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 340)
            .navigationTitle("思维导图")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            prompt = NamePrompt(kind: .newDocument(folder: nil), text: "")
                        } label: {
                            Label("新建思维导图", systemImage: "doc.badge.plus")
                        }
                        Button {
                            prompt = NamePrompt(kind: .newFolder(parent: nil), text: "")
                        } label: {
                            Label("新建文件夹", systemImage: "folder.badge.plus")
                        }
                        Divider()
                        Button {
                            app.transfer.beginImport(into: nil)
                        } label: {
                            Label("导入 Anki 牌组 (.apkg)…", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Label("新建", systemImage: "plus")
                    } primaryAction: {
                        app.createDocument()
                    }
                    .help("点击新建思维导图，长按或点箭头查看更多")
                }
            }
            .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
        } detail: {
            Group {
                if let id = app.selectedDocumentID {
                    DocumentView(
                        store: app.store(for: id),
                        onToggleSidebar: {
                            withAnimation {
                                columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
                            }
                        }
                    )
                    .id(id)
                } else {
                    ContentUnavailableView {
                        Label("选择或新建一份思维导图", systemImage: "point.3.connected.trianglepath.dotted")
                    } description: {
                        Text("在脉络中梳理知识，选中任意节点即可一键制卡。")
                    } actions: {
                        Button("新建思维导图") { app.createDocument() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            #if os(macOS)
            .modifier(MacPrincipalTabToolbar())
            #endif
        }
    }
}

// MARK: - Global presenters

/// Presents the active review session.
struct SessionPresenter: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content
        #if os(iOS)
            .fullScreenCover(item: $app.session) { session in
                ReviewSessionView(session: session)
                    .environment(app)
            }
        #else
            .sheet(item: $app.session) { session in
                ReviewSessionView(session: session)
                    .environment(app)
                    .frame(minWidth: 720, idealWidth: 860, minHeight: 600, idealHeight: 720)
            }
        #endif
    }
}

/// Wires `.apkg` import / export pickers.
struct TransferPresenter: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var transfer = app.transfer
        content
            .fileImporter(isPresented: $transfer.isPickingImport,
                          allowedContentTypes: TransferController.importTypes,
                          allowsMultipleSelection: true) { result in
                transfer.handleImportSelection(result)
            }
            .fileExporter(isPresented: $transfer.isPickingExport,
                          document: transfer.exportDocument,
                          contentType: TransferController.apkgType,
                          defaultFilename: transfer.exportFilename) { result in
                transfer.handleExportResult(result)
            }
            .overlay {
                if let status = transfer.progressMessage {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(status).font(.callout)
                    }
                    .padding(24)
                    .appleGlassBar(cornerRadius: 18)
                }
            }
    }
}

/// Auto-dismissing Apple-style capsule banner.
struct BannerOverlay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let banner = app.banner {
            HStack(spacing: 10) {
                Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(banner.isError ? .orange : .green)
                Text(banner.message)
                    .font(.callout)
                    .lineLimit(4)
                Button {
                    app.banner = nil
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .appleGlassBar(cornerRadius: 24)
            .padding(.top, 10)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: banner.id) {
                try? await Task.sleep(for: .seconds(banner.isError ? 6 : 3))
                if app.banner?.id == banner.id {
                    withAnimation { app.banner = nil }
                }
            }
        }
    }
}

#Preview {
    RootView().environment(AppModel.preview())
}
