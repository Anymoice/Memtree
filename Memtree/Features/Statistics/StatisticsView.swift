import Charts
import MindAnkiCore
import SwiftUI

enum StatisticsModule: String, CaseIterable, Identifiable {
    case overview
    case heatmap
    case writing
    case dailyReviews
    case retention
    case forecast
    case leaderboard
    case stability
    case hourly
    case cardStates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "总览指标卡片"
        case .heatmap: "365 天年度热力矩阵"
        case .writing: "每日编辑文字"
        case .dailyReviews: "每日复习"
        case .retention: "正确率趋势"
        case .forecast: "未来 30 天到期预测"
        case .leaderboard: "各导图知识库掌握度榜"
        case .stability: "FSRS 记忆半衰期阶梯分布"
        case .hourly: "24 小时黄金学习时段"
        case .cardStates: "卡片状态分布"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .heatmap: "square.grid.3x3.topleft.filled"
        case .writing: "character.cursor.ibeam"
        case .dailyReviews: "chart.bar.xaxis"
        case .retention: "chart.xyaxis.line"
        case .forecast: "calendar.badge.clock"
        case .leaderboard: "list.number"
        case .stability: "brain.head.profile"
        case .hourly: "clock"
        case .cardStates: "chart.pie"
        }
    }

    static func resolvedOrder(from savedRawValues: [String]) -> [StatisticsModule] {
        var ordered: [StatisticsModule] = []
        var seen = Set<StatisticsModule>()
        for raw in savedRawValues {
            if let m = StatisticsModule(rawValue: raw), seen.insert(m).inserted {
                ordered.append(m)
            }
        }
        for m in allCases where seen.insert(m).inserted {
            ordered.append(m)
        }
        return ordered
    }
}

/// 学习统计: customizable & reorderable visualization modules, 365-day activity heatmap matrix,
/// interactive Swift Charts with `.chartXSelection` scrubbing probes, per-document mastery leaderboard,
/// FSRS memory stability tiers, and 24-hour golden study distribution.
struct StatisticsView: View {
    @Environment(AppModel.self) private var app
    @State private var range = 30
    @State private var documentID: RowID?
    @State private var overview = CollectionStats()
    @State private var daily: [DailyReviewStat] = []
    @State private var dailyWriting: [DailyWritingStat] = []
    @State private var yearlyReviews: [DailyReviewStat] = []
    @State private var yearlyWriting: [DailyWritingStat] = []
    @State private var forecast: [ForecastStat] = []
    @State private var leaderboard: [DocumentMasteryStat] = []
    @State private var stabilityBuckets: [StabilityBucketStat] = []
    @State private var hourlyStats: [HourlyReviewStat] = []
    @State private var isCustomizingModules = false

    // Interactive Swift Charts scrubbing selections
    @State private var selectedWritingDate: Date?
    @State private var selectedReviewDate: Date?
    @State private var selectedRetentionDate: Date?
    @State private var selectedForecastOffset: Int?

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    private var visibleModules: [StatisticsModule] {
        let hidden = app.preferences.hiddenStatisticsSections
        return StatisticsModule.resolvedOrder(from: app.preferences.statisticsSectionOrder)
            .filter { !hidden.contains($0.rawValue) }
    }

    var body: some View {
        ScrollView {
            let activeModules = visibleModules
            if activeModules.isEmpty {
                ContentUnavailableView {
                    Label("已隐藏全部统计卡片", systemImage: "eye.slash")
                } description: {
                    Text("轻点右上角筛选与排序按钮，勾选想要展示的可视化模块。")
                } actions: {
                    Button("筛选与排序") {
                        isCustomizingModules = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 80)
            } else {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(activeModules) { module in
                        moduleView(for: module)
                    }
                }
                .padding(18)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.groupedBackground)
        .refreshable {
            await app.pullToRefreshSync()
            load()
        }
        .navigationTitle("统计")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                rangeFilterMenu

                Button {
                    isCustomizingModules = true
                } label: {
                    Label("筛选与排序", systemImage: "slider.horizontal.3")
                }
                .help("筛选和排序可视化统计卡片")
            }
        }
        .sheet(isPresented: $isCustomizingModules) {
            StatisticsModulesCustomizeSheet()
                .environment(app)
        }
        .task(id: Reload(library: app.library, range: range, documentID: documentID)) {
            load()
        }
    }

    @ViewBuilder
    private func moduleView(for module: StatisticsModule) -> some View {
        switch module {
        case .overview:
            overviewGrid
        case .heatmap:
            YearlyActivityHeatmapCard(
                reviews: yearlyReviews,
                writing: yearlyWriting,
                streakDays: overview.streakDays,
                longestStreakDays: overview.longestStreakDays,
                activeStudyDays: overview.activeStudyDays
            )
        case .writing:
            writingChartCard
        case .dailyReviews:
            dailyReviewChartCard
        case .retention:
            retentionChartCard
        case .forecast:
            forecastChartCard
        case .leaderboard:
            if !leaderboard.isEmpty {
                DocumentMasteryLeaderboardCard(
                    items: leaderboard,
                    onOpenMap: { docID in
                        app.open(docID)
                    },
                    onReviewMap: { docID in
                        app.startReview(.document(docID), updatesSchedule: false)
                    }
                )
            }
        case .stability:
            stabilityChartCard
        case .hourly:
            hourlyChartCard
        case .cardStates:
            cardStateDonutCard
        }
    }

    // MARK: - Section 1: Overview Metric Tiles

    private var overviewGrid: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            StatTile(
                title: "今日复习",
                value: "\(overview.todayReviews)",
                detail: overview.todayReviews > 0
                    ? "正确率 \(overview.todayRetention.formatted(.percent.precision(.fractionLength(0))))"
                    : "还没开始",
                systemImage: "checkmark.circle",
                tint: .green
            )
            StatTile(
                title: "编辑文字",
                value: "\(overview.todayTypedChars.formatted()) 字",
                detail: "累计 \(overview.totalTypedChars.formatted()) 字",
                systemImage: "character.cursor.ibeam",
                tint: .indigo
            )
            StatTile(
                title: "连续学习",
                value: "\(overview.streakDays) 天",
                detail: "最长 \(overview.longestStreakDays) 天 · 活跃 \(overview.activeStudyDays) 天",
                systemImage: "flame",
                tint: .orange
            )
            StatTile(
                title: "卡片总数",
                value: "\(overview.totalCards)",
                detail: "熟悉 \(overview.familiarCards) · 收藏 \(overview.starredCards) · 旗标 \(overview.flaggedCards)",
                systemImage: "rectangle.stack",
                tint: .blue
            )
            StatTile(
                title: "平均记忆保持",
                value: overview.averageRetrievability.formatted(.percent.precision(.fractionLength(0))),
                detail: "FSRS 预测当前可回忆概率",
                systemImage: "brain.head.profile",
                tint: .purple
            )
            let mapCount = app.library.documents.filter { !$0.isCardDeck }.count
            StatTile(
                title: "思维导图",
                value: "\(mapCount) 份",
                detail: "\(app.library.folders.count) 个文件夹 · 待复习 \(app.totalDue) 张",
                systemImage: "point.3.connected.trianglepath.dotted",
                tint: .teal
            )
        }
    }

    // MARK: - Section 2: Interactive Time-Series Charts (`.chartXSelection`)

    private var activeWritingPoint: DailyWritingStat? {
        guard let selectedWritingDate else { return nil }
        return nearestStat(in: dailyWriting, to: selectedWritingDate, keyPath: \.day)
    }

    private var writingChartCard: some View {
        let totalTyped = dailyWriting.reduce(0) { $0 + $1.typedChars }
        let subtitle: String = if let pt = activeWritingPoint {
            "\(Self.shortDayLabel(pt.day)) · 编辑 \(pt.typedChars.formatted()) 字"
        } else {
            "最近 \(range) 天 · 合计 \(totalTyped.formatted()) 字"
        }

        return ChartCard(title: "每日编辑文字", subtitle: subtitle, highlightSubtitle: activeWritingPoint != nil) {
            Chart {
                ForEach(dailyWriting) { stat in
                    BarMark(
                        x: .value("日期", stat.day, unit: .day),
                        y: .value("编辑字数", stat.typedChars)
                    )
                    .foregroundStyle(Color.primary.opacity(0.80).gradient)
                    .opacity(activeWritingPoint == nil || activeWritingPoint?.day == stat.day ? 1.0 : 0.36)
                    .cornerRadius(4)
                }
                if let pt = activeWritingPoint {
                    RuleMark(x: .value("选中日期", pt.day, unit: .day))
                        .foregroundStyle(Color.primary.opacity(0.50))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartXSelection(value: $selectedWritingDate)
            .padding(.trailing, 6)
            .frame(height: 165)
            .overlay {
                if dailyWriting.allSatisfy({ $0.typedChars == 0 }) {
                    Text("暂无编辑字数记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var activeReviewPoint: DailyReviewStat? {
        guard let selectedReviewDate else { return nil }
        return nearestStat(in: daily, to: selectedReviewDate, keyPath: \.day)
    }

    private var dailyReviewChartCard: some View {
        let totalPeriodReviews = daily.reduce(0) { $0 + $1.count }
        let subtitle: String = if let pt = activeReviewPoint {
            "\(Self.shortDayLabel(pt.day)) · 共 \(pt.count) 次（复习 \(max(0, pt.count - pt.newCards)) · 新卡 \(pt.newCards)）"
        } else {
            "最近 \(range) 天 · 合计 \(totalPeriodReviews) 次（按住图表滑动可探查单日）"
        }

        return ChartCard(title: "每日复习", subtitle: subtitle, highlightSubtitle: activeReviewPoint != nil) {
            Chart {
                ForEach(daily) { stat in
                    let dimmed = activeReviewPoint != nil && activeReviewPoint?.day != stat.day
                    BarMark(x: .value("日期", stat.day, unit: .day), y: .value("复习", stat.count - stat.newCards))
                        .foregroundStyle(by: .value("类型", "复习"))
                        .opacity(dimmed ? 0.42 : 1.0)
                    BarMark(x: .value("日期", stat.day, unit: .day), y: .value("新卡", stat.newCards))
                        .foregroundStyle(by: .value("类型", "新卡"))
                        .opacity(dimmed ? 0.42 : 1.0)
                }
                if let pt = activeReviewPoint {
                    RuleMark(x: .value("选中日期", pt.day, unit: .day))
                        .foregroundStyle(Color.green.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartForegroundStyleScale(["复习": Color.green, "新卡": Color.blue])
            .chartXSelection(value: $selectedReviewDate)
            .padding(.trailing, 6)
            .frame(height: 180)
        }
    }

    private var activeRetentionPoint: DailyReviewStat? {
        let nonZero = daily.filter { $0.count > 0 }
        guard let selectedRetentionDate, !nonZero.isEmpty else { return nil }
        return nearestStat(in: nonZero, to: selectedRetentionDate, keyPath: \.day)
    }

    private var retentionChartCard: some View {
        let nonZero = daily.filter { $0.count > 0 }
        let subtitle: String = if let pt = activeRetentionPoint {
            "\(Self.shortDayLabel(pt.day)) · 正确率 \(pt.retention.formatted(.percent.precision(.fractionLength(0))))（\(pt.count - pt.again)/\(pt.count)）"
        } else {
            "非「重来」评分占比"
        }

        return ChartCard(title: "正确率趋势", subtitle: subtitle, highlightSubtitle: activeRetentionPoint != nil) {
            Chart {
                ForEach(nonZero) { stat in
                    LineMark(x: .value("日期", stat.day, unit: .day), y: .value("正确率", stat.retention))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("日期", stat.day, unit: .day), y: .value("正确率", stat.retention))
                        .symbolSize(activeRetentionPoint?.day == stat.day ? 58 : 22)
                }
                if let pt = activeRetentionPoint {
                    RuleMark(x: .value("选中日期", pt.day, unit: .day))
                        .foregroundStyle(Color.orange.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartYScale(domain: 0...1)
            .chartYAxis {
                AxisMarks(format: Decimal.FormatStyle.Percent.percent.precision(.fractionLength(0)), values: [0, 0.5, 0.8, 1])
            }
            .foregroundStyle(.orange)
            .chartXSelection(value: $selectedRetentionDate)
            .padding(.trailing, 6)
            .frame(height: 160)
            .overlay {
                if nonZero.isEmpty {
                    Text("暂无复习记录").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var activeForecastPoint: ForecastStat? {
        guard let selectedForecastOffset else { return nil }
        return forecast.first { $0.dayOffset == selectedForecastOffset }
    }

    private var forecastChartCard: some View {
        let totalForecast = forecast.reduce(0) { $0 + $1.count }
        let subtitle: String
        if let pt = activeForecastPoint {
            let label = pt.dayOffset == 0 ? "今天" : "+\(pt.dayOffset) 天后"
            subtitle = "\(label) · 预计到期 \(pt.count) 张"
        } else {
            subtitle = "未来 30 天合计 \(totalForecast) 张"
        }

        return ChartCard(title: "未来 30 天到期预测", subtitle: subtitle, highlightSubtitle: activeForecastPoint != nil) {
            Chart {
                ForEach(forecast) { stat in
                    BarMark(x: .value("天数", stat.dayOffset), y: .value("到期", stat.count))
                        .foregroundStyle(stat.dayOffset == 0 ? Color.red : Color.blue)
                        .opacity(activeForecastPoint == nil || activeForecastPoint?.dayOffset == stat.dayOffset ? 1.0 : 0.42)
                        .cornerRadius(3)
                }
                if let pt = activeForecastPoint {
                    RuleMark(x: .value("选中天数", pt.dayOffset))
                        .foregroundStyle(Color.blue.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartXAxis {
                AxisMarks(values: [0, 7, 14, 21, 29]) { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let d = v.as(Int.self) { Text(d == 0 ? "今天" : "+\(d)d") }
                    }
                }
            }
            .chartXSelection(value: $selectedForecastOffset)
            .padding(.trailing, 6)
            .frame(height: 160)
        }
    }

    // MARK: - Section 3: FSRS Stability Half-Life Tiers & 24-Hour Golden Study Hours

    private func stabilityColor(_ index: Int) -> Color {
        switch index {
        case 0: .blue
        case 1: .red
        case 2: .orange
        case 3: .mint
        case 4: .teal
        default: .green
        }
    }

    private var stabilityChartCard: some View {
        let total = stabilityBuckets.reduce(0) { $0 + $1.count }
        let strongCount = stabilityBuckets.filter { $0.id >= 3 }.reduce(0) { $0 + $1.count }
        let subtitle = total > 0 ? "半衰期 ≥ 15 天稳固卡片 \(strongCount)/\(total) 张" : "基于 FSRS 记忆半衰期分层"

        return ChartCard(title: "FSRS 记忆半衰期阶梯分布", subtitle: subtitle) {
            Chart(stabilityBuckets) { bucket in
                BarMark(
                    x: .value("半衰期区间", bucket.label),
                    y: .value("卡片数", bucket.count)
                )
                .foregroundStyle(stabilityColor(bucket.id).gradient)
                .cornerRadius(5)
                .annotation(position: .top) {
                    if bucket.count > 0 {
                        Text("\(bucket.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 175)
            .overlay {
                if total == 0 {
                    Text("制卡并学习后将展示记忆半衰期阶梯分布")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var hourlyChartCard: some View {
        let peak = hourlyStats.max(by: { $0.count < $1.count })
        let subtitle: String = if let peak, peak.count > 0 {
            "黄金时段 \(peak.hour):00–\(peak.hour + 1):00 · 复习 \(peak.count) 次 · 正确率 \(peak.retention.formatted(.percent.precision(.fractionLength(0))))"
        } else {
            "最近 90 天按小时统计"
        }

        return ChartCard(title: "24 小时黄金学习时段", subtitle: subtitle) {
            Chart(hourlyStats) { stat in
                BarMark(
                    x: .value("时段", stat.hour),
                    y: .value("复习次数", stat.count)
                )
                .foregroundStyle((stat.hour == peak?.hour && stat.count > 0) ? Color.orange.gradient : Color.teal.gradient)
                .cornerRadius(3)
            }
            .chartXScale(domain: 0...23)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 23]) { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let h = v.as(Int.self) { Text("\(h):00") }
                    }
                }
            }
            .padding(.trailing, 8)
            .frame(height: 155)
            .overlay {
                if hourlyStats.allSatisfy({ $0.count == 0 }) {
                    Text("暂无分时段学习记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var cardStateDonutCard: some View {
        ChartCard(title: "卡片状态分布", subtitle: nil) {
            if stateSlices.isEmpty {
                Text("暂无卡片数据")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                HStack(spacing: 16) {
                    Chart(stateSlices, id: \.label) { slice in
                        SectorMark(angle: .value("数量", slice.count), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(slice.color)
                            .cornerRadius(3)
                    }
                    .frame(width: 124, height: 124)

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(stateSlices, id: \.label) { slice in
                            HStack(spacing: 6) {
                                Circle().fill(slice.color).frame(width: 8, height: 8)
                                Text(slice.label)
                                    .font(.footnote)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.84)
                                Spacer(minLength: 4)
                                Text("\(slice.count)")
                                    .font(.footnote.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: 240)
                }
            }
        }
    }

    // MARK: - Helpers & Data Loading

    private func nearestStat<T>(in items: [T], to target: Date, keyPath: KeyPath<T, Date>) -> T? {
        let cal = app.studyDay.calendar
        if let exact = items.first(where: { cal.isDate($0[keyPath: keyPath], inSameDayAs: target) }) {
            return exact
        }
        return items.min {
            abs($0[keyPath: keyPath].timeIntervalSince(target)) < abs($1[keyPath: keyPath].timeIntervalSince(target))
        }
    }

    private static func shortDayLabel(_ date: Date) -> String {
        date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
    }

    private var rangeFilterMenu: some View {
        Menu {
            Picker("范围", selection: $range) {
                Text("7 天").tag(7)
                Text("30 天").tag(30)
                Text("90 天").tag(90)
            }
            Picker("文件", selection: $documentID) {
                Text("全部文件").tag(RowID?.none)
                ForEach(app.library.documents) { doc in
                    if let docID = doc.id {
                        Text(doc.title).tag(RowID?.some(docID))
                    }
                }
            }
        } label: {
            Label("统计范围", systemImage: "calendar")
        }
    }

    private struct Reload: Equatable {
        var library: LibrarySnapshot
        var range: Int
        var documentID: RowID?
    }

    private struct Slice {
        var label: String
        var count: Int
        var color: Color
    }

    private var stateSlices: [Slice] {
        [
            Slice(label: "新卡", count: overview.newCards, color: .blue),
            Slice(label: "学习中", count: overview.learningCards, color: .orange),
            Slice(label: "复习中", count: max(0, overview.reviewCards - overview.matureCards), color: .mint),
            Slice(label: "成熟（≥21d）", count: overview.matureCards, color: .green),
            Slice(label: "已熟悉（免复习）", count: overview.familiarCards, color: .teal),
            Slice(label: "已暂停", count: overview.suspendedCards, color: .gray),
        ].filter { $0.count > 0 }
    }

    private func load() {
        guard app.database != nil else { return }
        do {
            overview = try app.statistics.overview(documentID: documentID, scheduler: app.scheduler)
            daily = try app.statistics.daily(days: range, documentID: documentID)
            dailyWriting = try app.statistics.dailyWriting(days: range, documentID: documentID)
            yearlyReviews = try app.statistics.daily(days: 365, documentID: documentID)
            yearlyWriting = try app.statistics.dailyWriting(days: 365, documentID: documentID)
            forecast = try app.statistics.forecast(days: 30)
            leaderboard = try app.statistics.documentMasteryLeaderboard()
            stabilityBuckets = try app.statistics.stabilityDistribution(documentID: documentID)
            hourlyStats = try app.statistics.hourlyDistribution(days: 90, documentID: documentID)
        } catch {
            app.show(error)
        }
    }
}

// MARK: - 365-Day Yearly Activity Heatmap Matrix ("年度学习与编辑热力矩阵")

private struct YearlyActivityHeatmapCard: View {
    enum MetricMode: String, CaseIterable, Identifiable {
        case reviews = "复习热力"
        case writing = "编辑字数"
        var id: Self { self }
    }

    let reviews: [DailyReviewStat]
    let writing: [DailyWritingStat]
    let streakDays: Int
    let longestStreakDays: Int
    let activeStudyDays: Int

    @State private var mode: MetricMode = .reviews
    @State private var selectedDay: Date?

    private struct DayCell: Identifiable {
        var id: Date { day }
        var day: Date
        var reviewCount: Int
        var typedChars: Int
    }

    private var columnsData: [[DayCell?]] {
        let cal = Calendar.current
        var reviewByDay: [Date: Int] = [:]
        for r in reviews {
            reviewByDay[cal.startOfDay(for: r.day), default: 0] += r.count
        }
        var writeByDay: [Date: Int] = [:]
        for w in writing {
            writeByDay[cal.startOfDay(for: w.day), default: 0] += w.typedChars
        }

        let today = cal.startOfDay(for: .now)
        guard let startRaw = cal.date(byAdding: .day, value: -364, to: today) else { return [] }
        // Monday-first weekday index (0 = Mon ... 6 = Sun)
        let weekday = cal.component(.weekday, from: startRaw)
        let leadingPad = (weekday + 5) % 7

        var flat: [DayCell?] = Array(repeating: nil, count: leadingPad)
        for offset in 0..<365 {
            if let d = cal.date(byAdding: .day, value: offset, to: startRaw) {
                let sd = cal.startOfDay(for: d)
                flat.append(DayCell(
                    day: sd,
                    reviewCount: reviewByDay[sd] ?? 0,
                    typedChars: writeByDay[sd] ?? 0
                ))
            }
        }
        while flat.count % 7 != 0 {
            flat.append(nil)
        }

        var cols: [[DayCell?]] = []
        cols.reserveCapacity(flat.count / 7)
        for idx in stride(from: 0, to: flat.count, by: 7) {
            cols.append(Array(flat[idx..<(idx + 7)]))
        }
        return cols
    }

    private func level(for cell: DayCell) -> Int {
        switch mode {
        case .reviews:
            let v = cell.reviewCount
            if v <= 0 { return 0 }
            if v < 5 { return 1 }
            if v < 15 { return 2 }
            if v < 35 { return 3 }
            return 4
        case .writing:
            let v = cell.typedChars
            if v <= 0 { return 0 }
            if v < 50 { return 1 }
            if v < 200 { return 2 }
            if v < 600 { return 3 }
            return 4
        }
    }

    private func cellColor(level: Int) -> Color {
        if level == 0 {
            return Color.primary.opacity(0.065)
        }
        let base: Color = (mode == .reviews) ? .green : .indigo
        let opacities: [Double] = [0.065, 0.28, 0.50, 0.74, 0.96]
        return base.opacity(opacities[min(max(level, 0), 4)])
    }

    private func monthHeader(for col: [DayCell?], index: Int, allCols: [[DayCell?]]) -> String? {
        let cal = Calendar.current
        guard let firstNonNil = col.compactMap({ $0 }).first else { return nil }
        let month = cal.component(.month, from: firstNonNil.day)
        if index == 0 {
            return "\(month)月"
        }
        if let prevNonNil = allCols[index - 1].compactMap({ $0 }).first {
            let prevMonth = cal.component(.month, from: prevNonNil.day)
            if month != prevMonth {
                return "\(month)月"
            }
        }
        return nil
    }

    var body: some View {
        let cols = columnsData
        let inspectedCell: DayCell? = selectedDay.flatMap { target in
            cols.lazy.flatMap { $0 }.compactMap { $0 }.first { $0.day == target }
        }

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 10) {
                    Text("365 天年度热力矩阵")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Picker("热力维度", selection: $mode) {
                        ForEach(MetricMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 152)
                }

                if let inspectedCell {
                    Text("\(inspectedCell.day.formatted(date: .abbreviated, time: .omitted)) · 复习 \(inspectedCell.reviewCount) 次 · 编辑 \(inspectedCell.typedChars.formatted()) 字")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(mode == .reviews ? .green : .indigo)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("累计活跃 \(activeStudyDays) 天 · 当前连续 \(streakDays) 天 · 历史最长 \(longestStreakDays) 天")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(" ").font(.system(size: 9))
                    ForEach(0..<7, id: \.self) { rowIdx in
                        let label = switch rowIdx {
                        case 0: "一"
                        case 2: "三"
                        case 4: "五"
                        default: ""
                        }
                        Text(label)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .frame(height: 11)
                    }
                }

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 3) {
                                ForEach(Array(cols.enumerated()), id: \.offset) { colIdx, col in
                                    ZStack(alignment: .leading) {
                                        Color.clear.frame(width: 11, height: 12)
                                        if let mTitle = monthHeader(for: col, index: colIdx, allCols: cols) {
                                            Text(mTitle)
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .fixedSize()
                                        }
                                    }
                                }
                            }

                            let cellSide: CGFloat = 11
                            let cellGap: CGFloat = 3
                            let stride: CGFloat = cellSide + cellGap
                            let gridWidth = max(cellSide, CGFloat(cols.count) * stride - cellGap)
                            let gridHeight = CGFloat(7) * stride - cellGap

                            Canvas { ctx, _ in
                                for (colIdx, col) in cols.enumerated() {
                                    let x = CGFloat(colIdx) * stride
                                    for rowIdx in 0..<7 {
                                        guard let cell = col[rowIdx] else { continue }
                                        let y = CGFloat(rowIdx) * stride
                                        let rect = CGRect(x: x, y: y, width: cellSide, height: cellSide)
                                        let path = Path(roundedRect: rect, cornerRadius: 2.6)
                                        ctx.fill(path, with: .color(cellColor(level: level(for: cell))))
                                        if selectedDay == cell.day {
                                            ctx.stroke(path, with: .color(Color.primary), lineWidth: 1.2)
                                        }
                                    }
                                }
                            }
                            .frame(width: gridWidth, height: gridHeight)
                            .contentShape(Rectangle())
                            .gesture(
                                SpatialTapGesture()
                                    .onEnded { value in
                                        let colIdx = Int(floor(value.location.x / stride))
                                        let rowIdx = Int(floor(value.location.y / stride))
                                        guard colIdx >= 0, colIdx < cols.count, rowIdx >= 0, rowIdx < 7,
                                              let cell = cols[colIdx][rowIdx] else { return }
                                        if selectedDay == cell.day {
                                            selectedDay = nil
                                        } else {
                                            selectedDay = cell.day
                                        }
                                    }
                            )
                            .id("heatmap-end")
                        }
                        .padding(.vertical, 2)
                    }
                    .onAppear {
                        if !cols.isEmpty {
                            proxy.scrollTo("heatmap-end", anchor: .trailing)
                        }
                    }
                }
            }

            HStack(spacing: 5) {
                Text("点击方格可查看单日详情")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("少").font(.caption2).foregroundStyle(.secondary)
                ForEach(0...4, id: \.self) { lv in
                    RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                        .fill(cellColor(level: lv))
                        .frame(width: 10, height: 10)
                }
                Text("多").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.6)
        )
    }
}

// MARK: - Per-Document Mastery Progress Leaderboard ("各导图知识库掌握度榜")

private struct DocumentMasteryLeaderboardCard: View {
    let items: [DocumentMasteryStat]
    let onOpenMap: (RowID) -> Void
    let onReviewMap: (RowID) -> Void

    var body: some View {
        ChartCard(title: "各导图知识库掌握度榜", subtitle: "按薄弱难点与制卡规模排序") {
            VStack(spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        legendDot("已稳固/熟悉", .green)
                        legendDot("学习中", .blue)
                        legendDot("薄弱难点", .red)
                        legendDot("未学新卡", Color.secondary.opacity(0.35))
                    }
                }

                ForEach(items.prefix(10)) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Button {
                                onOpenMap(item.documentID)
                            } label: {
                                Text(item.title.isEmpty ? "未命名导图" : item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)

                            Spacer(minLength: 6)

                            if item.totalCards > 0 {
                                Button {
                                    onReviewMap(item.documentID)
                                } label: {
                                    Label(item.weakCards > 0 ? "突击(\(item.weakCards))" : "复习", systemImage: "bolt.fill")
                                        .font(.caption2.weight(.semibold))
                                }
                                .nativeGlassButton()
                                .controlSize(.mini)
                            } else {
                                Button {
                                    onOpenMap(item.documentID)
                                } label: {
                                    Text("去制卡")
                                        .font(.caption2.weight(.medium))
                                }
                                .nativeGlassButton()
                                .controlSize(.mini)
                            }
                        }

                        HStack(spacing: 8) {
                            Text("\(item.totalNodes) 节点 · \(item.totalCards) 卡")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            if item.totalCards > 0 {
                                Text("掌握 \(item.masteryRatio.formatted(.percent.precision(.fractionLength(0))))")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.green)
                            }
                            Spacer()
                        }

                        GeometryReader { geo in
                            let w = max(geo.size.width, 1)
                            let total = CGFloat(max(item.totalCards, 1))
                            HStack(spacing: 0) {
                                if item.totalCards == 0 {
                                    Rectangle().fill(Color.primary.opacity(0.06))
                                } else {
                                    Rectangle()
                                        .fill(Color.green)
                                        .frame(width: w * CGFloat(item.masteredCards) / total)
                                    Rectangle()
                                        .fill(Color.blue)
                                        .frame(width: w * CGFloat(item.learningCards) / total)
                                    Rectangle()
                                        .fill(Color.red)
                                        .frame(width: w * CGFloat(item.weakCards) / total)
                                    Rectangle()
                                        .fill(Color.secondary.opacity(0.28))
                                        .frame(width: w * CGFloat(item.newCards) / total)
                                }
                            }
                            .clipShape(Capsule())
                        }
                        .frame(height: 8)
                    }
                    if item.id != items.prefix(10).last?.id {
                        Divider()
                    }
                }
            }
        }
    }

    private func legendDot(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption2).foregroundStyle(.secondary).fixedSize()
        }
    }
}

// MARK: - Shared Tile & Card Surfaces (Stacked Headers — Never Truncates Titles or Subtitles)

private struct StatTile: View {
    var title: String
    var value: String
    var detail: String
    var systemImage: String
    var tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.88)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.6)
        )
    }
}

private struct ChartCard<Content: View>: View {
    var title: String
    var subtitle: String?
    var highlightSubtitle = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption.weight(highlightSubtitle ? .semibold : .regular))
                        .foregroundStyle(highlightSubtitle ? Color.primary : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(16)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.6)
        )
    }
}

// MARK: - Visualization Cards Filter & Reorder Sheet (Item #10)

private struct StatisticsModulesCustomizeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var orderedModules: [StatisticsModule] = []
    @State private var hiddenSet: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(orderedModules) { module in
                        HStack(spacing: 12) {
                            Image(systemName: module.systemImage)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 24)

                            Text(module.title)
                                .font(.body)

                            Spacer()

                            #if os(macOS)
                            HStack(spacing: 2) {
                                Button {
                                    moveModule(module, offset: -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.caption.weight(.bold))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .disabled(orderedModules.first == module)

                                Button {
                                    moveModule(module, offset: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.bold))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .disabled(orderedModules.last == module)
                            }
                            .foregroundStyle(.secondary)
                            #endif

                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { !hiddenSet.contains(module.rawValue) },
                                    set: { isVisible in
                                        if isVisible {
                                            hiddenSet.remove(module.rawValue)
                                        } else {
                                            hiddenSet.insert(module.rawValue)
                                        }
                                        persist()
                                    }
                                )
                            )
                            .labelsHidden()
                            .tint(Theme.monoToggleTint(colorScheme))
                        }
                    }
                    .onMove { from, to in
                        orderedModules.move(fromOffsets: from, toOffset: to)
                        persist()
                    }
                } header: {
                    Text("勾选要显示的可视化卡片，按住右侧拖柄可自由调整顺序")
                }

                Section {
                    Button("显示全部并恢复默认排序") {
                        withAnimation(.snappy(duration: 0.2)) {
                            orderedModules = StatisticsModule.allCases
                            hiddenSet.removeAll()
                            persist()
                        }
                    }
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
            .navigationTitle("筛选与排序")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        persist()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                orderedModules = StatisticsModule.resolvedOrder(from: app.preferences.statisticsSectionOrder)
                hiddenSet = app.preferences.hiddenStatisticsSections
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 500, idealHeight: 580)
        #endif
    }

    private func moveModule(_ module: StatisticsModule, offset: Int) {
        guard let idx = orderedModules.firstIndex(of: module) else { return }
        let target = idx + offset
        guard orderedModules.indices.contains(target) else { return }
        withAnimation(.snappy(duration: 0.18)) {
            orderedModules.swapAt(idx, target)
            persist()
        }
    }

    private func persist() {
        app.preferences.statisticsSectionOrder = orderedModules.map(\.rawValue)
        app.preferences.hiddenStatisticsSections = hiddenSet
    }
}
