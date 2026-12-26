import MindAnkiCore
import SwiftUI

/// Merged "卡片" tab: Apple-native daily review hub + card browser with
/// 3 difficulty tabs ("困难", "一般", "简单"), favourites ("收藏"),
/// category flags ("分类旗标"), and permanent familiar ("熟悉 · 不再安排复习").
struct CardsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var filter = BrowserFilter()
    @State private var rows: [BrowserRow] = []
    @State private var hasLoadedRows = false
    @State private var displayLimit = 100
    @State private var summary = BrowserSummary()
    @State private var tags: [TagCount] = []
    @State private var isSelecting = false
    @State private var selection = Set<RowID>()
    @State private var confirmReset = false
    @State private var cramUpdatesSchedule = false
    @State private var showCardSettings = false
    @State private var showFilteredCram = false
    @State private var showStudyHeatmap = false
    @State private var showAudioReview = false
    @State private var showFSRSOptimizer = false
    @State private var showLoadBalancer = false
    @State private var showExamRiskSprint = false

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
        #else
        .listStyle(.inset)
        #endif
        .refreshable {
            await app.pullToRefreshSync()
        }
        .navigationTitle("卡片")
        .searchable(text: $filter.text, prompt: "搜索卡片内容或 #标签")
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if isSelecting && !selection.isEmpty {
                batchActionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.24), value: isSelecting)
        .animation(.spring(duration: 0.22), value: selection.isEmpty)
        .nativeSelectionFeedback(trigger: filter.grade, enabled: app.preferences.enableHaptics)
        .nativeSelectionFeedback(trigger: filter.state, enabled: app.preferences.enableHaptics)
        .onChange(of: filter) { _, _ in
            displayLimit = 100
        }
        .sheet(isPresented: $showCardSettings) {
            CardsSettingsSheet()
                .environment(app)
        }
        .sheet(isPresented: $showFilteredCram) {
            FilteredCramSessionSheet()
                .environment(app)
        }
        .sheet(isPresented: $showStudyHeatmap) {
            StudyHeatmapAndMasterySheet()
                .environment(app)
        }
        .sheet(isPresented: $showAudioReview) {
            HandsFreeAudioReviewSheet()
                .environment(app)
        }
        .sheet(isPresented: $showFSRSOptimizer) {
            FSRSOptimizerSheet()
                .environment(app)
        }
        .sheet(isPresented: $showLoadBalancer) {
            ReviewLoadBalancerSheet()
                .environment(app)
        }
        .sheet(isPresented: $showExamRiskSprint) {
            ExamRiskSprintSheet(documentID: filter.documentID, folderID: filter.folderID)
                .environment(app)
        }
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
                app.perform {
                    try app.review.reset(ids)
                    app.info("已将 \(ids.count) 张卡片重置为新卡")
                }
            }
        }
    }

    // MARK: - Group Scope & Live DB Observation

    private var activeGroupLabel: String {
        if let fid = filter.folderID, let folder = app.folder(fid) {
            return folder.name
        }
        if let did = filter.documentID, let doc = app.document(did) {
            return doc.title
        }
        return "全部群组"
    }

    private var activeGroupIcon: String {
        if filter.folderID != nil {
            return "folder.fill"
        }
        if let did = filter.documentID, let doc = app.document(did) {
            return doc.isCardDeck ? "rectangle.stack.fill" : "point.3.connected.trianglepath.dotted"
        }
        return "square.stack.3d.up"
    }

    private var isGroupFiltered: Bool {
        filter.folderID != nil || filter.documentID != nil
    }

    private var totals: DeckCounts {
        if let fid = filter.folderID {
            return app.aggregatedCounts(inFolder: fid)
        }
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

    private func startDailyReviewForActiveGroup() {
        if let fid = filter.folderID {
            app.startReview(.dailyFolder(fid))
        } else {
            app.startReview(.daily(documentID: filter.documentID))
        }
    }

    private func observe() async {
        guard let db = app.database else { return }
        if let fid = filter.folderID, app.folder(fid) == nil {
            filter.folderID = nil
        }
        if let did = filter.documentID, app.document(did) == nil {
            filter.documentID = nil
        }
        tags = (try? app.search.allTags()) ?? []
        let currentFilter = filter
        let stream = db.observe { db -> ([BrowserRow], BrowserSummary) in
            let r = try BrowserRepository.rows(db, currentFilter)
            let s = try BrowserRepository.summary(
                db,
                documentID: currentFilter.documentID,
                folderID: currentFilter.folderID
            )
            return (r, s)
        }
        do {
            for try await (r, s) in stream {
                var tx = Transaction(animation: nil)
                tx.disablesAnimations = true
                withTransaction(tx) {
                    rows = r
                    summary = s
                    hasLoadedRows = true
                    selection.formIntersection(r.map(\.id))
                }
            }
        } catch is CancellationError {
        } catch {
            app.show(error)
        }
    }

    // MARK: - Section 1: Today's Review Hero (with Embedded Group Selector & High-Contrast Action Button)

    private var todayHeroSection: some View {
        let t = totals
        return Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("今日待复习")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            heroGroupFilterMenu
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(t.dueTotal)")
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("张待学习")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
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

                if let quota = CountdownStudyQuota.compute(
                    goal: app.countdownGoal,
                    unlearnedCards: max(0, t.total - summary.familiar),
                    dueToday: t.dueTotal
                ) {
                    HStack(spacing: 6) {
                        Image(systemName: "flag.checkered")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(quota.bannerText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Button {
                    startDailyReviewForActiveGroup()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: t.dueTotal > 0 ? "book.pages.fill" : "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                        Text(t.dueTotal > 0 ? "开始今日复习" : "今日计划已完成")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(t.dueTotal > 0 ? Theme.monoOnInk(colorScheme) : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        Capsule(style: .continuous)
                            .fill(t.dueTotal > 0 ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(t.dueTotal == 0)

                HStack(spacing: 8) {
                    Button {
                        showExamRiskSprint = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "flame.fill")
                                .font(.caption.weight(.semibold))
                            Text("考前遗忘预警")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("按考试当天 FSRS-5 预测记忆率从低到高排序，专攻高危遗忘卡片")

                    Button {
                        showAudioReview = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "headphones")
                                .font(.caption.weight(.semibold))
                            Text("磨耳朵听卡")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("沉浸式自动朗读题干、思考倒计时、助记与答案，支持后台播放与耳机线控")
                }
            }
            .padding(.vertical, 6)
        }
    }

    /// Group filter pill placed inside the "今日待复习" card:
    /// displays the active group name (`全部群组` / folder group name / root standalone deck)
    /// and aggregates folder contents by folder group name without listing individual inner documents/cards.
    private var heroGroupFilterMenu: some View {
        let folderGroups = app.topLevelFolderGroups
        let rootDocs = app.standaloneRootDocuments

        return Menu {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    filter.folderID = nil
                    filter.documentID = nil
                }
            } label: {
                if !isGroupFiltered {
                    Label("全部群组（\(app.totalDue) 待学）", systemImage: "checkmark")
                } else {
                    Label("全部群组（\(app.totalDue) 待学）", systemImage: "square.stack.3d.up")
                }
            }

            if !folderGroups.isEmpty {
                Section("文件夹群组") {
                    ForEach(folderGroups) { folder in
                        if let fid = folder.id {
                            let c = app.aggregatedCounts(inFolder: fid)
                            let isCurrent = filter.folderID == fid
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    filter.folderID = fid
                                    filter.documentID = nil
                                }
                            } label: {
                                Label(
                                    "\(folder.name)（\(c.total) 张）",
                                    systemImage: isCurrent ? "checkmark" : "folder.fill"
                                )
                            }
                        }
                    }
                }
            }

            if !rootDocs.isEmpty {
                Section(folderGroups.isEmpty ? "群组与牌组" : "未分组导图 / 牌组") {
                    ForEach(rootDocs) { doc in
                        if let did = doc.id {
                            let c = app.library.counts[did] ?? DeckCounts()
                            let isCurrent = filter.documentID == did && filter.folderID == nil
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    filter.folderID = nil
                                    filter.documentID = did
                                }
                            } label: {
                                Label(
                                    "\(doc.title)（\(c.total) 张）",
                                    systemImage: isCurrent
                                        ? "checkmark"
                                        : (doc.isCardDeck ? "rectangle.stack.fill" : "point.3.connected.trianglepath.dotted")
                                )
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: activeGroupIcon)
                    .font(.caption2.weight(.semibold))
                Text(activeGroupLabel)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundStyle(isGroupFiltered ? Theme.monoOnInk(colorScheme) : Color.primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isGroupFiltered ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08))
            )
        }
        .buttonStyle(.plain)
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
        let folderGroups = app.topLevelFolderGroups
        let rootDocs = app.standaloneRootDocuments

        return Menu {
            Section("按分类专项学习") {
                Button {
                    app.startReview(.mistakes, updatesSchedule: cramUpdatesSchedule)
                } label: {
                    Label("顽固难点（\(summary.leeches)）", systemImage: "exclamationmark.triangle.fill")
                }
                .disabled(summary.leeches == 0)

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

            if !folderGroups.isEmpty || !rootDocs.isEmpty {
                Section("按群组专项突击") {
                    ForEach(folderGroups) { folder in
                        if let fid = folder.id {
                            let count = app.aggregatedCounts(inFolder: fid).total
                            if count > 0 {
                                Button {
                                    app.startReview(.folder(fid), updatesSchedule: cramUpdatesSchedule)
                                } label: {
                                    Label("\(folder.name)（\(count)）", systemImage: "folder.fill")
                                }
                            }
                        }
                    }
                    ForEach(rootDocs) { doc in
                        if let did = doc.id {
                            let count = app.library.counts[did]?.total ?? 0
                            if count > 0 {
                                Button {
                                    app.startReview(.document(did), updatesSchedule: cramUpdatesSchedule)
                                } label: {
                                    Label(
                                        "\(doc.title)（\(count)）",
                                        systemImage: doc.isCardDeck ? "rectangle.stack.fill" : "point.3.connected.trianglepath.dotted"
                                    )
                                }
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
                .font(.footnote.weight(.semibold))
        }
        .nativeGlassButton()
        .controlSize(.small)
    }

    // MARK: - Section 2: Smart Collections (全部 / 收藏 / 分类旗标 / 顽固难点 / 熟悉)

    private var collectionsSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 10)], spacing: 10) {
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
                    title: "顽固难点",
                    count: summary.leeches,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .red,
                    isSelected: filter.state == .mistakes
                ) {
                    toggleCollection(.mistakes)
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
            .listRowInsets(EdgeInsets(top: 10, leading: 6, bottom: 10, trailing: 6))
            .listRowSeparator(.hidden)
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
                if hasLoadedRows {
                    emptyState
                }
            } else {
                let visibleRows = rows.prefix(displayLimit)
                ForEach(visibleRows) { row in
                    CardBrowserRowView(
                        row: row,
                        flagLabel: row.card.flag == .none ? "" : app.preferences.flagName(row.card.flag),
                        isSelecting: isSelecting,
                        isSelected: selection.contains(row.id),
                        onToggleSelect: {
                            Haptics.selection(enabled: app.preferences.enableHaptics)
                            if selection.contains(row.id) {
                                selection.remove(row.id)
                            } else {
                                selection.insert(row.id)
                            }
                        },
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
                    .equatable()
                }

                if rows.count > displayLimit {
                    Button {
                        displayLimit += 120
                    } label: {
                        HStack {
                            Spacer()
                            Text("继续下滑加载更多（已显示 \(min(displayLimit, rows.count)) / \(rows.count) 张）")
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
            cardListHeaderBar
                .textCase(nil)
        }
    }

    /// Card list section header with trailing count, learning-state filter (`筛选`), and batch mode (`批量`) controls.
    private var cardListHeaderBar: some View {
        HStack(spacing: 8) {
            Text(sectionHeading)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if filter.state == .mistakes && !rows.isEmpty {
                Button {
                    app.startReview(.mistakes, updatesSchedule: cramUpdatesSchedule)
                } label: {
                    Label("突击难点", systemImage: "bolt.fill")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
            }

            Spacer(minLength: 6)

            if isSelecting && !selection.isEmpty {
                Text("已选 \(selection.count)/\(rows.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary)
            } else {
                Text("\(rows.count) 张")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            listHeaderStatusFilterMenu

            if isSelecting && !rows.isEmpty {
                Button(selection.count == rows.count ? "取消全选" : "全选") {
                    if selection.count == rows.count {
                        selection.removeAll()
                    } else {
                        selection = Set(rows.map(\.id))
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .buttonStyle(.plain)
            }

            if !rows.isEmpty || isSelecting {
                Button {
                    isSelecting.toggle()
                    if !isSelecting {
                        selection.removeAll()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: isSelecting ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.caption)
                        Text(isSelecting ? "完成" : "批量")
                            .font(.caption.weight(isSelecting ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelecting ? Theme.monoOnInk(colorScheme) : Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelecting ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var isStatusFilterActive: Bool {
        filter.state != .all || filter.grade != nil || filter.flag != nil
    }

    private var listHeaderStatusFilterMenu: some View {
        Menu {
            Picker("学习状态", selection: $filter.state) {
                Text("全部状态").tag(BrowserFilter.StateFilter.all)
                Text("今日已到期").tag(BrowserFilter.StateFilter.due)
                Text("顽固难点（遗忘 ≥ 2）").tag(BrowserFilter.StateFilter.mistakes)
                Text("新卡").tag(BrowserFilter.StateFilter.new)
                Text("学习中").tag(BrowserFilter.StateFilter.learning)
                Text("复习中").tag(BrowserFilter.StateFilter.review)
                Text("已熟悉（免复习）").tag(BrowserFilter.StateFilter.familiar)
                Text("已暂停").tag(BrowserFilter.StateFilter.suspended)
            }
            if isStatusFilterActive || isGroupFiltered {
                Divider()
                Button("清除状态筛选") {
                    filter.state = .all
                    filter.grade = nil
                    filter.flag = nil
                }
                if isGroupFiltered {
                    Button("切换回全部群组") {
                        filter.folderID = nil
                        filter.documentID = nil
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(
                    systemName: isStatusFilterActive
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle"
                )
                .font(.caption)
                Text("筛选")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(isStatusFilterActive ? Theme.monoOnInk(colorScheme) : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isStatusFilterActive ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Liquid Glass Multi-Select Batch Action Bar

    private var batchActionBar: some View {
        let orderedSelected = rows.map(\.id).filter { selection.contains($0) }
        let selectedCards = rows.filter { selection.contains($0.id) }.map(\.card)
        let allSuspended = !selectedCards.isEmpty && selectedCards.allSatisfy(\.isSuspended)

        return NativeGlassContainer(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        app.startReview(.custom(orderedSelected), updatesSchedule: cramUpdatesSchedule)
                    } label: {
                        Label("专项刷题 (\(selection.count))", systemImage: "bolt.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .nativeGlassButton(prominent: true)
                    .controlSize(.small)

                    Menu {
                        FlagPickerMenuContent(selected: .none) { flag in
                            let ids = orderedSelected
                            app.perform {
                                try app.review.setFlag(ids, flag)
                                app.info(flag == .none ? "已清除所选卡片旗标" : "已为 \(ids.count) 张卡片设置旗标")
                            }
                        }
                    } label: {
                        Label("标旗", systemImage: "flag")
                            .font(.caption.weight(.medium))
                    }
                    .nativeGlassButton()
                    .controlSize(.small)

                    Button {
                        let ids = orderedSelected
                        app.perform {
                            try app.review.setFamiliar(ids, true)
                            app.info("已将 \(ids.count) 张卡片标为熟悉")
                        }
                        selection.removeAll()
                    } label: {
                        Label("标为熟悉", systemImage: "checkmark.seal")
                            .font(.caption.weight(.medium))
                    }
                    .nativeGlassButton()
                    .controlSize(.small)

                    Button {
                        let ids = orderedSelected
                        let next = !allSuspended
                        app.perform {
                            try app.review.setSuspended(ids, next)
                            app.info(next ? "已暂停 \(ids.count) 张卡片" : "已恢复 \(ids.count) 张卡片排期")
                        }
                    } label: {
                        Label(allSuspended ? "恢复排期" : "暂停", systemImage: "pause.circle")
                            .font(.caption.weight(.medium))
                    }
                    .nativeGlassButton()
                    .controlSize(.small)

                    Button(role: .destructive) {
                        confirmReset = true
                    } label: {
                        Label("重置", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.medium))
                    }
                    .nativeGlassButton()
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .nativeGlassSurface(in: Capsule(), interactive: true)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
    }

    /// Genuine Apple segmented Picker (`全部 · 困难 · 一般 · 简单`) with Liquid Glass morphing on iOS 26/27 & macOS 26/27.
    private var gradeTabsBar: some View {
        Picker("难度分类", selection: $filter.grade.animation(.easeOut(duration: 0.15))) {
            Text("全部 (\(summary.total))")
                .tag(CardGrade?.none)
            ForEach(CardGrade.allCases, id: \.self) { grade in
                Text("\(grade.title) (\(summary.count(for: grade)))")
                    .tag(CardGrade?.some(grade))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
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
        case .mistakes: parts.append("顽固难点（遗忘 ≥ 2 次）")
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
                 ? "在「思维导图」中选中任意节点轻点「制卡」，或在「文件」页导入 Anki 牌组即可开始学习。"
                 : "切换上方分段选项或筛选条件即可查看其他卡片。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - Native System Toolbar (Cards & Review Settings)

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button {
                    showExamRiskSprint = true
                } label: {
                    Label("考前遗忘预警智能排程", systemImage: "flame.fill")
                }
                Button {
                    showAudioReview = true
                } label: {
                    Label("听觉磨耳朵复习（后台 / 线控连播）", systemImage: "headphones")
                }
                Button {
                    showFilteredCram = true
                } label: {
                    Label("顽固错题本与多维自定义组卷", systemImage: "line.3.horizontal.decrease.circle")
                }
                Divider()
                Button {
                    showStudyHeatmap = true
                } label: {
                    Label("学习热力图与掌握度看板", systemImage: "calendar")
                }
                Button {
                    showFSRSOptimizer = true
                } label: {
                    Label("FSRS-5 个人记忆曲线拟合", systemImage: "chart.line.uptrend.xyaxis")
                }
                Button {
                    showLoadBalancer = true
                } label: {
                    Label("未来 30 天复习负荷预测与均衡", systemImage: "waveform.path.ecg")
                }
            } label: {
                Label("复习与分析工具", systemImage: "sparkles")
            }
            .help("考前遗忘预警、听觉复习、错题组卷、热力图、FSRS-5 拟合与负荷预测")

            Button {
                let targetDeck = filter.documentID.flatMap { id in
                    app.document(id)?.isCardDeck == true ? id : nil
                }
                app.presentNewStandaloneCard(deckID: targetDeck, folderID: filter.folderID)
            } label: {
                Label("新建卡片", systemImage: "plus")
            }
            .help("新建独立卡片（问答题、填空题、选择题、单面卡、单词卡）")

            Button {
                showCardSettings = true
            } label: {
                Label("卡片与复习设置", systemImage: "slider.horizontal.3")
            }
            .help("卡片与复习设置")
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
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.06), lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Native Card Row

private struct CardBrowserRowView: View, Equatable {
    let row: BrowserRow
    let flagLabel: String
    var isSelecting = false
    var isSelected = false
    var onToggleSelect: () -> Void = {}
    let onOpenInMap: () -> Void
    let onToggleStar: () -> Void
    let onSetFlag: (CardFlag) -> Void
    let onToggleFamiliar: () -> Void
    let onSetGrade: (CardGrade) -> Void
    let onToggleSuspend: () -> Void
    let onReset: () -> Void

    nonisolated static func == (lhs: CardBrowserRowView, rhs: CardBrowserRowView) -> Bool {
        lhs.row == rhs.row
            && lhs.flagLabel == rhs.flagLabel
            && lhs.isSelecting == rhs.isSelecting
            && lhs.isSelected == rhs.isSelected
    }

    private static func fastRelativeDueLabel(_ dueAt: Date) -> String {
        let delta = dueAt.timeIntervalSinceNow
        if delta <= 60 { return "已到期" }
        let minutes = Int((delta / 60).rounded())
        if minutes < 60 { return "\(minutes)分钟后" }
        let hours = Int((delta / 3600).rounded())
        if hours < 24 { return "\(hours)小时后" }
        let days = Int((delta / 86_400).rounded())
        if days < 365 { return "\(days)天后" }
        return "\(max(1, days / 365))年后"
    }

    var body: some View {
        let card = row.card
        let grade = card.effectiveGrade
        let plainTitle = row.displayTitle
        let plainNote = row.displayNote

        HStack(alignment: .center, spacing: 10) {
            if isSelecting {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(0.5))
                }
                .buttonStyle(.plain)
            }

            if card.flag != .none {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(card.flag.color)
                    .frame(width: 4)
                    .padding(.vertical, 3)
            }

            Button(action: isSelecting ? onToggleSelect : onOpenInMap) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(plainTitle.isEmpty ? "（图片或空白节点）" : plainTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if !plainNote.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                                .fill(Color.orange.opacity(0.85))
                                .frame(width: 2.5, height: 14)
                                .padding(.top, 1.5)
                            Text(plainNote)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }

                    HStack(spacing: 6) {
                        Pill(text: grade.title, tint: grade.tint)
                        if card.lapses >= 2 && !card.isFamiliar {
                            Pill(text: "遗忘\(card.lapses)次", systemImage: "exclamationmark.triangle.fill", tint: .red)
                        }
                        Text(card.cardType.label + (card.cardType == .cloze ? " c\(card.clozeIndex)" : ""))
                        if card.isFamiliar {
                            Label("已熟悉 · 免复习", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        } else if card.isSuspended {
                            Text("已暂停")
                        } else if card.state != .new {
                            Text(Self.fastRelativeDueLabel(card.dueAt))
                        } else {
                            Text("新卡")
                        }
                        if card.flag != .none {
                            Pill(
                                text: flagLabel,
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

            if !isSelecting {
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
            let isDeck = row.isCardDeck
            Button(action: onOpenInMap) {
                Label(
                    isDeck ? "在导入牌组中查看" : "在思维导图中定位",
                    systemImage: isDeck ? "rectangle.stack.fill" : "point.3.connected.trianglepath.dotted"
                )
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

// MARK: - Relocated Cards & Review Settings Sheet (Hosted Inside 卡片 Tab)

struct CardsSettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            Form {
                CardsAndReviewSection()

                Section("高阶与分类管理") {
                    NavigationLink {
                        Form {
                            FlagNamesSection()
                        }
                        .formStyle(.grouped)
                        .navigationTitle("分类旗标名称")
                    } label: {
                        SettingsRowLabel(title: "自定义分类旗标名称", systemImage: "flag")
                    }

                    NavigationLink {
                        Form {
                            FSRSAdvancedSection()
                        }
                        .formStyle(.grouped)
                        .navigationTitle("FSRS-5 记忆算法")
                    } label: {
                        SettingsRowLabel(title: "FSRS-5 记忆算法参数", systemImage: "brain")
                    }
                }

                Section("Anki 牌组互通") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            app.transfer.beginImport(into: nil)
                        }
                    } label: {
                        SettingsRowLabel(title: "导入 Anki 牌组 (.apkg)…", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.plain)

                    Button {
                        let ids = app.library.documents.compactMap(\.id)
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            app.transfer.beginExport(documentIDs: ids)
                        }
                    } label: {
                        SettingsRowLabel(title: "导出卡片为 Anki 牌组 (.apkg)…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.plain)
                    .disabled(app.library.documents.isEmpty)
                }
            }
            .formStyle(.grouped)
            .tint(Theme.monoToggleTint(colorScheme))
            .navigationTitle("卡片与复习设置")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 540)
        #endif
    }
}

struct CardsAndReviewSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var limitText = ""
    @FocusState private var isLimitFieldFocused: Bool

    var body: some View {
        @Bindable var prefs = app.preferences
        Section {
            HStack(spacing: 10) {
                SettingsRowLabel(title: "每日新卡默认上限", systemImage: "rectangle.stack.badge.plus")
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    TextField("20", text: $limitText)
                        .textFieldStyle(.plain)
                        .font(.body.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .focused($isLimitFieldFocused)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .frame(width: 56, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isLimitFieldFocused ? Color.primary.opacity(0.35) : Color.primary.opacity(0.10),
                                    lineWidth: 0.8
                                )
                        )
                        .onChange(of: limitText) { _, newValue in
                            let digitsOnly = newValue.filter(\.isNumber)
                            if digitsOnly != newValue {
                                limitText = digitsOnly
                                return
                            }
                            if let parsed = Int(digitsOnly) {
                                let clamped = min(max(parsed, 0), 9999)
                                if clamped != parsed {
                                    limitText = "\(clamped)"
                                }
                                applyDailyNewLimit(clamped)
                            }
                        }
                        .onSubmit {
                            commitLimitField()
                        }
                        .onChange(of: isLimitFieldFocused) { _, focused in
                            if !focused {
                                commitLimitField()
                            }
                        }
                    Text("张")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $prefs.burySiblingCards) {
                SettingsRowLabel(title: "自动延后同节点兄弟卡（防串联提示）", systemImage: "square.stack.3d.down.forward")
            }
            Toggle(isOn: $prefs.listOverlapMode) {
                SettingsRowLabel(title: "多子节点卡默认开启列表顺序遮罩", systemImage: "list.number")
            }
            Toggle(isOn: $prefs.progressiveBranchReveal) {
                SettingsRowLabel(title: "分支卡逐条渐进揭晓", systemImage: "list.bullet.rectangle.portrait")
            }
            Toggle(isOn: $prefs.autoSpeakOnReveal) {
                SettingsRowLabel(title: "翻面时自动离线语音朗读", systemImage: "speaker.wave.2")
            }
            Toggle(isOn: $prefs.showIntervalPreview) {
                SettingsRowLabel(title: "评分按钮显示下次复习时间", systemImage: "clock")
            }
            Toggle(isOn: $prefs.enableSwipeToGrade) {
                SettingsRowLabel(title: "复习页滑动手势评分", systemImage: "hand.draw")
            }
            Toggle(isOn: $prefs.enableHaptics) {
                SettingsRowLabel(title: "触觉震动反馈", systemImage: "hand.tap")
            }
        } header: {
            Text("卡片与复习")
        } footer: {
            Text("修改每日新卡上限后将自动同步应用到现有牌组与文档。已大幅降低滑动手势灵敏度以防止阅读时误触，也可在此随时关闭滑动评分。")
        }
        .tint(Theme.monoToggleTint(colorScheme))
        .onAppear {
            limitText = "\(app.preferences.defaultDailyNewLimit)"
        }
    }

    private func commitLimitField() {
        let digitsOnly = limitText.filter(\.isNumber)
        let clamped = min(max(Int(digitsOnly) ?? app.preferences.defaultDailyNewLimit, 0), 9999)
        limitText = "\(clamped)"
        applyDailyNewLimit(clamped)
    }

    private func applyDailyNewLimit(_ limit: Int) {
        if app.preferences.defaultDailyNewLimit != limit {
            app.preferences.defaultDailyNewLimit = limit
        }
        if app.database != nil {
            try? app.outline.setAllDailyNewLimits(limit)
        }
    }
}

struct FlagNamesSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            ForEach(CardFlag.palette, id: \.self) { flag in
                HStack(spacing: 10) {
                    Image(systemName: "flag.fill")
                        .foregroundStyle(flag.color)
                        .frame(width: 24)
                    Text(flag.colorName)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    TextField(
                        flag.defaultName,
                        text: Binding(
                            get: { app.preferences.flagName(flag) },
                            set: { app.preferences.setFlagName($0, for: flag) }
                        )
                    )
                    .multilineTextAlignment(.trailing)
                }
            }
            Button {
                app.preferences.resetFlagNames()
                app.info("已恢复默认旗标名称")
            } label: {
                SettingsRowLabel(title: "恢复默认分类名称", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.plain)
        } header: {
            Text("分类旗标名称")
        } footer: {
            Text("7 种颜色旗标与 Anki 旗标编号（1–7）完全互通，导出 .apkg 时保留旗标颜色。")
        }
    }
}

struct FSRSAdvancedSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var parameters = FSRSParameters.default
    @State private var rolloverHour = 4
    @State private var learningSteps = ""
    @State private var relearningSteps = ""
    @State private var loaded = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent {
                    Text(parameters.desiredRetention.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } label: {
                    SettingsRowLabel(title: "目标记忆保持率", systemImage: "target")
                }
                Slider(value: $parameters.desiredRetention, in: 0.70...0.97, step: 0.01) {
                    Text("目标记忆保持率")
                }
                .tint(.primary)
                .labelsHidden()
                Text("越高复习越频繁，推荐范围 85%–92%。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Stepper(value: $parameters.maximumInterval, in: 30...36_500, step: 30) {
                LabeledContent {
                    Text("\(parameters.maximumInterval) 天")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } label: {
                    SettingsRowLabel(title: "最大复习间隔", systemImage: "calendar")
                }
            }
            Toggle(isOn: $parameters.enableFuzz) {
                SettingsRowLabel(title: "间隔随机扰动（Fuzz）", systemImage: "waveform.path")
            }
            Toggle(isOn: $parameters.enableShortTerm) {
                SettingsRowLabel(title: "短期学习步进", systemImage: "timer")
            }
            if parameters.enableShortTerm {
                LabeledContent {
                    TextField("1m 10m", text: $learningSteps)
                        .multilineTextAlignment(.trailing)
                } label: {
                    SettingsRowLabel(title: "学习步进", systemImage: "hourglass.bottomhalf.filled")
                }
                LabeledContent {
                    TextField("10m", text: $relearningSteps)
                        .multilineTextAlignment(.trailing)
                } label: {
                    SettingsRowLabel(title: "重学步进", systemImage: "gobackward.10")
                }
            }
            Picker(selection: $rolloverHour) {
                ForEach(0..<24, id: \.self) { h in Text("\(h):00").tag(h) }
            } label: {
                SettingsRowLabel(title: "新的一天开始于", systemImage: "sunrise")
            }
            HStack {
                Button("恢复默认") {
                    parameters = .default
                    rolloverHour = 4
                    syncStepFields()
                }
                .nativeGlassButton()
                Spacer()
                Button("保存算法设置") { apply() }
                    .nativeGlassButton(prominent: true)
                    .disabled(!isDirty)
            }
            .padding(.vertical, 4)
        } header: {
            Text("FSRS-5 记忆算法参数")
        } footer: {
            Text("使用 FSRS-5 标准参数权重；调整后仅对后续复习生效。")
        }
        .tint(Theme.monoToggleTint(colorScheme))
        .task {
            guard !loaded, app.database != nil else { return }
            parameters = app.settings.fsrsParameters()
            rolloverHour = app.settings.rolloverHour()
            syncStepFields()
            loaded = true
        }
    }

    private var stored: (FSRSParameters, Int) {
        guard app.database != nil else { return (.default, 4) }
        return (app.settings.fsrsParameters(), app.settings.rolloverHour())
    }

    private var edited: FSRSParameters {
        var p = parameters
        if let steps = StepFormatter.parse(learningSteps) { p.learningSteps = steps }
        if let steps = StepFormatter.parse(relearningSteps) { p.relearningSteps = steps }
        p.desiredRetention = (p.desiredRetention * 100).rounded() / 100
        return p
    }

    private var isDirty: Bool { stored.0 != edited || stored.1 != rolloverHour }

    private func syncStepFields() {
        learningSteps = StepFormatter.format(parameters.learningSteps)
        relearningSteps = StepFormatter.format(parameters.relearningSteps)
    }

    private func apply() {
        let p = edited
        app.perform {
            let validated = try FSRSParameters(
                weights: p.weights, desiredRetention: p.desiredRetention, maximumInterval: p.maximumInterval,
                enableFuzz: p.enableFuzz, enableShortTerm: p.enableShortTerm,
                learningSteps: p.learningSteps, relearningSteps: p.relearningSteps
            )
            try app.settings.set(validated, for: .fsrsParameters)
            try app.settings.set(rolloverHour, for: .rolloverHour)
            parameters = validated
            syncStepFields()
            app.reloadSettings()
            app.info("FSRS 算法设置已保存")
        }
    }
}

/// `"1m 10m 1h 1d"` ⇄ `[60, 600, 3600, 86400]`.
enum StepFormatter {
    static func parse(_ text: String) -> [TimeInterval]? {
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" })
        if tokens.isEmpty { return [] }
        var result: [TimeInterval] = []
        for token in tokens {
            var t = token.lowercased()
            let unit: TimeInterval
            switch t.last {
            case "s": unit = 1; t.removeLast()
            case "m": unit = 60; t.removeLast()
            case "h": unit = 3600; t.removeLast()
            case "d": unit = 86_400; t.removeLast()
            default: unit = 60
            }
            guard let value = Double(t), value > 0 else { return nil }
            result.append(value * unit)
        }
        return result
    }

    static func format(_ steps: [TimeInterval]) -> String {
        steps.map { s in
            if s >= 86_400, s.truncatingRemainder(dividingBy: 86_400) == 0 { return "\(Int(s / 86_400))d" }
            if s >= 3600, s.truncatingRemainder(dividingBy: 3600) == 0 { return "\(Int(s / 3600))h" }
            if s >= 60, s.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(s / 60))m" }
            return "\(Int(s))s"
        }.joined(separator: " ")
    }
}
