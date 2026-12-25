import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Rename / create prompt state shared by library UIs.
struct NamePrompt: Identifiable {
    enum Kind {
        case newFolder(parent: RowID?)
        case renameFolder(RowID)
        case newDocument(folder: RowID?)
        case renameDocument(RowID)
    }
    let id = UUID()
    var kind: Kind
    var text: String

    var title: String {
        switch kind {
        case .newFolder: "新建文件夹"
        case .renameFolder: "重命名文件夹"
        case .newDocument: "新建思维导图"
        case .renameDocument: "重命名文档"
        }
    }
}

extension AppModel {
    func commit(_ prompt: NamePrompt) {
        let name = prompt.text
        perform {
            switch prompt.kind {
            case .newFolder(let parent): try outline.createFolder(name: name, parentID: parent)
            case .renameFolder(let id): try outline.renameFolder(id, to: name)
            case .newDocument(let folder): _ = createDocument(in: folder, title: name)
            case .renameDocument(let id): try outline.renameDocument(id, to: name)
            }
        }
    }
}

/// Shared native Apple "+" toolbar menu for creating a mind map, folder, importing mind maps, PDF outlines, Anki decks, or opening knowledge tools.
struct NewAndImportMenu: View {
    @Environment(AppModel.self) private var app
    let folderID: RowID?
    @Binding var prompt: NamePrompt?
    @State private var showPDFImporter = false
    @State private var showKnowledgeGraph = false
    @State private var showPomodoro = false

    var body: some View {
        Menu {
            Button {
                app.createDocument(in: folderID)
            } label: {
                Label("新建思维导图", systemImage: "doc.badge.plus")
            }
            Button {
                app.presentNewStandaloneCard(folderID: folderID)
            } label: {
                Label("新建卡片", systemImage: "rectangle.stack.badge.plus")
            }
            Button {
                prompt = NamePrompt(kind: .newFolder(parent: folderID), text: "")
            } label: {
                Label("新建文件夹", systemImage: "folder.badge.plus")
            }
            Divider()
            Button {
                app.transfer.beginMindMapImport(intoFolder: folderID)
            } label: {
                Label("导入思维导图", systemImage: "sparkles.rectangle.stack")
            }
            Button {
                showPDFImporter = true
            } label: {
                Label("PDF 目录转思维导图", systemImage: "doc.text.magnifyingglass")
            }
            Button {
                app.transfer.beginImport(into: folderID)
            } label: {
                Label("导入 Anki 牌组", systemImage: "square.and.arrow.down")
            }
            Divider()
            Button {
                showKnowledgeGraph = true
            } label: {
                Label("全局知识图谱（双链星图）", systemImage: "network")
            }
            Button {
                showPomodoro = true
            } label: {
                Label("专注番茄钟与今日成就", systemImage: "timer")
            }
            Divider()
            Button {
                app.showGlobalSearch = true
            } label: {
                Label("全局搜索", systemImage: "magnifyingglass")
            }
            Button {
                app.showTrashSheet = true
            } label: {
                Label("最近删除", systemImage: "trash")
            }
        } label: {
            Label("新建与导入", systemImage: "plus")
        }
        .sheet(isPresented: $showKnowledgeGraph) {
            KnowledgeGraphSheet()
                .environment(app)
        }
        .sheet(isPresented: $showPomodoro) {
            FocusPomodoroSheet()
                .environment(app)
        }
        .fileImporter(
            isPresented: $showPDFImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                do {
                    let doc = try PDFOutlineMindMapImporter.importPDF(at: url, into: app.outline, folderID: folderID)
                    if let docID = doc.id {
                        app.open(docID)
                    }
                    app.info("已从 PDF 目录生成导图「\(doc.title)」")
                } catch {
                    app.show(error)
                }
            }
        }
    }
}

/// Reusable vivid multi-colour picker menu for customising a folder's colour on both macOS and iOS.
struct FolderColorMenuContent: View {
    @Environment(AppModel.self) private var app
    let folder: Folder

    var body: some View {
        Button {
            if let id = folder.id {
                app.perform { try app.outline.setFolderColor(id, nil) }
            }
        } label: {
            Label {
                Text(folder.color == nil ? "✓ 默认天蓝" : "默认天蓝")
            } icon: {
                NodeColor.defaultFolderSwatchImage
            }
        }
        Divider()
        ForEach(NodeColor.allCases, id: \.self) { c in
            Button {
                if let id = folder.id {
                    app.perform { try app.outline.setFolderColor(id, c) }
                }
            } label: {
                Label {
                    Text(folder.color == c ? "✓ \(c.title)" : c.title)
                } icon: {
                    c.swatchImage
                }
            }
        }
    }
}

struct FolderContextMenuItems: View {
    @Environment(AppModel.self) private var app
    let folder: Folder
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        Button {
            prompt = NamePrompt(kind: .newDocument(folder: folder.id), text: "")
        } label: {
            Label("新建思维导图", systemImage: "doc.badge.plus")
        }
        Button {
            app.presentNewStandaloneCard(folderID: folder.id)
        } label: {
            Label("新建卡片", systemImage: "rectangle.stack.badge.plus")
        }
        Button {
            prompt = NamePrompt(kind: .newFolder(parent: folder.id), text: "")
        } label: {
            Label("新建子文件夹", systemImage: "folder.badge.plus")
        }
        Menu {
            FolderColorMenuContent(folder: folder)
        } label: {
            Label("文件夹颜色", systemImage: "paintpalette")
        }
        Divider()
        Button {
            app.transfer.beginMindMapImport(intoFolder: folder.id)
        } label: {
            Label("导入思维导图", systemImage: "sparkles.rectangle.stack")
        }
        Button {
            app.transfer.beginImport(into: folder.id)
        } label: {
            Label("导入 Anki 牌组", systemImage: "square.and.arrow.down")
        }
        Button {
            app.transfer.beginExport(documentIDs: app.library.documents.filter { $0.folderID == folder.id }.compactMap(\.id))
        } label: {
            Label("导出为 Anki 牌组…", systemImage: "square.and.arrow.up")
        }
        Divider()
        Button {
            if let fid = folder.id {
                prompt = NamePrompt(kind: .renameFolder(fid), text: folder.name)
            }
        } label: {
            Label("重命名", systemImage: "pencil")
        }
        Button(role: .destructive) {
            deleteTarget = .folder(folder)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }
}

struct DocumentContextMenuItems: View {
    @Environment(AppModel.self) private var app
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    let doc: Document
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        #if os(macOS)
        if !doc.isCardDeck, let did = doc.id {
            Button {
                openWindow(id: "document-window", value: did)
            } label: {
                Label("在新窗口中打开", systemImage: "macwindow.badge.plus")
            }
            Divider()
        }
        #endif
        Button {
            app.startReview(.daily(documentID: doc.id))
        } label: {
            Label("复习此文档卡片", systemImage: "play")
        }
        Button {
            if let did = doc.id {
                app.transfer.beginExport(documentIDs: [did])
            }
        } label: {
            Label("导出为 Anki 牌组…", systemImage: "square.and.arrow.up")
        }
        Menu {
            Button("根目录") {
                if let did = doc.id {
                    app.perform { try app.outline.moveDocument(did, toFolder: nil) }
                }
            }
            ForEach(app.library.folders) { f in
                Button(f.name) {
                    if let did = doc.id {
                        app.perform { try app.outline.moveDocument(did, toFolder: f.id) }
                    }
                }
            }
        } label: {
            Label("移动到", systemImage: "folder")
        }
        Divider()
        Button {
            if let did = doc.id {
                prompt = NamePrompt(kind: .renameDocument(did), text: doc.title)
            }
        } label: {
            Label("重命名", systemImage: "pencil")
        }
        Button(role: .destructive) {
            deleteTarget = .document(doc)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }
}

/// Recursive folder/document tree for the iPad split sidebar.
struct LibrarySidebarSection: View {
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        Section {
            TodayTodoDashboardCard(compactSidebar: true)
        } header: {
            Text("待办")
        }
        Section("全部文件") {
            FolderContents(parentID: nil, prompt: $prompt, deleteTarget: $deleteTarget)
        }
    }
}

enum LibraryDeleteTarget: Identifiable {
    case folder(Folder), document(Document)
    var id: String {
        switch self {
        case .folder(let f): "f\(f.id ?? 0)"
        case .document(let d): "d\(d.id ?? 0)"
        }
    }
    var name: String {
        switch self {
        case .folder(let f): f.name
        case .document(let d): d.title
        }
    }
}

struct FolderContents: View {
    @Environment(AppModel.self) private var app
    let parentID: RowID?
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        ForEach(app.folders(in: parentID)) { folder in
            if folder.id != nil {
                SplitSidebarFolderRow(folder: folder, prompt: $prompt, deleteTarget: $deleteTarget)
            }
        }
        ForEach(app.documents(in: parentID)) { doc in
            if let docID = doc.id {
                NavigationLink(value: docID) {
                    Label {
                        Text(doc.title)
                    } icon: {
                        if doc.isCardDeck {
                            Image(systemName: "rectangle.stack.fill")
                        } else {
                            Image.mindMapModeIcon
                        }
                    }
                    .badge(app.library.counts[docID]?.dueTotal ?? 0)
                }
                .contextMenu {
                    DocumentContextMenuItems(doc: doc, prompt: $prompt, deleteTarget: $deleteTarget)
                }
                .draggable(DraggedDocument(id: docID))
            }
        }
    }
}

private struct SplitSidebarFolderRow: View {
    @Environment(AppModel.self) private var app
    let folder: Folder
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?
    @State private var isExpanded = true

    var body: some View {
        let dueCount = folder.id.map { app.aggregatedCounts(inFolder: $0).dueTotal } ?? 0
        DisclosureGroup(isExpanded: $isExpanded) {
            FolderContents(parentID: folder.id, prompt: $prompt, deleteTarget: $deleteTarget)
        } label: {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "folder.fill" : "folder")
                        .foregroundStyle(folder.displayColor)
                    Text(folder.name)
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .badge(dueCount)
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

struct DraggedDocument: Codable, Transferable {
    var id: RowID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data)
    }
}

struct LibraryDialogs: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    func body(content: Content) -> some View {
        content
            .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
                TextField("名称", text: Binding(get: { prompt?.text ?? "" }, set: { prompt?.text = $0 }))
                Button("取消", role: .cancel) { prompt = nil }
                Button("确定") {
                    if let p = prompt { app.commit(p) }
                    prompt = nil
                }
            }
            .confirmationDialog("删除「\(deleteTarget?.name ?? "")」？", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
                Button("删除（含所有节点与卡片）", role: .destructive) {
                    let target = deleteTarget
                    deleteTarget = nil
                    switch target {
                    case .folder(let f):
                        if let fid = f.id {
                            app.deleteFolderSafely(fid)
                        }
                    case .document(let d):
                        if let did = d.id {
                            app.deleteDocumentSafely(did)
                        }
                    case nil:
                        break
                    }
                }
            } message: {
                Text("此操作无法撤销。复习历史与编辑字数会保留在统计中。")
            }
    }
}

enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case recent
    case title
    case due

    var id: Self { self }

    var title: String {
        switch self {
        case .recent: "按最近更新"
        case .title: "按名称排序"
        case .due: "按待复习数"
        }
    }

    var systemImage: String {
        switch self {
        case .recent: "clock"
        case .title: "textformat.abc"
        case .due: "flame"
        }
    }
}

/// 100% genuine Apple-native `文件` browser:
/// - Top `待办` dashboard card on root home showing today's date, checkable daily todos, and custom countdown
/// - System `.searchable` search bar (renders as native Liquid Glass capsule on iOS 26/27 & macOS 26/27)
/// - System `NavigationStack` back button & edge swipe-back gesture
/// - System `ToolbarItemGroup` grouping `+` and `⋯` into a genuine Liquid Glass toolbar capsule
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    var folderID: RowID? = nil
    var folderTitle: String? = nil
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var prompt: NamePrompt?
    @State private var deleteTarget: LibraryDeleteTarget?
    @AppStorage("library.sortOrder") private var sortOrder: LibrarySortOrder = .recent

    private var sortedDocuments: [Document] {
        let docs = app.documents(in: folderID)
        switch sortOrder {
        case .recent:
            return docs.sorted { $0.updatedAt > $1.updatedAt }
        case .title:
            return docs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .due:
            return docs.sorted {
                let d0 = $0.id.flatMap { app.library.counts[$0]?.dueTotal } ?? 0
                let d1 = $1.id.flatMap { app.library.counts[$0]?.dueTotal } ?? 0
                if d0 != d1 { return d0 > d1 }
                return $0.updatedAt > $1.updatedAt
            }
        }
    }

    var body: some View {
        List {
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section("搜索结果（\(hits.count)）") {
                    if hits.isEmpty {
                        Text("没有匹配的节点").foregroundStyle(.secondary)
                    }
                    ForEach(hits) { hit in
                        Button {
                            app.open(hit.documentID, revealing: hit.nodeID)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ClozeRenderer.plainText(hit.content)).lineLimit(2)
                                Text(hit.documentTitle).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                if folderID == nil {
                    Section {
                        TodayTodoDashboardCard()
                            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    } header: {
                        Text("待办")
                    }
                }

                let folders = app.folders(in: folderID)
                let docs = sortedDocuments
                if !folders.isEmpty {
                    Section {
                        ForEach(folders) { folder in
                            if let fid = folder.id {
                                folderRow(folder, folderID: fid)
                                    .swipeActions(edge: .trailing) {
                                        Button("删除", role: .destructive) { deleteTarget = .folder(folder) }
                                        Button("重命名") { prompt = NamePrompt(kind: .renameFolder(fid), text: folder.name) }
                                    }
                                    .contextMenu {
                                        FolderContextMenuItems(folder: folder, prompt: $prompt, deleteTarget: $deleteTarget)
                                    }
                            }
                        }
                    } header: {
                        Text("文件夹")
                    }
                }
                Section {
                    if docs.isEmpty && folders.isEmpty {
                        ContentUnavailableView {
                            Label("暂无文件", systemImage: "folder")
                        } description: {
                            Text("轻点右上角「+」即可新建思维导图、导入思维导图或导入 Anki 牌组。")
                        }
                    }
                    ForEach(docs) { doc in
                        if let did = doc.id {
                            documentRow(doc, docID: did)
                                .swipeActions {
                                    Button("删除", role: .destructive) { deleteTarget = .document(doc) }
                                    Button("重命名") { prompt = NamePrompt(kind: .renameDocument(did), text: doc.title) }
                                }
                                .contextMenu {
                                    DocumentContextMenuItems(doc: doc, prompt: $prompt, deleteTarget: $deleteTarget)
                                }
                        }
                    }
                } header: {
                    Text("导图与牌组")
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await app.pullToRefreshSync()
        }
        .navigationTitle(folderTitle ?? "文件")
        .searchable(text: $query, prompt: "搜索文件节点或 #标签")
        .onChange(of: query) { _, q in hits = (try? app.search.search(q)) ?? [] }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                NewAndImportMenu(folderID: folderID, prompt: $prompt)
                moreActionsMenu
            }
        }
        .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
    }

    private var moreActionsMenu: some View {
        Menu {
            Picker("文件排序", selection: $sortOrder) {
                ForEach(LibrarySortOrder.allCases) { order in
                    Label(order.title, systemImage: order.systemImage).tag(order)
                }
            }
            Divider()
            Button {
                Task { await app.pullToRefreshSync() }
            } label: {
                Label("与百度网盘同步", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(app.baiduPan.status.isBusy)
            Button {
                app.transfer.beginExport(documentIDs: app.library.documents.compactMap(\.id))
            } label: {
                Label("导出全库备份 (.apkg)…", systemImage: "externaldrive.badge.timemachine")
            }
            .disabled(app.library.documents.isEmpty)
        } label: {
            Label("更多", systemImage: "ellipsis.circle")
        }
    }

    @ViewBuilder
    private func folderRow(_ folder: Folder, folderID fid: RowID) -> some View {
        let docCount = app.documents(in: fid).count + app.folders(in: fid).count
        let label = HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.title3)
                .foregroundStyle(folder.displayColor)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text("\(docCount) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 2)

        HStack(spacing: 6) {
            #if os(iOS)
            NavigationLink(value: MindMapRoute.folder(id: fid, title: folder.name)) {
                label
            }
            #else
            NavigationLink {
                LibraryView(folderID: fid, folderTitle: folder.name)
            } label: {
                label
            }
            #endif

            Menu {
                FolderColorMenuContent(folder: folder)
            } label: {
                Circle()
                    .fill(folder.displayColor)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                    .padding(6)
                    .contentShape(Circle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help("自定义文件夹颜色")
        }
    }

    @ViewBuilder
    private func documentRow(_ doc: Document, docID did: RowID) -> some View {
        let c = app.library.counts[did] ?? DeckCounts()
        let iconTint: Color = doc.isCardDeck
            ? (colorScheme == .dark ? Color(hex: 0x8B93FF) : .indigo)
            : doc.mapTheme.uiIconTint(for: colorScheme)
        let subtitle: String = if doc.isCardDeck {
            "卡片牌组 · \(c.total) 张卡片"
        } else if c.total > 0 {
            "\(c.total) 张卡片 · \(doc.mapTheme.title)"
        } else {
            "\(doc.mapStructure.title) · \(doc.mapTheme.title)"
        }

        let rowContent = HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(iconTint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(iconTint.opacity(colorScheme == .dark ? 0.34 : 0.10), lineWidth: 0.7)
                    )
                    .frame(width: 32, height: 32)
                if doc.isCardDeck {
                    Image(systemName: "rectangle.stack.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(iconTint)
                } else {
                    Image.mindMapModeIcon
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(iconTint)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(doc.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            CountBadge(count: c.dueTotal)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())

        #if os(iOS)
        NavigationLink(value: MindMapRoute.document(did)) {
            rowContent
        }
        #else
        Button {
            app.open(did)
        } label: {
            rowContent
        }
        .buttonStyle(.plain)
        #endif
    }
}

// MARK: - Home Page `待办` Dashboard Card & Custom Countdown Editor

struct TodayTodoDashboardCard: View {
    @Environment(AppModel.self) private var app
    var compactSidebar: Bool = false

    @State private var newTodoText = ""
    @State private var isEditingCountdown = false
    @State private var now = Date()
    @FocusState private var isTodoInputFocused: Bool

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEE"
        return f
    }()

    private var visibleTodos: [HomeTodoItem] {
        app.activeHomeTodos
    }

    private var completedCount: Int {
        visibleTodos.filter(\.isCompleted).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compactSidebar ? 10 : 12) {
            // Header: Clean 2-row layout so date & countdown never crowd or truncate
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(Self.dateFormatter.string(from: now))
                            .font(compactSidebar ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if !visibleTodos.isEmpty && !compactSidebar {
                        Text("\(completedCount)/\(visibleTodos.count)")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .fixedSize()
                    }

                    Spacer(minLength: 4)

                    Button {
                        isTodoInputFocused = false
                        Task {
                            await app.syncSystemReminders(requestPermission: true)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: app.systemReminders.authState == .authorized ? "checkmark.circle.fill" : "checklist")
                                .font(.caption2.weight(.semibold))
                            Text(app.systemReminders.authState == .authorized ? "系统待办" : "联动系统待办")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(app.systemReminders.authState == .authorized ? Color.green : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            (app.systemReminders.authState == .authorized ? Color.green.opacity(0.12) : Color.primary.opacity(0.06)),
                            in: Capsule()
                        )
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("与系统「提醒事项」双向同步")
                }

                HStack(spacing: 8) {
                    countdownButton
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    if let goal = app.countdownGoal, !compactSidebar {
                        let totalNew = app.library.counts.values.reduce(0) { $0 + $1.newAvailable }
                        let totalDue = app.library.counts.values.reduce(0) { $0 + $1.review + $1.learning }
                        let plan = ExamStudyQuotaPlan.compute(
                            goalTitle: goal.title,
                            targetDate: goal.targetDate,
                            remainingNewCards: totalNew,
                            dueReviewCards: totalDue,
                            currentDailyNewLimit: app.preferences.defaultDailyNewLimit
                        )
                        HStack(spacing: 6) {
                            Text("建议新学 \(plan.recommendedDailyNew) + 复习 \(plan.dueReviewCards)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(plan.pace.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(plan.pace == .accelerate || plan.pace == .dueToday ? Color.orange : Color.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (plan.pace == .accelerate || plan.pace == .dueToday ? Color.orange : Color.green).opacity(0.12),
                                    in: Capsule()
                                )
                            if plan.recommendedDailyNew > 0, plan.recommendedDailyNew != app.preferences.defaultDailyNewLimit {
                                Button("设为上限") {
                                    app.preferences.defaultDailyNewLimit = plan.recommendedDailyNew
                                    app.info("每日新卡上限已调整为 \(plan.recommendedDailyNew) 张")
                                }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }

            Divider()

            // Quick inline add row
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.body)
                    .foregroundStyle(Color.accentColor)
                TextField("添加今日待办…", text: $newTodoText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .focused($isTodoInputFocused)
                    .onSubmit { submitTodo() }

                if !newTodoText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("添加") {
                        submitTodo()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else if isTodoInputFocused {
                    Button("完成") {
                        isTodoInputFocused = false
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)

            // Checkable Todo items
            if visibleTodos.isEmpty {
                Text("暂无今日待办，输入事项按回车即可添加")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .padding(.vertical, 2)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(visibleTodos) { item in
                        HStack(spacing: 10) {
                            Button {
                                isTodoInputFocused = false
                                withAnimation(.snappy(duration: 0.2)) {
                                    app.toggleHomeTodo(item.id)
                                }
                            } label: {
                                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(item.isCompleted ? Color.green : Color.secondary)
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 6) {
                                Text(item.title)
                                    .font(.subheadline)
                                    .strikethrough(item.isCompleted, color: .secondary)
                                    .foregroundStyle(item.isCompleted ? Color.secondary : Color.primary)
                                    .lineLimit(2)
                                if item.linkedDocumentID != nil && item.linkedNodeID != nil {
                                    HStack(spacing: 2) {
                                        Image(systemName: "arrow.up.right.square")
                                            .font(.caption2)
                                        Text("导图")
                                            .font(.caption2.weight(.medium))
                                    }
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if isTodoInputFocused {
                                    isTodoInputFocused = false
                                } else if let docID = item.linkedDocumentID, let nodeID = item.linkedNodeID {
                                    app.open(docID, revealing: nodeID)
                                } else {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        app.toggleHomeTodo(item.id)
                                    }
                                }
                            }

                            Button {
                                isTodoInputFocused = false
                                withAnimation(.snappy(duration: 0.2)) {
                                    app.deleteHomeTodo(item.id)
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                            .help("删除此待办")
                        }
                    }

                    if completedCount > 0 {
                        HStack {
                            Spacer()
                            Button("清除已完成（\(completedCount)）") {
                                isTodoInputFocused = false
                                withAnimation(.snappy(duration: 0.2)) {
                                    app.clearCompletedHomeTodos()
                                }
                            }
                            .font(.caption)
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.secondary)
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isTodoInputFocused {
                isTodoInputFocused = false
            }
        }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isTodoInputFocused {
                    Spacer()
                    Button("完成") {
                        isTodoInputFocused = false
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        #endif
        .onAppear {
            now = Date()
            Task { await app.syncSystemReminders(requestPermission: false) }
        }
        .sheet(isPresented: $isEditingCountdown) {
            CountdownEditorSheet(existing: app.countdownGoal) { updated in
                app.saveCountdownGoal(updated)
            }
        }
    }

    @ViewBuilder
    private var countdownButton: some View {
        if let goal = app.countdownGoal, goal.isEnabled {
            let days = goal.remainingDays(from: now)
            let isUrgent = days >= 0 && days <= 7
            let badgeColor: Color = days < 0 ? .secondary : (isUrgent ? .orange : .accentColor)
            let labelText: String = if days > 0 {
                "\(goal.title) · 剩 \(days) 天"
            } else if days == 0 {
                "\(goal.title) · 今天"
            } else {
                "\(goal.title) · 已过 \(-days) 天"
            }

            Button {
                isEditingCountdown = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: days == 0 ? "sparkles" : "hourglass")
                        .font(.caption2.weight(.semibold))
                    Text(labelText)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(badgeColor.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("点击修改自定义倒计时")
        } else {
            Button {
                isEditingCountdown = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.caption2.weight(.semibold))
                    Text("设置倒计时")
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("设置目标日倒计时")
        }
    }

    private func submitTodo() {
        let trimmed = newTodoText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(.snappy(duration: 0.2)) {
            app.addHomeTodo(trimmed)
        }
        newTodoText = ""
    }
}

private struct CountdownEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existing: HomeCountdownGoal?
    let onSave: (HomeCountdownGoal?) -> Void

    @State private var title: String
    @State private var targetDate: Date

    init(existing: HomeCountdownGoal?, onSave: @escaping (HomeCountdownGoal?) -> Void) {
        self.existing = existing
        self.onSave = onSave
        _title = State(initialValue: existing?.title ?? "")
        let defaultDate = Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now
        _targetDate = State(initialValue: existing?.targetDate ?? defaultDate)
    }

    private var previewRemainingDays: Int {
        HomeCountdownGoal(title: title, targetDate: targetDate).remainingDays()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("倒计时名称（如：期末考试、考研）", text: $title)
                    DatePicker("目标日期", selection: $targetDate, displayedComponents: .date)
                } header: {
                    Text("倒计时信息")
                } footer: {
                    let d = previewRemainingDays
                    if d > 0 {
                        Text("距离目标日还有 \(d) 天")
                    } else if d == 0 {
                        Text("目标日就是今天")
                    } else {
                        Text("目标日已过去 \(-d) 天")
                    }
                }

                if existing != nil {
                    Section {
                        Button("清除倒计时", role: .destructive) {
                            onSave(nil)
                            dismiss()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("自定义倒计时")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(HomeCountdownGoal(
                            title: name.isEmpty ? "目标日" : name,
                            targetDate: targetDate,
                            isEnabled: true
                        ))
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 420, minHeight: 260, idealHeight: 300)
        #endif
    }
}
