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

/// Shared native Apple "+" toolbar menu for creating a mind map, folder, importing mind maps, or importing Anki decks.
struct NewAndImportMenu: View {
    @Environment(AppModel.self) private var app
    let folderID: RowID?
    @Binding var prompt: NamePrompt?

    var body: some View {
        Menu {
            Button {
                app.createDocument(in: folderID)
            } label: {
                Label("新建思维导图", systemImage: "doc.badge.plus")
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
                app.transfer.beginImport(into: folderID)
            } label: {
                Label("导入 Anki 牌组", systemImage: "square.and.arrow.down")
            }
        } label: {
            Label("新建与导入", systemImage: "plus")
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
            prompt = NamePrompt(kind: .renameFolder(folder.id!), text: folder.name)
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
    let doc: Document
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        Button {
            app.startReview(.daily(documentID: doc.id))
        } label: {
            Label("复习此文档卡片", systemImage: "play")
        }
        Button {
            app.transfer.beginExport(documentIDs: [doc.id!])
        } label: {
            Label("导出为 Anki 牌组…", systemImage: "square.and.arrow.up")
        }
        Menu {
            Button("根目录") { app.perform { try app.outline.moveDocument(doc.id!, toFolder: nil) } }
            ForEach(app.library.folders) { f in
                Button(f.name) { app.perform { try app.outline.moveDocument(doc.id!, toFolder: f.id) } }
            }
        } label: {
            Label("移动到", systemImage: "folder")
        }
        Divider()
        Button {
            prompt = NamePrompt(kind: .renameDocument(doc.id!), text: doc.title)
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
            SplitSidebarFolderRow(folder: folder, prompt: $prompt, deleteTarget: $deleteTarget)
        }
        ForEach(app.documents(in: parentID)) { doc in
            NavigationLink(value: doc.id!) {
                Label(
                    doc.title,
                    systemImage: doc.isCardDeck ? "rectangle.stack.fill" : "point.3.connected.trianglepath.dotted"
                )
                .badge(app.library.counts[doc.id!]?.dueTotal ?? 0)
            }
            .contextMenu {
                DocumentContextMenuItems(doc: doc, prompt: $prompt, deleteTarget: $deleteTarget)
            }
            .draggable(DraggedDocument(id: doc.id!))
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
                .badge(folderDue(folder.id!))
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

    private func folderDue(_ id: RowID) -> Int {
        var ids: Set<RowID> = [id]
        var changed = true
        while changed {
            changed = false
            for f in app.library.folders where f.parentID.map(ids.contains) == true && !ids.contains(f.id!) {
                ids.insert(f.id!); changed = true
            }
        }
        return app.library.documents.filter { $0.folderID.map(ids.contains) == true }
            .reduce(0) { $0 + (app.library.counts[$1.id!]?.dueTotal ?? 0) }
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
                    switch deleteTarget {
                    case .folder(let f):
                        app.perform { try app.outline.deleteFolder(f.id!) }
                    case .document(let d):
                        app.perform { try app.outline.deleteDocument(d.id!) }
                    case nil:
                        break
                    }
                    deleteTarget = nil
                }
            } message: {
                Text("此操作无法撤销。复习历史与编辑字数会保留在学习统计中。")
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
/// - System `.searchable` search bar (renders as native Liquid Glass capsule on iOS 26/27 & macOS 26/27)
/// - System `NavigationStack` back button & edge swipe-back gesture
/// - System `ToolbarItemGroup` grouping `+` and `⋯` into a genuine Liquid Glass toolbar capsule
struct LibraryView: View {
    @Environment(AppModel.self) private var app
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
                let d0 = app.library.counts[$0.id!]?.dueTotal ?? 0
                let d1 = app.library.counts[$1.id!]?.dueTotal ?? 0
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
                let folders = app.folders(in: folderID)
                let docs = sortedDocuments
                if !folders.isEmpty {
                    Section("文件夹") {
                        ForEach(folders) { folder in
                            folderRow(folder)
                                .swipeActions(edge: .trailing) {
                                    Button("删除", role: .destructive) { deleteTarget = .folder(folder) }
                                    Button("重命名") { prompt = NamePrompt(kind: .renameFolder(folder.id!), text: folder.name) }
                                }
                                .contextMenu {
                                    FolderContextMenuItems(folder: folder, prompt: $prompt, deleteTarget: $deleteTarget)
                                }
                        }
                    }
                }
                Section(folders.isEmpty ? "全部文件" : "导图与牌组") {
                    if docs.isEmpty && folders.isEmpty {
                        ContentUnavailableView {
                            Label("暂无文件", systemImage: "folder")
                        } description: {
                            Text("轻点右上角「+」即可新建思维导图、导入思维导图或导入 Anki 牌组。")
                        }
                    }
                    ForEach(docs) { doc in
                        documentRow(doc)
                            .swipeActions {
                                Button("删除", role: .destructive) { deleteTarget = .document(doc) }
                                Button("重命名") { prompt = NamePrompt(kind: .renameDocument(doc.id!), text: doc.title) }
                            }
                            .contextMenu {
                                DocumentContextMenuItems(doc: doc, prompt: $prompt, deleteTarget: $deleteTarget)
                            }
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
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
    private func folderRow(_ folder: Folder) -> some View {
        let docCount = app.documents(in: folder.id).count + app.folders(in: folder.id).count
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
            NavigationLink(value: MindMapRoute.folder(id: folder.id!, title: folder.name)) {
                label
            }
            #else
            NavigationLink {
                LibraryView(folderID: folder.id, folderTitle: folder.name)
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
    private func documentRow(_ doc: Document) -> some View {
        let c = app.library.counts[doc.id!] ?? DeckCounts()
        let iconTint: Color = doc.isCardDeck ? .indigo : doc.mapTheme.palette.rootFill
        let iconName = doc.isCardDeck ? "rectangle.stack.fill" : "point.3.connected.trianglepath.dotted"
        let subtitle: String = if doc.isCardDeck {
            "导入牌组 · \(c.total) 张卡片"
        } else if c.total > 0 {
            "\(c.total) 张卡片 · \(doc.mapTheme.title)"
        } else {
            "\(doc.mapStructure.title) · \(doc.mapTheme.title)"
        }

        let rowContent = HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(iconTint.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(iconTint)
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
        NavigationLink(value: MindMapRoute.document(doc.id!)) {
            rowContent
        }
        #else
        Button {
            app.open(doc.id!)
        } label: {
            rowContent
        }
        .buttonStyle(.plain)
        #endif
    }
}
