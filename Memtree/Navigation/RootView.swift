import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Navigation route inside the compact (iPhone) `文件` tab.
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

// MARK: - iOS & iPadOS Floating Liquid Glass 4-Tab Shell

#if os(iOS)
struct IOSTabShellView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// Hidden automatically on iPhone when a document canvas is pushed so the mind-map
    /// floating editing dock occupies the bottom space cleanly.
    @State private var isCompactDocumentOpen = false

    var body: some View {
        @Bindable var app = app
        ZStack(alignment: .bottom) {
            TabView(selection: $app.tab) {
                Group {
                    if horizontalSizeClass == .regular {
                        MindMapSplitWorkspace()
                    } else {
                        MindMapCompactWorkspace(isDocumentOpen: $isCompactDocumentOpen)
                    }
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(AppSection.mindMap)

                NavigationStack {
                    CardsView()
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(AppSection.cards)

                NavigationStack {
                    StatisticsView()
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(AppSection.statistics)

                NavigationStack {
                    SettingsView(embeddedInTab: true)
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(AppSection.settings)
            }

            if !(app.tab == .mindMap && horizontalSizeClass != .regular && isCompactDocumentOpen) {
                IOSLiquidGlassTabBar(
                    selection: $app.tab,
                    dueBadge: app.totalDue,
                    hapticsEnabled: app.preferences.enableHaptics
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(30)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: isCompactDocumentOpen)
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: app.tab)
    }
}

/// Floating iOS 27 Liquid Glass Tab Bar matching the reference UI:
/// - Full-width optical glass capsule refracting scrolling content underneath
/// - Pure monochrome black/white icons & labels (`Color.primary`)
/// - Soft smoky frosted active tab pill (`black 0.075` light / `white 0.16` dark)
/// - Snappy SF Symbol layered bounce + spring scale hop whenever a tab icon is tapped
private struct IOSLiquidGlassTabBar: View {
    @Binding var selection: AppSection
    let dueBadge: Int
    let hapticsEnabled: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var glassTabNamespace
    @State private var tapCounters: [AppSection: Int] = [:]
    @State private var pulsingSection: AppSection?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppSection.allCases) { section in
                let isSelected = selection == section
                let bounceValue = tapCounters[section, default: 0]
                let isPulsing = pulsingSection == section

                Button {
                    triggerTapAnimation(for: section)
                    if selection != section {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                            selection = section
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: section.systemImage)
                                .symbolVariant(isSelected ? .fill : .none)
                                .font(.system(size: 19, weight: isSelected ? .bold : .semibold))
                                .symbolEffect(.bounce.up.byLayer, value: bounceValue)
                                .scaleEffect(isPulsing ? 1.18 : 1.0)
                                .offset(y: isPulsing ? -2.0 : 0)
                                .animation(.interpolatingSpring(stiffness: 430, damping: 15), value: isPulsing)
                                .frame(height: 22)

                            if section == .cards && dueBadge > 0 {
                                Text(dueBadge > 99 ? "99+" : "\(dueBadge)")
                                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color(red: 0.94, green: 0.27, blue: 0.24)))
                                    .offset(x: 12, y: -4)
                            }
                        }

                        Text(section.title)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.84))
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(
                                    colorScheme == .dark
                                        ? Color.white.opacity(0.16)
                                        : Color.black.opacity(0.075)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            colorScheme == .dark
                                                ? Color.white.opacity(0.18)
                                                : Color.white.opacity(0.55),
                                            lineWidth: 0.7
                                        )
                                )
                                .matchedGeometryEffect(id: "activeIOSLiquidTab", in: glassTabNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .frame(maxWidth: 500)
        .appleGlassBar(cornerRadius: 31, opticalRefraction: true)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func triggerTapAnimation(for section: AppSection) {
        Haptics.softTap(enabled: hapticsEnabled)
        tapCounters[section, default: 0] += 1
        pulsingSection = section
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(165))
            if pulsingSection == section {
                pulsingSection = nil
            }
        }
    }
}

/// Compact (iPhone) `文件` tab: folders & documents pushing cleanly into `DocumentView`.
struct MindMapCompactWorkspace: View {
    @Environment(AppModel.self) private var app
    @Binding var isDocumentOpen: Bool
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
        .onChange(of: path, initial: true) { _, newPath in
            let hasDoc = newPath.contains {
                if case .document = $0 { return true }
                return false
            }
            if isDocumentOpen != hasDoc {
                isDocumentOpen = hasDoc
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
    @State private var macTabBounce: [AppSection: Int] = [:]

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $sidebarSelection) {
                Section("导航") {
                    ForEach(AppSection.allCases) { section in
                        NavigationLink(value: MacSidebarItem.tab(section)) {
                            Label {
                                Text(section.title)
                            } icon: {
                                Image(systemName: section.systemImage)
                                    .foregroundStyle(.primary)
                                    .symbolEffect(.bounce, value: macTabBounce[section, default: 0])
                            }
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
                    Section("文件夹与文档") {
                        MacFolderTree(parentID: nil, prompt: $prompt, deleteTarget: $deleteTarget)
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "搜索文件节点或 #标签")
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
                macTabBounce[section, default: 0] += 1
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
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "folder.fill" : "folder")
                        .foregroundStyle(folder.displayColor)
                    Text(folder.name)
                        .lineLimit(1)
                }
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

// MARK: - iPad Regular-width Files Split Workspace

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
            .searchable(text: $query, placement: .sidebar, prompt: "搜索文件节点或 #标签")
            .onChange(of: query) { _, q in hits = (try? app.search.search(q)) ?? [] }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
            .navigationTitle("文件")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NewAndImportMenu(folderID: nil, prompt: $prompt)
                }
            }
            .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
            #if os(iOS)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 80) }
            #endif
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
                #if os(iOS)
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 68) }
                #endif
            } else {
                ContentUnavailableView {
                    Label("选择或新建一份文件", systemImage: "folder")
                } description: {
                    Text("轻点左上角侧边栏「+」即可新建思维导图、导入思维导图或导入 Anki 牌组。")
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
            .sheet(isPresented: $transfer.isShowingApkgImportPrompt) {
                ApkgImportPromptSheet()
                    .environment(app)
            }
            .sheet(isPresented: $transfer.isShowingApkgExportPrompt) {
                ApkgExportPromptSheet()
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
