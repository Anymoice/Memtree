import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Rename / create prompt state shared by library UIs.
struct NamePrompt: Identifiable {
    enum Kind { case newFolder(parent: RowID?), renameFolder(RowID), newDocument(folder: RowID?), renameDocument(RowID) }
    let id = UUID()
    var kind: Kind
    var text: String

    var title: String {
        switch kind {
        case .newFolder: "新建文件夹"
        case .renameFolder: "重命名文件夹"
        case .newDocument: "新建文档"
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

/// Recursive folder/document tree for the macOS / iPad sidebar.
struct LibrarySidebarSection: View {
    @Environment(AppModel.self) private var app
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        Section {
            FolderContents(parentID: nil, prompt: $prompt, deleteTarget: $deleteTarget)
        } header: {
            HStack {
                Text("文件夹与文档")
                Spacer()
                Menu {
                    Button("新建文档") { prompt = NamePrompt(kind: .newDocument(folder: nil), text: "") }
                    Button("新建文件夹") { prompt = NamePrompt(kind: .newFolder(parent: nil), text: "") }
                    Divider()
                    Button("导入 Anki 牌组 (.apkg)…") { app.transfer.beginImport(into: nil) }
                } label: { Image(systemName: "plus") }
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
                .fixedSize()
            }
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
            DisclosureGroup {
                FolderContents(parentID: folder.id, prompt: $prompt, deleteTarget: $deleteTarget)
            } label: {
                Label(folder.name, systemImage: "folder")
                    .badge(folderDue(folder.id!))
                    .contextMenu { folderMenu(folder) }
                    .dropDestination(for: DraggedDocument.self) { items, _ in
                        for item in items { app.perform { try app.outline.moveDocument(item.id, toFolder: folder.id) } }
                        return true
                    }
            }
        }
        ForEach(app.documents(in: parentID)) { doc in
            NavigationLink(value: SidebarItem.document(doc.id!)) {
                Label(doc.title, systemImage: "doc.text")
                    .badge(app.library.counts[doc.id!]?.dueTotal ?? 0)
            }
            .contextMenu { documentMenu(doc) }
            .draggable(DraggedDocument(id: doc.id!))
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

    @ViewBuilder
    private func folderMenu(_ folder: Folder) -> some View {
        Button("新建文档") { prompt = NamePrompt(kind: .newDocument(folder: folder.id), text: "") }
        Button("新建子文件夹") { prompt = NamePrompt(kind: .newFolder(parent: folder.id), text: "") }
        Button("导入 .apkg 到此文件夹…") { app.transfer.beginImport(into: folder.id) }
        Button("导出为 .apkg…") {
            app.transfer.beginExport(documentIDs: app.library.documents.filter { $0.folderID == folder.id }.compactMap(\.id))
        }
        Divider()
        Button("重命名") { prompt = NamePrompt(kind: .renameFolder(folder.id!), text: folder.name) }
        Button("删除", role: .destructive) { deleteTarget = .folder(folder) }
    }

    @ViewBuilder
    private func documentMenu(_ doc: Document) -> some View {
        Button("复习") { app.startReview(.daily(documentID: doc.id)) }
        Button("导出为 .apkg…") { app.transfer.beginExport(documentIDs: [doc.id!]) }
        Menu("移动到") {
            Button("根目录") { app.perform { try app.outline.moveDocument(doc.id!, toFolder: nil) } }
            ForEach(app.library.folders) { f in
                Button(f.name) { app.perform { try app.outline.moveDocument(doc.id!, toFolder: f.id) } }
            }
        }
        Divider()
        Button("重命名") { prompt = NamePrompt(kind: .renameDocument(doc.id!), text: doc.title) }
        Button("删除", role: .destructive) { deleteTarget = .document(doc) }
    }
}

struct DraggedDocument: Codable, Transferable {
    var id: RowID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data)
    }
}

/// Modifiers attaching the name prompt + delete confirmation.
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
                    case .folder(let f): app.perform { try app.outline.deleteFolder(f.id!) }
                    case .document(let d):
                        app.perform { try app.outline.deleteDocument(d.id!) }
                        if app.selection == .document(d.id!) { app.selection = .section(.today) }
                    case nil: break
                    }
                    deleteTarget = nil
                }
            } message: {
                Text("此操作无法撤销。复习历史会保留在统计中。")
            }
    }
}

/// iPhone 文档库: folder drill-down + global FTS5 search.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    var folderID: RowID? = nil
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var prompt: NamePrompt?
    @State private var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        List {
            if !query.isEmpty {
                Section("搜索结果") {
                    if hits.isEmpty { Text("没有匹配的节点").foregroundStyle(.secondary) }
                    ForEach(hits) { hit in
                        NavigationLink(value: SidebarItem.document(hit.documentID)) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ClozeRenderer.plainText(hit.content)).lineLimit(2)
                                Text(hit.documentTitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .simultaneousGesture(TapGesture().onEnded { app.pendingReveal = (hit.documentID, hit.nodeID) })
                    }
                }
            } else {
                if folderID == nil, app.totalDue > 0 {
                    Section {
                        Button { app.startReview(.daily(documentID: nil)) } label: {
                            Label("今日待复习 \(app.totalDue) 张", systemImage: "play.circle.fill")
                        }
                    }
                }
                Section {
                    ForEach(app.folders(in: folderID)) { folder in
                        NavigationLink {
                            LibraryView(folderID: folder.id).navigationTitle(folder.name)
                        } label: {
                            Label(folder.name, systemImage: "folder")
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) { deleteTarget = .folder(folder) }
                            Button("重命名") { prompt = NamePrompt(kind: .renameFolder(folder.id!), text: folder.name) }
                        }
                    }
                    ForEach(app.documents(in: folderID)) { doc in
                        NavigationLink(value: SidebarItem.document(doc.id!)) {
                            HStack {
                                Label(doc.title, systemImage: "doc.text")
                                Spacer()
                                CountBadge(count: app.library.counts[doc.id!]?.dueTotal ?? 0)
                            }
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) { deleteTarget = .document(doc) }
                            Button("重命名") { prompt = NamePrompt(kind: .renameDocument(doc.id!), text: doc.title) }
                        }
                        .contextMenu {
                            Button("复习") { app.startReview(.daily(documentID: doc.id)) }
                            Button("导出为 .apkg…") { app.transfer.beginExport(documentIDs: [doc.id!]) }
                        }
                    }
                }
            }
        }
        .navigationTitle(folderID == nil ? "文档库" : "")
        .searchable(text: $query, prompt: "搜索节点内容或 #标签")
        .onChange(of: query) { _, q in hits = (try? app.search.search(q)) ?? [] }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { prompt = NamePrompt(kind: .newDocument(folder: folderID), text: "") } label: { Label("新建文档", systemImage: "doc.badge.plus") }
                    Button { prompt = NamePrompt(kind: .newFolder(parent: folderID), text: "") } label: { Label("新建文件夹", systemImage: "folder.badge.plus") }
                    Button { app.transfer.beginImport(into: folderID) } label: { Label("导入 Anki 牌组", systemImage: "square.and.arrow.down") }
                } label: { Image(systemName: "plus") }
            }
        }
        .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
    }
}
