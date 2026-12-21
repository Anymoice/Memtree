import MindAnkiCore
import SwiftUI

/// 今日复习大厅: daily FSRS queue per document + custom cram sessions.
struct ReviewHallView: View {
    @Environment(AppModel.self) private var app
    @State private var tags: [TagCount] = []
    @State private var crammingUpdatesSchedule = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero
                decks
                cram
            }
            .padding(22)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.groupedBackground)
        .navigationTitle("今日复习")
        .task { tags = (try? app.search.allTags()) ?? [] }
    }

    private var totals: DeckCounts {
        app.library.counts.values.reduce(into: DeckCounts()) {
            $0.newAvailable += $1.newAvailable
            $0.learning += $1.learning
            $0.review += $1.review
            $0.total += $1.total
        }
    }

    private var hero: some View {
        let t = totals
        return VStack(alignment: .leading, spacing: 16) {
            Text(Date.now.formatted(.dateTime.month().day().weekday(.wide)))
                .font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(t.dueTotal)").font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit()
                Text("张卡片待复习").font(.title3).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                countChip("新卡", t.newAvailable, .blue)
                countChip("学习中", t.learning, .orange)
                countChip("复习", t.review, .green)
            }
            Button {
                app.startReview(.daily(documentID: nil))
            } label: {
                Label(t.dueTotal > 0 ? "开始今日复习" : "今日已完成", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(t.dueTotal == 0)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(22)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }

    private func countChip(_ title: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).foregroundStyle(.secondary)
            Text("\(value)").bold().monospacedDigit()
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color.opacity(0.1), in: Capsule())
    }

    private var decks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按文档").font(.headline)
            VStack(spacing: 0) {
                let docs = app.library.documents.filter { (app.library.counts[$0.id!]?.total ?? 0) > 0 }
                if docs.isEmpty {
                    Text("还没有卡片。在大纲中按 ⌘K 设为问答卡，或选中文字按 ⌘⇧C 挖空。")
                        .font(.callout).foregroundStyle(.secondary).padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(docs) { doc in
                    let c = app.library.counts[doc.id!] ?? DeckCounts()
                    HStack(spacing: 12) {
                        Image(systemName: "doc.text").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.title).lineLimit(1)
                            Text("共 \(c.total) 张 · 每日新卡 \(doc.dailyNewLimit)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(c.newAvailable)").foregroundStyle(.blue).monospacedDigit()
                        Text("\(c.learning)").foregroundStyle(.orange).monospacedDigit()
                        Text("\(c.review)").foregroundStyle(.green).monospacedDigit()
                        Button("复习") { app.startReview(.daily(documentID: doc.id)) }
                            .buttonStyle(.bordered)
                            .disabled(c.dueTotal == 0)
                        Menu {
                            Button("突击整个文档（不影响排期）") { app.startReview(.document(doc.id!), updatesSchedule: false) }
                            Button("突击整个文档（计入排期）") { app.startReview(.document(doc.id!), updatesSchedule: true) }
                            Button("打开文档") { app.open(doc.id!) }
                        } label: { Image(systemName: "ellipsis") }
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    Divider().padding(.leading, 44)
                }
            }
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
    }

    private var cram: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("自定义专项突击").font(.headline)
                Spacer()
                Toggle("计入 FSRS 排期", isOn: $crammingUpdatesSchedule)
                    .toggleStyle(.switch)
                    .font(.caption)
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    app.startReview(.mistakes, updatesSchedule: crammingUpdatesSchedule)
                } label: {
                    Label("错题本（遗忘 ≥ 2 次）", systemImage: "exclamationmark.triangle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                if !tags.isEmpty {
                    Text("按标签").font(.subheadline).foregroundStyle(.secondary)
                    FlowLayout(spacing: 8) {
                        ForEach(tags) { item in
                            Button {
                                app.startReview(.tag(item.tag), updatesSchedule: crammingUpdatesSchedule)
                            } label: {
                                Text("#\(item.tag) · \(item.count)")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Text("提示：在思维导图或大纲里右键（iOS 长按）任意节点，可「复习此分支下的所有卡片」。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
    }
}

/// Wrapping horizontal layout for tag chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
