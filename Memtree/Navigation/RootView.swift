import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Navigation route inside the compact (iPhone) Mind Map tab.
/// Keeping folders and documents in a single homogeneous route enum prevents
/// `NavigationStack(path:)` stack desynchronisation when opening/returning from subfolders.
enum MindMapRoute: Hashable {
    case folder(id: RowID, title: String)
    case document(RowID)
}

/// Sidebar selection item on macOS: the 4 primary tabs + direct document rows.
enum MacSidebarItem: Hashable {
    case tab(AppSection)
    case document(RowID)
}

/// Chooses the platform-appropriate Apple-native shell once the database is ready.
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
        MacSidebarShellView()
        #else
        IOSTabShellView()
        #endif
    }
}

// MARK: - iOS & iPadOS 4-Tab Liquid Glass Shell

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
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
    }
}

/// Compact (iPhone) mind-map tab: folders & documents pushing cleanly into `DocumentView`.
struct MindMapCompactWorkspace: View {
    @Environment(AppModel.self) private var app
    @State private var path: [MindMapRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            LibraryView(folderID: nil, folderTitle: nil)
                .navigationDestination(for: MindMapRoute.self) { route in
                    switch route {
                    case let .folder(id, title):
                        LibraryView(folderID: id, folderTitle: title)
                    case let .document(docID):
                        DocumentView(
                            store: app.store(for: docID),
                            showsBackButton: true,
                            onBack: {
                                if !path.isEmpty {
                                    path.removeLast()
                                }
                            }
                        )
                        .id(docID)
                        .navigationBarBackButtonHidden(true)
                        .toolbar(.hidden, for: .navigationBar)
                        .toolbar(.hidden, for: .tabBar)
                    }
                }
        }
        .onChange(of: app.openDocumentToken) { _, _ in
            guard let docID = app.selectedDocumentID else { return }
            let targetPath = buildRouteChain(for: docID)
            if path != targetPath {
                path = targetPath
            }
        }
        .onChange(of: app.library.documents) { _, _ in
            if case let .document(openID) = path.last, app.document(openID) == nil {
                path.removeLast()
            }
        }
    }

    /// Reconstructs the folder drill-down chain leading to `docID` so tapping `<`
    /// from an opened/created/revealed document returns cleanly to its containing folder.
    private func buildRouteChain(for docID: RowID) -> [MindMapRoute] {
        var folderRoutes: [MindMapRoute] = []
        if let doc = app.document(docID) {
            var currentFolderID = doc.folderID
            var guardCount = 0
            while let fid = currentFolderID, guardCount < 50,
                  let folder = app.folder(fid) {
                folderRoutes.insert(.folder(id: fid, title: folder.name), at: 0)
                currentFolderID = folder.parentID
                guardCount += 1
            }
        }
        folderRoutes.append(.document(docID))
        return folderRoutes
    }
}
#endif

// MARK: - macOS Left-Sidebar 4-Tab Shell

#if os(macOS)
struct MacSidebarShellView: View {
    @Environment(AppModel.self) private var app
    @State private var sidebarSelection: MacSidebarItem? = .tab(.mindMap)
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var prompt: NamePrompt?
    @State private var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $sidebarSelection) {
                Section("导航") {
                    ForEach(AppSection.allCases) { section in
                        NavigationLink(value: MacSidebarItem.tab(section)) {
                            Label(section.title, systemImage: section.systemImage)
                                .badge(section == .cards ? app.totalDue : 0)
                        }
                    }
                }

                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section("搜索结果") {
                        if hits.isEmpty {
                            Text("没有匹配的节点").foregroundStyle(.secondary)
                        }
                        ForEach(hits) { hit in
                            Button {
                                app.open(hit.documentID, revealing: hit.nodeID)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ClozeRenderer.plainText(hit.content)).lineLimit(2)
                                    Text(hit.documentTitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    Section("思维导图文档") {
                        MacFolderTree(parentID: nil, prompt: $prompt, deleteTarget: $deleteTarget)
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "搜索节点或 #标签")
            .onChange(of: query) { _, q in hits = (try? app.search.search(q)) ?? [] }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
            .navigationTitle("Memtree")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NewAndImportMenu(folderID: nil, prompt: $prompt)
                }
            }
            .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
        } detail: {
            detailContent
        }
        .onAppear {
            sidebarSelection = .tab(app.tab)
        }
        .onChange(of: sidebarSelection) { _, newValue in
            switch newValue {
            case .tab(let section):
                if app.tab != section { app.tab = section }
            case .document(let docID):
                if app.tab != .mindMap { app.tab = .mindMap }
                if app.selectedDocumentID != docID { app.selectedDocumentID = docID }
            case nil:
                break
            }
        }
        .onChange(of: app.tab) { _, newTab in
            switch newTab {
            case .mindMap:
                // Preserve explicit user click on `.tab(.mindMap)` or an already open `.document(...)`.
                if sidebarSelection == .tab(.mindMap) { break }
                if case .document = sidebarSelection { break }
                sidebarSelection = .tab(.mindMap)
            default:
                if sidebarSelection != .tab(newTab) {
                    sidebarSelection = .tab(newTab)
                }
            }
        }
        .onChange(of: app.openDocumentToken) { _, _ in
            if let id = app.selectedDocumentID {
                sidebarSelection = .document(id)
            }
        }
        .onChange(of: app.library.documents) { _, _ in
            if case let .document(openID) = sidebarSelection, app.document(openID) == nil {
                sidebarSelection = .tab(.mindMap)
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch sidebarSelection {
        case .tab(.cards):
            NavigationStack { CardsView() }
        case .tab(.statistics):
            NavigationStack { StatisticsView() }
        case .tab(.settings):
            NavigationStack { SettingsView(embeddedInTab: true) }
        case .document(let docID):
            DocumentView(
                store: app.store(for: docID),
                showsBackButton: true,
                onBack: {
                    sidebarSelection = .tab(.mindMap)
                }
            )
            .id(docID)
        case .tab(.mindMap), nil:
            NavigationStack {
                LibraryView(folderID: nil, folderTitle: nil)
            }
        }
    }
}

private struct MacFolderTree: View {
    @Environment(AppModel.self) private var app
    let parentID: RowID?
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        ForEach(app.folders(in: parentID)) { folder in
            MacFolderRow(folder: folder, prompt: $prompt, deleteTarget: $deleteTarget)
        }
        ForEach(app.documents(in: parentID)) { doc in
            NavigationLink(value: MacSidebarItem.document(doc.id!)) {
                Label(doc.title, systemImage: "point.3.connected.trianglepath.dotted")
                    .badge(app.library.counts[doc.id!]?.dueTotal ?? 0)
            }
            .contextMenu {
                DocumentContextMenuItems(doc: doc, prompt: $prompt, deleteTarget: $deleteTarget)
            }
            .draggable(DraggedDocument(id: doc.id!))
        }
    }
}

private struct MacFolderRow: View {
    @Environment(AppModel.self) private var app
    let folder: Folder
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?
    @State private var isExpanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            MacFolderTree(parentID: folder.id, prompt: $prompt, deleteTarget: $deleteTarget)
        } label: {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            } label: {
                Label(folder.name, systemImage: isExpanded ? "folder.fill" : "folder")
                    .symbolRenderingMode(.hierarchical)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                FolderContextMenuItems(folder: folder, prompt: $prompt, deleteTarget: $deleteTarget)
            }
            .dropDestination(for: DraggedDocument.self) { items, _ in
                for item in items { app.perform { try app.outline.moveDocument(item.id, toFolder: folder.id) } }
                return true
            }
        }
    }
}
#endif

// MARK: - iPad Regular-width Mind Map Split Workspace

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
                            Text("没有匹配的节点").foregroundStyle(.secondary)
                        }
                        ForEach(hits) { hit in
                            Button {
                                app.open(hit.documentID, revealing: hit.nodeID)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ClozeRenderer.plainText(hit.content)).lineLimit(2)
                                    Text(hit.documentTitle).font(.caption).foregroundStyle(.secondary)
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
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
            .navigationTitle("思维导图")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NewAndImportMenu(folderID: nil, prompt: $prompt)
                }
            }
            .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
        } detail: {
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
                    Text("支持新建导图，或直接导入 XMind / OPML / Markdown 与 AI 生成结构。")
                } actions: {
                    HStack(spacing: 12) {
                        Button("新建思维导图") { app.createDocument() }
                            .buttonStyle(.borderedProminent)
                        Button("导入导图 / AI 结构…") { app.transfer.beginMindMapImport() }
                            .buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

// MARK: - Global presenters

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

/// Wires `.apkg` and Mind Map / AI import / export pickers and sheets.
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
            .fileImporter(isPresented: $transfer.isPickingMindMapFile,
                          allowedContentTypes: TransferController.mindMapImportTypes,
                          allowsMultipleSelection: true) { result in
                transfer.handleMindMapFileSelection(result)
            }
            .fileExporter(isPresented: $transfer.isPickingExport,
                          document: transfer.exportDocument,
                          contentType: TransferController.apkgType,
                          defaultFilename: transfer.exportFilename) { result in
                transfer.handleExportResult(result)
            }
            .sheet(isPresented: $transfer.isShowingMindMapImportSheet) {
                MindMapImportSheet()
                    .environment(app)
            }
            .overlay {
                if let status = transfer.progressMessage {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(status).font(.callout)
                    }
                    .padding(24)
                    .appleGlassBar(cornerRadius: 20)
                }
            }
    }
}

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
