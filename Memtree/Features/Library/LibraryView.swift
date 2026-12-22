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

/// Shared "+" menu for creating a mind map, folder, importing mind maps, or importing Anki decks.
struct NewAndImportMenu: View {
    @Environment(AppModel.self) private var app
    let folderID: RowID?
    @Binding var prompt: NamePrompt?
    var inGlassCapsule = false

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
            if inGlassCapsule {
                GlassToolbarIcon(systemImage: "plus", weight: .medium, size: 17)
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        }
        .tint(.primary)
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
        Button("新建思维导图") { prompt = NamePrompt(kind: .newDocument(folder: folder.id), text: "") }
        Button("新建子文件夹") { prompt = NamePrompt(kind: .newFolder(parent: folder.id), text: "") }
        Menu {
            FolderColorMenuContent(folder: folder)
        } label: {
            Label("文件夹颜色", systemImage: "paintpalette")
        }
        Divider()
        Button("导入思维导图") { app.transfer.beginMindMapImport(intoFolder: folder.id) }
        Button("导入 Anki 牌组") { app.transfer.beginImport(into: folder.id) }
        Button("导出为 Anki 牌组…") {
            app.transfer.beginExport(documentIDs: app.library.documents.filter { $0.folderID == folder.id }.compactMap(\.id))
        }
        Divider()
        Button("重命名") { prompt = NamePrompt(kind: .renameFolder(folder.id!), text: folder.name) }
        Button("删除", role: .destructive) { deleteTarget = .folder(folder) }
    }
}

struct DocumentContextMenuItems: View {
    @Environment(AppModel.self) private var app
    let doc: Document
    @Binding var prompt: NamePrompt?
    @Binding var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        Button("复习此文档卡片") { app.startReview(.daily(documentID: doc.id)) }
        Button("导出为 Anki 牌组…") { app.transfer.beginExport(documentIDs: [doc.id!]) }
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

/// Folder & document browser used as the root of the `文件` tab on iPhone and macOS.
/// Styled after native iOS 27 UI: monochrome top-right Liquid Glass `[ +   ⋯ ]` capsule,
/// full-rounded `AppleCapsuleSearchBar`, circular Liquid Glass `<` back button, and custom folder colours.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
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
            Section {
                AppleCapsuleSearchBar(text: $query, prompt: "搜索文件节点或 #标签")
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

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
                #if os(macOS)
                if folderID != nil {
                    Section {
                        Button {
                            dismiss()
                        } label: {
                            Label("返回上一级文件夹", systemImage: "chevron.backward")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                #endif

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
        .navigationBarBackButtonHidden(folderID != nil)
        .toolbar(.visible, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 82) }
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle(folderTitle ?? "文件")
        .onChange(of: query) { _, q in hits = (try? app.search.search(q)) ?? [] }
        .toolbar {
            #if os(iOS)
            if folderID != nil {
                ToolbarItem(placement: .topBarLeading) {
                    GlassCircleButton(systemImage: "chevron.left", size: 36) {
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                GlassToolbarCapsule {
                    NewAndImportMenu(folderID: folderID, prompt: $prompt, inGlassCapsule: true)
                    moreActionsMenu(inGlassCapsule: true)
                }
            }
            #else
            ToolbarItemGroup(placement: .primaryAction) {
                NewAndImportMenu(folderID: folderID, prompt: $prompt)
                moreActionsMenu(inGlassCapsule: false)
            }
            #endif
        }
        .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
    }

    private func moreActionsMenu(inGlassCapsule: Bool) -> some View {
        Menu {
            Section("文件排序") {
                ForEach(LibrarySortOrder.allCases) { order in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            sortOrder = order
                        }
                    } label: {
                        Label(order.title, systemImage: sortOrder == order ? "checkmark" : order.systemImage)
                    }
                }
            }
            Divider()
            Button {
                app.transfer.beginExport(documentIDs: app.library.documents.compactMap(\.id))
            } label: {
                Label("导出全库备份 (.apkg)…", systemImage: "externaldrive.badge.timemachine")
            }
            .disabled(app.library.documents.isEmpty)
        } label: {
            if inGlassCapsule {
                GlassToolbarIcon(systemImage: "ellipsis.circle", weight: .regular, size: 17.5)
            } else {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(.primary)
            }
        }
        .tint(.primary)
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

            // Inline 1-tap folder colour swatch button on both iOS and macOS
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
        let rowContent = HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(doc.mapTheme.palette.rootFill.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(doc.mapTheme.palette.rootFill)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(doc.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(c.total > 0 ? "\(c.total) 张卡片 · \(doc.mapTheme.title)" : "\(doc.mapStructure.title) · \(doc.mapTheme.title)")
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
