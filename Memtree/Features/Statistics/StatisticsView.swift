import Charts
import MindAnkiCore
import SwiftUI

/// 学习统计: overview numbers (including paste-filtered edited characters),
/// daily reviews & retention, daily edited character chart, 30-day forecast, and card states.
struct StatisticsView: View {
    @Environment(AppModel.self) private var app
    @State private var range = 30
    @State private var documentID: RowID?
    @State private var overview = CollectionStats()
    @State private var daily: [DailyReviewStat] = []
    @State private var dailyWriting: [DailyWritingStat] = []
    @State private var forecast: [ForecastStat] = []

    private let columns = [GridItem(.adaptive(minimum: 155), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LazyVGrid(columns: columns, spacing: 12) {
                    StatTile(
                        title: "今日复习",
                        value: "\(overview.todayReviews)",
                        detail: overview.todayReviews > 0 ? "正确率 \(overview.todayRetention.formatted(.percent.precision(.fractionLength(0))))" : "还没开始",
                        systemImage: "checkmark.circle",
                        tint: .green
                    )
                    StatTile(
                        title: "编辑文字",
                        value: "\(overview.todayTypedChars.formatted()) 字",
                        detail: "累计 \(overview.totalTypedChars.formatted()) 字（不含大段粘贴）",
                        systemImage: "character.cursor.ibeam",
                        tint: .indigo
                    )
                    StatTile(
                        title: "连续学习",
                        value: "\(overview.streakDays) 天",
                        detail: "累计 \(overview.totalReviews) 次复习",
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
                }

                ChartCard(
                    title: "每日编辑文字",
                    subtitle: "最近 \(range) 天 · 合计 \(dailyWriting.reduce(0) { $0 + $1.typedChars }.formatted()) 字（已排除粘贴）"
                ) {
                    Chart(dailyWriting) { stat in
                        BarMark(
                            x: .value("日期", stat.day, unit: .day),
                            y: .value("编辑字数", stat.typedChars)
                        )
                        .foregroundStyle(Color.indigo.gradient)
                        .cornerRadius(4)
                    }
                    .frame(height: 165)
                    .overlay {
                        if dailyWriting.allSatisfy({ $0.typedChars == 0 }) {
                            Text("暂无手打编辑字数记录（大段粘贴与导入不计入）")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ChartCard(title: "每日复习", subtitle: "最近 \(range) 天") {
                    Chart(daily) { stat in
                        BarMark(x: .value("日期", stat.day, unit: .day), y: .value("复习", stat.count - stat.newCards))
                            .foregroundStyle(by: .value("类型", "复习"))
                        BarMark(x: .value("日期", stat.day, unit: .day), y: .value("新卡", stat.newCards))
                            .foregroundStyle(by: .value("类型", "新卡"))
                    }
                    .chartForegroundStyleScale(["复习": Color.green, "新卡": Color.blue])
                    .frame(height: 180)
                }

                ChartCard(title: "正确率", subtitle: "非「重来」评分占比") {
                    Chart(daily.filter { $0.count > 0 }) { stat in
                        LineMark(x: .value("日期", stat.day, unit: .day), y: .value("正确率", stat.retention))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("日期", stat.day, unit: .day), y: .value("正确率", stat.retention))
                            .symbolSize(20)
                    }
                    .chartYScale(domain: 0...1)
                    .chartYAxis { AxisMarks(format: Decimal.FormatStyle.Percent.percent.precision(.fractionLength(0)), values: [0, 0.5, 0.8, 1]) }
                    .foregroundStyle(.orange)
                    .frame(height: 160)
                    .overlay { if daily.allSatisfy({ $0.count == 0 }) { Text("暂无复习记录").foregroundStyle(.secondary) } }
                }

                ChartCard(title: "未来 30 天到期预测", subtitle: "合计 \(forecast.reduce(0) { $0 + $1.count }) 张") {
                    Chart(forecast) { stat in
                        BarMark(x: .value("天数", stat.dayOffset), y: .value("到期", stat.count))
                            .foregroundStyle(stat.dayOffset == 0 ? Color.red : Color.blue)
                    }
                    .chartXAxis { AxisMarks(values: [0, 7, 14, 21, 29]) { v in
                        AxisGridLine()
                        AxisValueLabel { if let d = v.as(Int.self) { Text(d == 0 ? "今天" : "+\(d)d") } }
                    } }
                    .frame(height: 160)
                }

                ChartCard(title: "卡片状态分布", subtitle: nil) {
                    HStack(spacing: 24) {
                        Chart(stateSlices, id: \.label) { slice in
                            SectorMark(angle: .value("数量", slice.count), innerRadius: .ratio(0.62), angularInset: 1.5)
                                .foregroundStyle(slice.color)
                                .cornerRadius(3)
                        }
                        .frame(width: 140, height: 140)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(stateSlices, id: \.label) { slice in
                                HStack {
                                    Circle().fill(slice.color).frame(width: 9, height: 9)
                                    Text(slice.label)
                                    Spacer()
                                    Text("\(slice.count)").monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: 220)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 82) }
        #endif
        .background(Theme.groupedBackground)
        .navigationTitle("学习统计")
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                GlassToolbarCapsule {
                    rangeFilterMenu(inGlassCapsule: true)
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                rangeFilterMenu(inGlassCapsule: false)
            }
            #endif
        }
        .task(id: Reload(library: app.library, range: range, documentID: documentID)) { load() }
    }

    private func rangeFilterMenu(inGlassCapsule: Bool) -> some View {
        Menu {
            Picker("范围", selection: $range) {
                Text("7 天").tag(7)
                Text("30 天").tag(30)
                Text("90 天").tag(90)
            }
            Picker("文件", selection: $documentID) {
                Text("全部文件").tag(RowID?.none)
                ForEach(app.library.documents) { doc in Text(doc.title).tag(RowID?.some(doc.id!)) }
            }
        } label: {
            if inGlassCapsule {
                GlassToolbarIcon(systemImage: "calendar", weight: .medium, size: 16.5)
            } else {
                Label("范围", systemImage: "calendar")
                    .foregroundStyle(.primary)
            }
        }
        .tint(.primary)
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
            forecast = try app.statistics.forecast(days: 30)
        } catch {
            app.show(error)
        }
    }
}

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
            Text(value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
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
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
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
