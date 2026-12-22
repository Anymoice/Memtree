import MindAnkiCore
import SwiftUI

/// Pure card-study workspace for external imported `.apkg` decks (`document.isCardDeck == true`).
/// Never generates or mounts a Mind Map — presents deck study progress, instant review actions,
/// search, and a full rich-HTML/CSS card preview list.
struct ImportedDeckDetailView: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: DocumentStore

    @State private var searchText = ""
    @State private var rows: [BrowserRow] = []
    @State private var displayLimit = 100
    @State private var previewCard: Flashcard?

    private var counts: DeckCounts {
        app.library.counts[store.documentID] ?? DeckCounts()
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.indigo.opacity(0.14))
                                .frame(width: 38, height: 38)
                            Image(systemName: "rectangle.stack.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.indigo)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("外部导入学习牌组")
                                .font(.subheadline.weight(.semibold))
                            Text("仅作为学习背诵卡片使用 · 完整保留原卡片排版样式与折叠效果")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    HStack(spacing: 16) {
                        deckMetric("今日待学", counts.dueTotal, tint: .indigo)
                        deckMetric("新卡", counts.newAvailable, tint: .blue)
                        deckMetric("学习中", counts.learning, tint: .orange)
                        deckMetric("待复习", counts.review, tint: .green)
                        deckMetric("总卡数", counts.total, tint: .secondary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            app.startReview(.daily(documentID: store.documentID))
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "book.pages.fill")
                                    .font(.subheadline.weight(.semibold))
                                Text(counts.dueTotal > 0 ? "开始今日学习（\(counts.dueTotal)）" : "今日计划已完成")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                Capsule().fill(counts.dueTotal > 0 ? Color.indigo : Color.secondary.opacity(0.45))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(counts.dueTotal == 0)

                        Button {
                            app.startReview(.document(store.documentID), updatesSchedule: false)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                    .font(.caption.weight(.semibold))
                                Text("全部突击")
                                    .font(.subheadline.weight(.medium))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .disabled(counts.total == 0)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                if rows.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "此牌组暂无卡片" : "没有匹配的卡片",
                        systemImage: "rectangle.on.rectangle.slash"
                    )
                } else {
                    let visibleRows = rows.prefix(displayLimit)
                    ForEach(visibleRows) { row in
                        Button {
                            previewCard = row.card
                        } label: {
                            HStack(spacing: 10) {
                                if row.card.flag != .none {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(row.card.flag.color)
                                        .frame(width: 3.5, height: 32)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.displayTitle.isEmpty ? "（图片或空白卡片）" : row.displayTitle)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    if !row.displayNote.isEmpty {
                                        Text(row.displayNote)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 6)
                                if row.card.isStarred {
                                    Image(systemName: "star.fill")
                                        .font(.caption)
                                        .foregroundStyle(.yellow)
                                }
                                Pill(
                                    text: row.card.isFamiliar ? "已熟悉" : row.card.effectiveGrade.title,
                                    tint: row.card.isFamiliar ? .green : row.card.effectiveGrade.tint
                                )
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if rows.count > displayLimit {
                        Button {
                            displayLimit += 120
                        } label: {
                            HStack {
                                Spacer()
                                Text("继续下滑加载更多（已显示 \(min(displayLimit, rows.count)) / \(rows.count)）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            displayLimit += 120
                        }
                    }
                }
            } header: {
                HStack {
                    Text("牌组卡片列表")
                    Spacer()
                    Text("\(rows.count) 张")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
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
        .searchable(text: $searchText, prompt: "搜索此牌组内的卡片内容…")
        .onChange(of: searchText) { _, _ in
            displayLimit = 100
        }
        .task(id: "\(store.documentID)-\(searchText)") {
            await observeDeckCards()
        }
        .sheet(item: $previewCard) { card in
            DeckRichCardPreviewSheet(card: card, tree: store.tree)
        }
    }

    private func deckMetric(_ title: String, _ count: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(count)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(tint)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func observeDeckCards() async {
        guard let db = app.database else { return }
        let docID = store.documentID
        let q = searchText
        let stream = db.observe { db in
            try BrowserRepository.rows(
                db,
                BrowserFilter(text: q, documentID: docID),
                limit: 2500
            )
        }
        do {
            for try await fetched in stream {
                rows = fetched
            }
        } catch {}
    }
}

private struct DeckRichCardPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let card: Flashcard
    let tree: OutlineTree
    @State private var showBack = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("预览面", selection: $showBack) {
                        Text("正面（问题）").tag(false)
                        Text("背面（完整样式与解析）").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if let projection = CardProjection(card: card, tree: tree) {
                        CardFace(projection: projection, revealed: showBack)
                    }
                }
                .padding(18)
            }
            .background(Theme.groupedBackground)
            .navigationTitle("卡片样式预览")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 460)
        #endif
    }
}
