import MindAnkiCore
import SwiftUI

/// Global cross-document search palette (`⌘K` on macOS, toolbar search button on iOS/iPadOS).
/// Searches active documents, outline/mind-map nodes (FTS5), `#tags`, and standalone cards,
/// and jumps straight to the matched document and node.
struct GlobalSearchSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [GlobalSearchResult] = []
    @State private var isSearching = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索文档、导图节点、备注或 #标签…", text: $query)
                        .textFieldStyle(.plain)
                        .focused($isSearchFocused)
                        .onSubmit {
                            if let first = results.first {
                                openResult(first)
                            }
                        }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider()

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    recentDocumentsList
                } else if results.isEmpty && !isSearching {
                    ContentUnavailableView.search(text: query)
                } else {
                    resultsList
                }
            }
            .navigationTitle("全局搜索")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
        .onAppear {
            isSearchFocused = true
        }
        .task(id: query) {
            await runSearch(query)
        }
    }

    private var recentDocumentsList: some View {
        List {
            Section("最近更新") {
                let recent = app.library.documents
                    .sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(10)
                ForEach(Array(recent)) { doc in
                    if let docID = doc.id {
                        Button {
                            app.open(docID)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: doc.isCardDeck ? "rectangle.stack" : "point.3.connected.trianglepath.dotted")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.title)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(doc.isCardDeck ? "卡片牌组" : "思维导图文档")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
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

    private var resultsList: some View {
        let docHits = results.filter { $0.kind == .document }
        let nodeHits = results.filter { $0.kind == .node }
        let cardHits = results.filter { $0.kind == .card }

        return List {
            if !docHits.isEmpty {
                Section("文档与牌组") {
                    ForEach(docHits) { item in
                        resultRow(item)
                    }
                }
            }
            if !nodeHits.isEmpty {
                Section("导图与大纲节点") {
                    ForEach(nodeHits) { item in
                        resultRow(item)
                    }
                }
            }
            if !cardHits.isEmpty {
                Section("独立卡片") {
                    ForEach(cardHits) { item in
                        resultRow(item)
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

    private func resultRow(_ item: GlobalSearchResult) -> some View {
        Button {
            openResult(item)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: iconName(for: item))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func iconName(for item: GlobalSearchResult) -> String {
        switch item.kind {
        case .document:
            return item.isCardDeck ? "rectangle.stack" : "doc.text"
        case .node:
            return "point.3.connected.trianglepath.dotted"
        case .card:
            return "rectangle.on.rectangle"
        }
    }

    private func openResult(_ item: GlobalSearchResult) {
        if item.kind == .card, let cardID = item.cardID {
            app.startReview(.custom([cardID]), updatesSchedule: true)
            dismiss()
            return
        }
        app.open(item.documentID, revealing: item.nodeID)
        dismiss()
    }

    @MainActor
    private func runSearch(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let db = app.database else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        try? await Task.sleep(for: .milliseconds(90))
        guard !Task.isCancelled else { return }
        let fetched = await Task.detached(priority: .userInitiated) {
            (try? SearchRepository(db).globalSearch(trimmed, limit: 60)) ?? []
        }.value
        guard !Task.isCancelled else { return }
        results = fetched
        isSearching = false
    }
}
