import MindAnkiCore
import SwiftUI

/// Merged "卡片" tab: Apple-native daily review hub + card browser with
/// 3 difficulty tabs ("困难", "一般", "简单"), favourites ("收藏"),
/// category flags ("分类旗标"), and permanent familiar ("熟悉 · 不再安排复习").
struct CardsView: View {
    @Environment(AppModel.self) private var app
    @State private var filter = BrowserFilter()
    @State private var rows: [BrowserRow] = []
    @State private var summary = BrowserSummary()
    @State private var tags: [TagCount] = []
    @State private var selection = Set<RowID>()
    @State private var confirmReset = false
    @State private var cramUpdatesSchedule = false

    private struct ObservationKey: Equatable {
        var filter: BrowserFilter
        var library: LibrarySnapshot
    }

    var body: some View {
        List {
            todayHeroSection
            collectionsSection
            if filter.state == .flagged {
                flagPaletteBar
            }
            cardsListSection
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 80) }
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle("卡片")
        .searchable(text: $filter.text, prompt: "搜索卡片内容或 #标签")
        .toolbar { toolbar }
        .task(id: ObservationKey(filter: filter, library: app.library)) {
            await observe()
        }
        .confirmationDialog(
            "重置所选 \(selection.count) 张卡片的学习进度？",
            isPresented: $confirmReset,
            titleVisibility: .visible
        ) {
            Button("重置为新卡", role: .destructive) {
                let ids = Array(selection)
                selection.removeAll()
                app.perform { try app.review.reset(ids) }
            }
        }
    }

    // MARK: - Live DB Observation

    private var totals: DeckCounts {
        if let doc = filter.documentID {
            return app.library.counts[doc] ?? DeckCounts()
        }
        return app.library.counts.values.reduce(into: DeckCounts()) {
            $0.newAvailable += $1.newAvailable
            $0.learning += $1.learning
            $0.review += $1.review
            $0.familiar += $1.familiar
            $0.total += $1.total
        }
    }

    private func observe() async {
        guard let db = app.database else { return }
        tags = (try? app.search.allTags()) ?? []
        let currentFilter = filter
        let stream = db.observe { db -> ([BrowserRow], BrowserSummary) in
            let r = try BrowserRepository.rows(db, currentFilter)
            let s = try BrowserRepository.summary(db, documentID: currentFilter.documentID)
            return (r, s)
        }
        do {
            for try await (r, s) in stream {
                rows = r
                summary = s
                selection.formIntersection(r.map(\.id))
            }
        } catch is CancellationError {
        } catch {
            app.show(error)
        }
    }

    // MARK: - Section 1: Today's Review Hero

    private var todayHeroSection: some View {
        let t = totals
        return Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(filter.documentID.flatMap { app.document($0)?.title } ?? "今日待复习")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(t.dueTotal)")
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("张待学习")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    cramMenu
                }

                HStack(spacing: 8) {
                    metricPill("新卡", t.newAvailable, .blue)
                    metricPill("学习中", t.learning, .orange)
                    metricPill("待复习", t.review, .green)
                    if summary.familiar > 0 {
                        metricPill("已熟悉", summary.familiar, .teal)
                    }
                }

                Button {
                    app.startReview(.daily(documentID: filter.documentID))
                } label: {
                    Label(t.dueTotal > 0 ? "开始今日复习" : "今日计划已完成", systemImage: t.dueTotal > 0 ? "play.fill" : "checkmark.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(t.dueTotal == 0)
            }
            .padding(.vertical, 6)
        }
    }

    private func metricPill(_ title: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title).foregroundStyle(.secondary)
            Text("\(value)").fontWeight(.semibold).monospacedDigit()
        }
        .font(.caption)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(color.opacity(0.1), in: Capsule())
    }

    private var cramMenu: some View {
        Menu {
            Section("按分类专项学习") {
                Button {
                    app.startReview(.grade(.hard), updatesSchedule: cramUpdatesSchedule)
                } label: {
                    Label("困难卡片（\(summary.hard)）", systemImage: "tortoise")
                }
                .disabled(summary.hard == 0)

                Button {
                    app.startReview(.starred, updatesSchedule: cramUpdatesSchedule)
                } label: {
                    Label("收藏卡片（\(summary.starred)）", systemImage: "star.fill")
                }
                .disabled(summary.starred == 0)

                Menu {
                    Button("全部有旗标卡片（\(summary.flagged)）") {
                        app.startReview(.flagged(nil), updatesSchedule: cramUpdatesSchedule)
                    }
                    Divider()
                    ForEach(CardFlag.palette, id: \.self) { flag in
                        let c = summary.byFlag[flag] ?? 0
                        Button {
                            app.startReview(.flagged(flag), updatesSchedule: cramUpdatesSchedule)
                        } label: {
                            Label {
                                Text("\(app.preferences.flagName(flag))（\(c)）")
                            } icon: {
                                flag.swatchImage
                            }
                        }
                        .disabled(c == 0)
                    }
                } label: {
                    Label("分类旗标（\(summary.flagged)）", systemImage: "flag.fill")
                }
                .disabled(summary.flagged == 0)
            }

            if !app.library.documents.isEmpty {
                Section("按导图文档突击") {
                    ForEach(app.library.documents) { doc in
                        let count = app.library.counts[doc.id!]?.total ?? 0
                        if count > 0 {
                            Button("\(doc.title)（\(count)）") {
                                app.startReview(.document(doc.id!), updatesSchedule: cramUpdatesSchedule)
                            }
                        }
                    }
                }
            }

            if !tags.isEmpty {
                Section("按 #标签 学习") {
                    ForEach(tags) { item in
                        Button("#\(item.tag)（\(item.count)）") {
                            app.startReview(.tag(item.tag), updatesSchedule: cramUpdatesSchedule)
                        }
                    }
                }
            }

            Divider()
            Toggle("专项学习计入排期", isOn: $cramUpdatesSchedule)
        } label: {
            Label("专项学习", systemImage: "bolt.circle")
                .font(.subheadline.weight(.medium))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: - Section 2: Smart Collections (全部 / 收藏 / 分类旗标 / 熟悉)

    private var collectionsSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                CollectionTile(
                    title: "全部卡片",
                    count: summary.total,
                    systemImage: "square.stack.3d.up.fill",
                    tint: .blue,
                    isSelected: filter.state == .all && filter.grade == nil && filter.flag == nil
                ) {
                    withAnimation(.easeOut(duration: 0.15)) {
                        filter.state = .all
                        filter.grade = nil
                        filter.flag = nil
                    }
                }

                CollectionTile(
                    title: "收藏",
                    count: summary.starred,
                    systemImage: "star.fill",
                    tint: .yellow,
                    isSelected: filter.state == .starred
                ) {
                    toggleCollection(.starred)
                }

                CollectionTile(
                    title: "分类旗标",
                    count: summary.flagged,
                    systemImage: "flag.fill",
                    tint: .orange,
                    isSelected: filter.state == .flagged
                ) {
                    toggleCollection(.flagged)
                }

                CollectionTile(
                    title: "熟悉 · 免复习",
                    count: summary.familiar,
                    systemImage: "checkmark.seal.fill",
                    tint: .green,
                    isSelected: filter.state == .familiar
                ) {
                    toggleCollection(.familiar)
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    private func toggleCollection(_ target: BrowserFilter.StateFilter) {
        withAnimation(.easeOut(duration: 0.15)) {
            if filter.state == target {
                filter.state = .all
                filter.flag = nil
            } else {
                filter.state = target
                if target != .flagged { filter.flag = nil }
                if target == .familiar { filter.grade = nil }
            }
        }
    }

    private var flagPaletteBar: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    flagFilterChip(nil, title: "全部旗标", count: summary.flagged, color: .orange)
                    ForEach(CardFlag.palette, id: \.self) { flag in
                        flagFilterChip(
                            flag,
                            title: app.preferences.flagName(flag),
                            count: summary.byFlag[flag] ?? 0,
                            color: flag.color
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func flagFilterChip(_ flag: CardFlag?, title: String, count: Int, color: Color) -> some View {
        let active = filter.flag == flag
        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                filter.flag = flag
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "flag.fill")
                    .foregroundStyle(active ? .white : color)
                Text(title)
                Text("\(count)")
                    .monospacedDigit()
                    .opacity(0.8)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .foregroundStyle(active ? .white : .primary)
            .background(active ? color : color.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section 3: 3-Option Grade Tabs (困难 / 一般 / 简单) + Card List

    private var cardsListSection: some View {
        Section {
            gradeTabsBar
            if rows.isEmpty {
                emptyState
            } else {
                ForEach(rows) { row in
                    CardBrowserRowView(
                        row: row,
                        onOpenInMap: { app.open(row.card.documentID, revealing: row.card.nodeID) },
                        onToggleStar: {
                            app.perform { _ = try app.review.toggleStarred(row.id) }
                        },
                        onSetFlag: { flag in
                            app.perform { try app.review.setFlag([row.id], flag) }
                        },
                        onToggleFamiliar: {
                            let next = !row.card.isFamiliar
                            app.perform {
                                try app.review.setFamiliar([row.id], next)
                                app.info(next ? "已标记为熟悉，后续不再安排复习" : "已恢复复习排期")
                            }
                        },
                        onSetGrade: { grade in
                            app.perform { try app.review.setGrade([row.id], grade) }
                        },
                        onToggleSuspend: {
                            app.perform { try app.review.setSuspended([row.id], !row.card.isSuspended) }
                        },
                        onReset: {
                            selection = [row.id]
                            confirmReset = true
                        }
                    )
                }
            }
        } header: {
            HStack {
                Text(sectionHeading)
                Spacer()
                Text("\(rows.count) 张")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Three-option Apple segmented bar: 困难 · 一般 · 简单.
    /// Tapping an unselected segment filters to it; tapping the active segment returns to all grades.
    private var gradeTabsBar: some View {
        HStack(spacing: 8) {
            ForEach(CardGrade.allCases, id: \.self) { grade in
                let isSelected = filter.grade == grade
                let count = summary.count(for: grade)
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        filter.grade = (filter.grade == grade) ? nil : grade
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(grade.title)
                            .fontWeight(isSelected ? .semibold : .medium)
                        Text("\(count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(isSelected ? .white : .primary)
                    .background(
                        isSelected ? grade.tint : Color.secondary.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    private var sectionHeading: String {
        var parts: [String] = []
        switch filter.state {
        case .all: parts.append("卡片列表")
        case .starred: parts.append("收藏卡片")
        case .flagged:
            if let f = filter.flag { parts.append("\(app.preferences.flagName(f))旗标") }
            else { parts.append("分类旗标卡片") }
        case .familiar: parts.append("已熟悉（不再安排复习）")
        case .suspended: parts.append("已暂停")
        case .due: parts.append("已到期")
        case .new: parts.append("新卡")
        case .learning: parts.append("学习中")
        case .review: parts.append("复习中")
        case .mistakes: parts.append("错题")
        }
        if let g = filter.grade {
            parts.append(g.title)
        }
        return parts.joined(separator: " · ")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "rectangle.stack")
                .font(.title)
                .foregroundStyle(.secondary)
            Text(summary.total == 0 ? "还没有制作卡片" : "没有符合当前筛选条件的卡片")
                .font(.subheadline.weight(.medium))
            Text(summary.total == 0
                 ? "在「思维导图」中选中任意节点，轻点底部工具栏「制卡」即可将节点及其分支生成卡片。"
                 : "轻点上方已选中的难度或分类即可清除筛选。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("按导图文档", selection: $filter.documentID) {
                    Text("全部文档").tag(RowID?.none)
                    ForEach(app.library.documents) { doc in
                        Text(doc.title).tag(RowID?.some(doc.id!))
                    }
                }
                Divider()
                Picker("学习状态", selection: $filter.state) {
                    Text("全部状态").tag(BrowserFilter.StateFilter.all)
                    Text("今日已到期").tag(BrowserFilter.StateFilter.due)
                    Text("新卡").tag(BrowserFilter.StateFilter.new)
                    Text("学习中").tag(BrowserFilter.StateFilter.learning)
                    Text("复习中").tag(BrowserFilter.StateFilter.review)
                    Text("已熟悉（免复习）").tag(BrowserFilter.StateFilter.familiar)
                    Text("已暂停").tag(BrowserFilter.StateFilter.suspended)
                }
                if filter.state != .all || filter.grade != nil || filter.documentID != nil || filter.flag != nil {
                    Divider()
                    Button("清除所有筛选") {
                        filter = BrowserFilter(text: filter.text)
                    }
                }
            } label: {
                Label(
                    "筛选",
                    systemImage: (filter.state == .all && filter.grade == nil && filter.documentID == nil && filter.flag == nil)
                        ? "line.3.horizontal.decrease.circle"
                        : "line.3.horizontal.decrease.circle.fill"
                )
            }
        }
    }
}

// MARK: - Apple Reminders-style Collection Tile

private struct CollectionTile: View {
    let title: String
    let count: Int
    let systemImage: String
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? tint : .white)
                        .frame(width: 28, height: 28)
                        .background(isSelected ? .white : tint, in: Circle())
                    Spacer()
                    Text("\(count)")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(isSelected ? .white : .primary)
                }
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isSelected ? .white.opacity(0.95) : .secondary)
                    .lineLimit(1)
            }
            .padding(12)
            .background(
                isSelected ? tint : Theme.cardBackground,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Native Card Row

private struct CardBrowserRowView: View {
    @Environment(AppModel.self) private var app
    let row: BrowserRow
    let onOpenInMap: () -> Void
    let onToggleStar: () -> Void
    let onSetFlag: (CardFlag) -> Void
    let onToggleFamiliar: () -> Void
    let onSetGrade: (CardGrade) -> Void
    let onToggleSuspend: () -> Void
    let onReset: () -> Void

    var body: some View {
        let card = row.card
        let grade = card.effectiveGrade
        let trimmedNote = row.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        HStack(alignment: .center, spacing: 10) {
            if card.flag != .none {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(card.flag.color)
                    .frame(width: 4)
                    .padding(.vertical, 3)
            }

            Button(action: onOpenInMap) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ClozeRenderer.plainText(row.content).isEmpty ? "（空白节点）" : ClozeRenderer.plainText(row.content))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if !trimmedNote.isEmpty {
                        NoteCalloutBox(note: trimmedNote, compact: true)
                    }

                    HStack(spacing: 6) {
                        Pill(text: grade.title, tint: grade.tint)
                        Text(card.cardType.label + (card.cardType == .cloze ? " c\(card.clozeIndex)" : ""))
                        if card.isFamiliar {
                            Label("已熟悉 · 免复习", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        } else if card.isSuspended {
                            Text("已暂停")
                        } else if card.state != .new {
                            Text(card.dueAt.formatted(.relative(presentation: .named)))
                        } else {
                            Text("新卡")
                        }
                        if card.flag != .none {
                            Pill(
                                text: app.preferences.flagName(card.flag),
                                systemImage: "flag.fill",
                                tint: card.flag.color
                            )
                        }
                        Spacer(minLength: 4)
                        Text(row.documentTitle)
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Quick inline multi-color flag menu button
            Menu {
                FlagPickerMenuContent(selected: card.flag, onSelect: onSetFlag)
            } label: {
                Image(systemName: card.flag == .none ? "flag" : "flag.fill")
                    .foregroundStyle(card.flag == .none ? Color.secondary.opacity(0.4) : card.flag.color)
                    .font(.subheadline)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help("设置分类旗标")

            // Quick inline star button
            Button(action: onToggleStar) {
                Image(systemName: card.isStarred ? "star.fill" : "star")
                    .foregroundStyle(card.isStarred ? .yellow : .secondary.opacity(0.45))
                    .font(.body)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(card.isStarred ? "取消收藏" : "收藏")
        }
        .padding(.vertical, 3)
        .opacity(card.isSuspended ? 0.5 : 1)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(action: onToggleFamiliar) {
                Label(card.isFamiliar ? "恢复复习" : "熟悉", systemImage: "checkmark.seal.fill")
            }
            .tint(.green)

            Button(action: onToggleStar) {
                Label(card.isStarred ? "取消收藏" : "收藏", systemImage: "star.fill")
            }
            .tint(.yellow)
        }
        .swipeActions(edge: .trailing) {
            Button(action: onToggleSuspend) {
                Label(card.isSuspended ? "恢复" : "暂停", systemImage: "pause.circle")
            }
            .tint(.gray)

            Button {
                let next: CardFlag = card.flag == .none ? .red : .none
                onSetFlag(next)
            } label: {
                Label(card.flag == .none ? "标旗" : "去旗", systemImage: "flag.fill")
            }
            .tint(.orange)
        }
        .contextMenu {
            Button(action: onOpenInMap) {
                Label("在思维导图中定位", systemImage: "point.3.connected.trianglepath.dotted")
            }
            Divider()
            Button(action: onToggleStar) {
                Label(card.isStarred ? "取消收藏" : "收藏卡片", systemImage: card.isStarred ? "star.slash" : "star")
            }
            Menu {
                FlagPickerMenuContent(selected: card.flag, onSelect: onSetFlag)
            } label: {
                Label("分类旗标", systemImage: "flag")
            }
            Button(action: onToggleFamiliar) {
                Label(
                    card.isFamiliar ? "取消熟悉（恢复后续复习）" : "标记为熟悉（不再安排复习）",
                    systemImage: card.isFamiliar ? "arrow.clockwise.circle" : "checkmark.seal"
                )
            }
            Menu {
                ForEach(CardGrade.allCases, id: \.self) { g in
                    Button {
                        onSetGrade(g)
                    } label: {
                        if grade == g {
                            Label(g.title, systemImage: "checkmark")
                        } else {
                            Text(g.title)
                        }
                    }
                }
            } label: {
                Label("难度归类", systemImage: "slider.horizontal.3")
            }
            Divider()
            Button(action: onToggleSuspend) {
                Label(card.isSuspended ? "恢复排期" : "暂停此卡", systemImage: "pause.circle")
            }
            Button(role: .destructive, action: onReset) {
                Label("重置为新卡", systemImage: "arrow.counterclockwise")
            }
        }
    }
}
