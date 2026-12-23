import MindAnkiCore
import SwiftUI

/// 30-day Trash (`最近删除`) management sheet: restore deleted folders/documents,
/// permanently remove individual items, or empty Trash.
struct TrashSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var folders: [Folder] = []
    @State private var documents: [Document] = []
    @State private var confirmEmpty = false

    var body: some View {
        NavigationStack {
            Group {
                if folders.isEmpty && documents.isEmpty {
                    ContentUnavailableView(
                        "最近删除为空",
                        systemImage: "trash",
                        description: Text("删除的文件夹、思维导图和卡片牌组会在此保留 30 天，期间随时可一键恢复。")
                    )
                } else {
                    List {
                        Section {
                            Text("项目将在移入最近删除 30 天后自动彻底清除。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if !folders.isEmpty {
                            Section("已删除的文件夹 (\(folders.count))") {
                                ForEach(folders) { folder in
                                    trashFolderRow(folder)
                                }
                            }
                        }

                        if !documents.isEmpty {
                            Section("已删除的文档与牌组 (\(documents.count))") {
                                ForEach(documents) { doc in
                                    trashDocumentRow(doc)
                                }
                            }
                        }
                    }
                    #if os(iOS)
                    .listStyle(.insetGrouped)
                    #else
                    .listStyle(.inset)
                    #endif
                }
            }
            .navigationTitle("最近删除")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                if !folders.isEmpty || !documents.isEmpty {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("全部清空", role: .destructive) {
                            confirmEmpty = true
                        }
                    }
                }
            }
            .confirmationDialog(
                "彻底清空最近删除？",
                isPresented: $confirmEmpty,
                titleVisibility: .visible
            ) {
                Button("彻底清空", role: .destructive) {
                    app.perform {
                        _ = try app.outline.emptyTrash()
                    }
                    reload()
                    app.info("已清空最近删除")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此操作不可撤销，所有已删除的文档、文件夹和关联卡片将被永久移除。")
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 380)
        #endif
        .onAppear { reload() }
    }

    private func trashFolderRow(_ folder: Folder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .font(.body)
                Text(remainingDaysLabel(from: folder.deletedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("恢复") {
                guard let id = folder.id else { return }
                app.perform { try app.outline.restoreFolder(id) }
                reload()
                app.info("已恢复文件夹「\(folder.name)」")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button(role: .destructive) {
                guard let id = folder.id else { return }
                app.perform { try app.outline.permanentlyDeleteFolder(id) }
                reload()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("彻底删除")
        }
    }

    private func trashDocumentRow(_ doc: Document) -> some View {
        HStack(spacing: 12) {
            Image(systemName: doc.isCardDeck ? "rectangle.stack" : "doc.text")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.title)
                    .font(.body)
                Text("\(doc.isCardDeck ? "卡片牌组" : "思维导图") · \(remainingDaysLabel(from: doc.deletedAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("恢复") {
                guard let id = doc.id else { return }
                app.perform { try app.outline.restoreDocument(id) }
                reload()
                app.info("已恢复「\(doc.title)」")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button(role: .destructive) {
                guard let id = doc.id else { return }
                app.perform { try app.outline.permanentlyDeleteDocument(id) }
                reload()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("彻底删除")
        }
    }

    private func remainingDaysLabel(from deletedAt: Date?) -> String {
        guard let deletedAt else { return "30 天后自动清除" }
        let elapsed = Int(Date().timeIntervalSince(deletedAt) / 86_400)
        let remaining = max(1, 30 - elapsed)
        return "剩余 \(remaining) 天自动清除"
    }

    private func reload() {
        guard app.database != nil else { return }
        folders = (try? app.outline.trashedFolders()) ?? []
        documents = (try? app.outline.trashedDocuments()) ?? []
    }
}
