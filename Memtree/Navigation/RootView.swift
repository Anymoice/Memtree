import CoreSpotlight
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
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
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
                    @Bindable var bindableApp = app
                    platformShell
                        .modifier(SessionPresenter())
                        .modifier(TransferPresenter())
                        .sheet(isPresented: $bindableApp.showGlobalSearch) {
                            GlobalSearchSheet()
                        }
                        .sheet(isPresented: $bindableApp.showTrashSheet) {
                            TrashSheet()
                        }
                }
            }
            .overlay(alignment: .top) { BannerOverlay() }

            if app.biometricLock.isLocked {
                BiometricLockShieldView(controller: app.biometricLock)
                    .transition(.opacity)
                    .zIndex(999)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                app.isAppInForeground = false
                app.biometricLock.handleSceneBackground()
            case .active:
                app.isAppInForeground = true
                app.biometricLock.handleSceneActive()
                app.lanSync.handleAppDidBecomeActive()
                Task {
                    await app.webdav.checkRemoteAndSyncIfChanged()
                    await app.syncSystemReminders(requestPermission: false)
                }
            case .inactive:
                app.isAppInForeground = false
            @unknown default:
                break
            }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
                app.handleSpotlightActivity(identifier)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .memtreeShortcutStartReview)) { _ in
            guard !app.biometricLock.isLocked else { return }
            app.tab = .cards
            app.startReview(.daily(documentID: nil))
        }
        .onReceive(NotificationCenter.default.publisher(for: .memtreeShortcutCreateMap)) { note in
            guard !app.biometricLock.isLocked else { return }
            let rawTitle = (note.userInfo?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalTitle = (rawTitle?.isEmpty == false) ? rawTitle! : "新建思维导图"
            _ = app.createDocument(in: nil, title: finalTitle)
        }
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

// MARK: - iOS & iPadOS 100% Genuine Apple Native TabView Shell

#if os(iOS)
struct IOSTabShellView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                modernTabView
                    .tabBarMinimizeBehavior(app.preferences.collapseTabBarOnScroll ? .onScrollDown : .never)
            } else if #available(iOS 18.0, *) {
                modernTabView
            } else {
                legacyTabView
            }
        }
        .nativeSelectionFeedback(trigger: app.tab, enabled: app.preferences.enableHaptics)
    }

    @available(iOS 18.0, *)
    private var modernTabView: some View {
        @Bindable var app = app
        return TabView(selection: $app.tab) {
            Tab(AppSection.mindMap.labelText, systemImage: AppSection.mindMap.systemImage, value: AppSection.mindMap) {
                filesWorkspace
            }

            Tab(AppSection.cards.labelText, systemImage: AppSection.cards.systemImage, value: AppSection.cards) {
                NavigationStack {
                    CardsView()
                }
            }
            .badge(app.totalDue)

            Tab(AppSection.statistics.labelText, systemImage: AppSection.statistics.systemImage, value: AppSection.statistics) {
                NavigationStack {
                    StatisticsView()
                }
            }

            Tab(AppSection.settings.labelText, systemImage: AppSection.settings.systemImage, value: AppSection.settings) {
                NavigationStack {
                    SettingsView(embeddedInTab: true)
                }
            }
        }
    }

    private var legacyTabView: some View {
        @Bindable var app = app
        return TabView(selection: $app.tab) {
            filesWorkspace
                .tabItem { Label(AppSection.mindMap.title, systemImage: AppSection.mindMap.systemImage) }
                .tag(AppSection.mindMap)

            NavigationStack {
                CardsView()
            }
            .tabItem { Label(AppSection.cards.title, systemImage: AppSection.cards.systemImage) }
            .badge(app.totalDue)
            .tag(AppSection.cards)

            NavigationStack {
                StatisticsView()
            }
            .tabItem { Label(AppSection.statistics.title, systemImage: AppSection.statistics.systemImage) }
            .tag(AppSection.statistics)

            NavigationStack {
                SettingsView(embeddedInTab: true)
            }
            .tabItem { Label(AppSection.settings.title, systemImage: AppSection.settings.systemImage) }
            .tag(AppSection.settings)
        }
    }

    @ViewBuilder
    private var filesWorkspace: some View {
        if horizontalSizeClass == .regular {
            MindMapSplitWorkspace()
        } else {
            MindMapCompactWorkspace()
        }
    }
}

/// Compact (iPhone) `文件` tab: folders & documents pushing cleanly into `DocumentView`
/// with genuine Apple `NavigationStack` back button, interactive edge swipe-back, and native tab-bar hiding.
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
                        CompactDocumentRouteHost(initialDocID: docID)
                            .toolbar(.hidden, for: .tabBar)
                    }
                }
        }
        .onChange(of: app.openDocumentToken) { _, _ in
            guard let docID = app.selectedDocumentID else { return }
            if case .document = path.last {
                // Already inside the warm multi-open document host; swap active tab in 0ms without push/pop.
                return
            }
            let targetPath = buildRouteChain(for: docID)
            if path != targetPath {
                path = targetPath
            }
        }
        .onChange(of: app.selectedDocumentID) { _, newSelected in
            if newSelected == nil, case .document = path.last {
                path.removeLast()
            }
        }
        .onChange(of: app.library.folders) { _, _ in
            pruneDeletedRoutes()
        }
        .onChange(of: app.library.documents) { _, _ in
            pruneDeletedRoutes()
        }
    }

    private func pruneDeletedRoutes() {
        let liveFolderIDs = Set(app.library.folders.compactMap(\.id))
        let liveDocIDs = Set(app.library.documents.compactMap(\.id))
        let filtered = path.filter { route in
            switch route {
            case let .folder(fid, _):
                return liveFolderIDs.contains(fid)
            case let .document(did):
                return liveDocIDs.contains(did)
            }
        }
        if filtered != path {
            path = filtered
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

/// Keeps a single pushed `DocumentView` alive across multi-open tab switches on iPhone
/// so tapping another open tab swaps the active mind map in 0ms with zero NavigationStack animation.
private struct CompactDocumentRouteHost: View {
    @Environment(AppModel.self) private var app
    let initialDocID: RowID
    @State private var currentDocID: RowID

    init(initialDocID: RowID) {
        self.initialDocID = initialDocID
        self._currentDocID = State(initialValue: initialDocID)
    }

    var body: some View {
        DocumentView(store: app.store(for: currentDocID))
            .onAppear {
                if app.selectedDocumentID != currentDocID {
                    app.selectedDocumentID = currentDocID
                }
                app.registerOpenDocumentTab(currentDocID)
            }
            .onChange(of: app.openDocumentToken) { _, _ in
                if let id = app.selectedDocumentID, id != currentDocID {
                    currentDocID = id
                }
            }
            .onChange(of: app.selectedDocumentID) { _, newSelected in
                if let id = newSelected, id != currentDocID {
                    currentDocID = id
                }
            }
    }
}
#endif

// MARK: - macOS Native Floating Liquid Glass Left-Sidebar Shell

#if os(macOS)
struct MacSidebarShellView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var sidebarSelection: MacSidebarItem? = .tab(.mindMap)
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var prompt: NamePrompt?
    @State private var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            VStack(spacing: 0) {
                // Clean flat search field (no glass bezel)
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("搜索文件节点或 #标签", text: $query)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06))
                )
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)

                List {
                    Section {
                        ForEach(AppSection.allCases) { section in
                            let isSelected = (sidebarSelection == .tab(section))
                            Button {
                                var tx = Transaction(animation: nil)
                                tx.disablesAnimations = true
                                withTransaction(tx) {
                                    sidebarSelection = .tab(section)
                                    if app.tab != section { app.tab = section }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: section.systemImage)
                                        .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                                        .frame(width: 18)
                                    Text(section.title)
                                        .font(.body.weight(isSelected ? .semibold : .regular))
                                    Spacer()
                                    if section == .cards && app.totalDue > 0 {
                                        Text("\(app.totalDue)")
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .foregroundStyle(Color.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09) : Color.clear)
                                    .padding(.horizontal, 4)
                            )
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
                            MacFolderTree(
                                parentID: nil,
                                sidebarSelection: $sidebarSelection,
                                prompt: $prompt,
                                deleteTarget: $deleteTarget
                            )
                        }
                    }
                }
                .listStyle(.sidebar)
            }
            .task(id: query) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    hits = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                hits = await app.searchAsync(trimmed)
            }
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
                .transaction { tx in
                    tx.animation = nil
                }
        }
        .nativeSelectionFeedback(trigger: sidebarSelection, enabled: app.preferences.enableHaptics)
        .onAppear {
            sidebarSelection = .tab(app.tab)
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
        .onChange(of: app.selectedDocumentID) { _, newSelected in
            if let newSelected {
                if case .document = sidebarSelection, sidebarSelection != .document(newSelected) {
                    sidebarSelection = .document(newSelected)
                }
            } else if case .document = sidebarSelection {
                sidebarSelection = .tab(.mindMap)
            }
        }
        .onChange(of: app.library.documents) { _, docs in
            let liveIDs = Set(docs.compactMap(\.id))
            if case let .document(openID) = sidebarSelection, !liveIDs.contains(openID) {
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
            if app.library.documents.contains(where: { $0.id == docID }) {
                NavigationStack {
                    DocumentView(
                        store: app.store(for: docID),
                        onBackToFiles: {
                            sidebarSelection = .tab(.mindMap)
                        }
                    )
                }
            } else {
                NavigationStack {
                    LibraryView(folderID: nil, folderTitle: nil)
                }
            }
        case .tab(.mindMap), nil:
            NavigationStack {
                LibraryView(folderID: nil, folderTitle: nil)
            }
        }
    }
}

private struct MacFolderTree: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    let parentID: RowID?
    @Binding var sidebarSelection: MacSidebarItem?
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        ForEach(app.folders(in: parentID)) { folder in
            if folder.id != nil {
                MacFolderRow(
                    folder: folder,
                    sidebarSelection: $sidebarSelection,
                    prompt: $prompt,
                    deleteTarget: $deleteTarget
                )
            }
        }
        ForEach(app.documents(in: parentID)) { doc in
            if let docID = doc.id {
                let isSelected = (sidebarSelection == .document(docID))
                Button {
                    var tx = Transaction(animation: nil)
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        sidebarSelection = .document(docID)
                        app.open(docID)
                    }
                } label: {
                    HStack(spacing: 8) {
                        if doc.isCardDeck {
                            Image(systemName: "rectangle.stack.fill")
                                .font(.system(size: 13.5))
                                .frame(width: 18)
                        } else {
                            Image.mindMapModeIcon
                                .font(.system(size: 13.5))
                                .frame(width: 18)
                        }
                        Text(doc.title)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer()
                        let due = app.library.counts[docID]?.dueTotal ?? 0
                        if due > 0 {
                            Text("\(due)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09) : Color.clear)
                        .padding(.horizontal, 4)
                )
                .contextMenu {
                    DocumentContextMenuItems(doc: doc, prompt: $prompt, deleteTarget: $deleteTarget)
                }
                .draggable(DraggedDocument(id: docID))
            }
        }
    }
}

private struct MacFolderRow: View {
    @Environment(AppModel.self) private var app
    let folder: Folder
    @Binding var sidebarSelection: MacSidebarItem?
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?
    @State private var isExpanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            MacFolderTree(
                parentID: folder.id,
                sidebarSelection: $sidebarSelection,
                prompt: $prompt,
                deleteTarget: $deleteTarget
            )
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

// MARK: - iPad Regular-Width Native Split Workspace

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
            .task(id: query) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    hits = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                hits = await app.searchAsync(trimmed)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
            .navigationTitle("文件")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NewAndImportMenu(folderID: nil, prompt: $prompt)
                }
            }
            .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
        } detail: {
            if let id = app.selectedDocumentID,
               app.library.documents.contains(where: { $0.id == id }) {
                NavigationStack {
                    DocumentView(store: app.store(for: id))
                }
            } else {
                ScrollView {
                    VStack(spacing: 20) {
                        TodayTodoDashboardCard()
                            .padding(.horizontal, 20)
                            .padding(.top, 16)
                            .frame(maxWidth: 640)

                        ContentUnavailableView {
                            Label("选择或新建一份文件", systemImage: "folder")
                        } description: {
                            Text("轻点侧边栏右上角「+」即可新建思维导图、导入思维导图或导入 Anki 牌组。")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

// MARK: - Global Presenters

struct SessionPresenter: ViewModifier {
    @Environment(AppModel.self) private var app
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    func body(content: Content) -> some View {
        @Bindable var app = app
        content
            #if os(macOS)
            .onChange(of: app.isPresentingNewStandaloneCard) { _, shouldOpen in
                if shouldOpen {
                    app.isPresentingNewStandaloneCard = false
                    openWindow(id: "new-standalone-card")
                }
            }
            #else
            .sheet(isPresented: $app.isPresentingNewStandaloneCard) {
                StandaloneCardCreatorSheet(
                    initialDeckID: app.newStandaloneCardDeckID,
                    initialFolderID: app.newStandaloneCardFolderID
                )
                .environment(app)
            }
            #endif
        #if os(iOS)
            .fullScreenCover(item: $app.session) { session in
                ZStack {
                    ReviewSessionView(session: session)
                        .environment(app)
                    if app.biometricLock.isLocked {
                        BiometricLockShieldView(controller: app.biometricLock)
                    }
                }
            }
        #else
            .sheet(item: $app.session) { session in
                ZStack {
                    ReviewSessionView(session: session)
                        .environment(app)
                    if app.biometricLock.isLocked {
                        BiometricLockShieldView(controller: app.biometricLock)
                    }
                }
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
            HStack(spacing: 7) {
                Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(banner.isError ? .orange : .green)
                Text(banner.message)
                    #if os(iOS)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                    #else
                    .font(.callout)
                    .lineLimit(3)
                    #endif
                Button {
                    app.banner = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            #if os(iOS)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .fixedSize(horizontal: true, vertical: false)
            .appleGlassBar(cornerRadius: 16)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            #else
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .appleGlassBar(cornerRadius: 22)
            .padding(.top, 10)
            #endif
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
