import MindAnkiCore
import SwiftUI

/// 卡片浏览器: every flashcard with filters, FSRS state and bulk actions.
struct CardBrowserView: View {
    @Environment(AppModel.self) private var app
    @State private var filter = BrowserFilter()
    @State private var rows: [BrowserRow] = []
    @State private var selection = Set<RowID>()
    @State private var sortOrder = [KeyPathComparator(\BrowserRow.card.dueAt)]
    @State private var confirmReset = false

    var body: some View {
        content
            .navigationTitle("卡片浏览器")
            .searchable(text: $filter.text, prompt: "搜索内容或 #标签")
            .toolbar { toolbar }
            .task(id: filter) { await observe() }
            .confirmationDialog("重置所选 \(selection.count) 张卡片的学习进度？", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("重置为新卡", role: .destructive) { app.perform { try app.review.reset(Array(selection)) } }
            }
    }

    // MARK: Data

    private func observe() async {
        guard let db = app.database else { return }
        let filter = filter
        let stream = db.observe { db in try BrowserRepository.rows(db, filter) }
        do {
            for try await value in stream {
                rows = value.sorted(using: sortOrder)
                selection.formIntersection(rows.map(\.id))
            }
        } catch is CancellationError {
        } catch {
            app.show(error)
        }
    }

    private var selectedRows: [BrowserRow] { rows.filter { selection.contains($0.id) } }

    // MARK: Layout

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("内容") { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.card.cardType == .cloze ? ClozeRenderer.plainText(row.content) : row.content)
                        .lineLimit(1)
                    if row.card.cardType == .cloze {
                        Text("c\(row.card.clozeIndex)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .opacity(row.card.isSuspended ? 0.45 : 1)
            }
            .width(min: 220, ideal: 360)
            TableColumn("题型") { row in Text(row.card.cardType.label) }
                .width(70)
            TableColumn("状态") { row in stateLabel(row) }
                .width(80)
            TableColumn("到期", value: \.card.dueAt) { row in
                Text(row.card.state == .new ? "—" : row.card.dueAt.formatted(.relative(presentation: .named)))
            }
            .width(110)
            TableColumn("间隔", value: \.card.scheduledDays) { row in
                Text(row.card.state == .new ? "—" : IntervalFormatter.short(TimeInterval(row.card.scheduledDays) * 86_400))
            }
            .width(60)
            TableColumn("稳定性", value: \.card.stability) { row in
                Text(row.card.state == .new ? "—" : String(format: "%.1fd", row.card.stability))
            }
            .width(70)
            TableColumn("遗忘", value: \.card.lapses) { row in Text("\(row.card.lapses)") }
                .width(50)
            TableColumn("文档", value: \.documentTitle) { row in Text(row.documentTitle).foregroundStyle(.secondary) }
                .width(min: 100, ideal: 160)
        }
        .onChange(of: sortOrder) { _, order in rows.sort(using: order) }
        .contextMenu(forSelectionType: RowID.self) { ids in
            menu(for: ids)
        } primaryAction: { ids in
            if let id = ids.first, let row = rows.first(where: { $0.id == id }) { reveal(row) }
        }
        .overlay { if rows.isEmpty { empty } }
        #else
        List(selection: $selection) {
            ForEach(rows) { row in
                Button { reveal(row) } label: { BrowserRowCell(row: row) }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(row.card.isSuspended ? "恢复" : "暂停") {
                            app.perform { try app.review.setSuspended([row.id], !row.card.isSuspended) }
                        }
                        .tint(.orange)
                    }
                    .contextMenu { menu(for: [row.id]) }
            }
        }
        .overlay { if rows.isEmpty { empty } }
        #endif
    }

    private var empty: some View {
        ContentUnavailableView("没有卡片", systemImage: "rectangle.stack",
                               description: Text("在大纲中按 ⌘K 设为问答卡，或用 {{c1::挖空}} 制作挖空卡。"))
    }

    @ViewBuilder
    private func stateLabel(_ row: BrowserRow) -> some View {
        if row.card.isSuspended {
            Pill(text: "已暂停", tint: .gray)
        } else {
            Pill(text: row.card.state.label, tint: color(for: row.card))
        }
    }

    private func color(for card: Flashcard) -> Color {
        (ReviewRepository.mastery(cards: [card], now: .now, studyDay: app.studyDay)[card.nodeID] ?? .fresh).color
    }

    @ViewBuilder
    private func menu(for ids: Set<RowID>) -> some View {
        if ids.count == 1, let id = ids.first, let row = rows.first(where: { $0.id == id }) {
            Button("在大纲中打开") { reveal(row) }
            Divider()
        }
        if !ids.isEmpty {
            Button("暂停") { app.perform { try app.review.setSuspended(Array(ids), true) } }
            Button("恢复") { app.perform { try app.review.setSuspended(Array(ids), false) } }
            Button("重置为新卡", role: .destructive) {
                selection = ids
                confirmReset = true
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("状态", selection: $filter.state) {
                    ForEach(BrowserFilter.StateFilter.allCases, id: \.self) { s in
                        Text(s.title).tag(s)
                    }
                }
                Picker("文档", selection: $filter.documentID) {
                    Text("全部文档").tag(RowID?.none)
                    ForEach(app.library.documents) { doc in
                        Text(doc.title).tag(RowID?.some(doc.id!))
                    }
                }
            } label: {
                Label("筛选", systemImage: filter.state == .all && filter.documentID == nil
                      ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
        }
        ToolbarItem(placement: .automatic) {
            Text("\(rows.count) 张").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func reveal(_ row: BrowserRow) {
        app.open(row.card.documentID, revealing: row.card.nodeID)
    }
}

private struct BrowserRowCell: View {
    let row: BrowserRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.card.cardType == .cloze ? ClozeRenderer.plainText(row.content) : row.content)
                .lineLimit(2)
            HStack(spacing: 8) {
                Text(row.card.cardType.label + (row.card.cardType == .cloze ? " c\(row.card.clozeIndex)" : ""))
                Text(row.card.isSuspended ? "已暂停" : row.card.state.label)
                if row.card.state != .new {
                    Text(row.card.dueAt.formatted(.relative(presentation: .named)))
                }
                Spacer()
                Text(row.documentTitle).lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .opacity(row.card.isSuspended ? 0.5 : 1)
        .contentShape(Rectangle())
    }
}

extension BrowserFilter.StateFilter {
    var title: String {
        switch self {
        case .all: "全部"
        case .new: "新卡"
        case .learning: "学习中"
        case .review: "复习"
        case .suspended: "已暂停"
        case .due: "已到期"
        case .mistakes: "错题（遗忘 ≥ 2）"
        }
    }
}
