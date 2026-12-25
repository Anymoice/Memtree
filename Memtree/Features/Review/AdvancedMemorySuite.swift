import AVFoundation
import Foundation
import MindAnkiCore
import SwiftUI

// MARK: - 1. Local FSRS-5 Personal Parameter Optimizer

struct FSRSOptimizationSummary: Sendable {
    var totalLogs: Int
    var observedRetention: Double
    var suggestedRetention: Double
    var suggestedWeights: FSRSParameters
    var insight: String
}

enum FSRSLocalOptimizer {
    /// Analyzes local `review_logs` to fit personalized FSRS-5 retention and initial-stability multipliers.
    static func analyze(database: AppDatabase) throws -> FSRSOptimizationSummary {
        let logSummary = try ReviewAnalyticsSupport.recentRatingSummary(database: database, limit: 2000)
        let total = logSummary.total
        guard total >= 20 else {
            return FSRSOptimizationSummary(
                totalLogs: total,
                observedRetention: 0.90,
                suggestedRetention: 0.90,
                suggestedWeights: .default,
                insight: "当前复习样本（\(total) 条）较少，建议累积满 20 次以上复习后再拟合个人专属记忆曲线。"
            )
        }

        let retention = Double(logSummary.passed) / Double(total)
        let easyRatio = Double(logSummary.easy) / Double(total)
        let hardRatio = Double(logSummary.hard) / Double(total)

        let stabilityScale = min(max(1.0 + (easyRatio - hardRatio) * 0.35, 0.72), 1.35)
        var weights = FSRSParameters.default.weights
        if weights.count >= 4 {
            for i in 0..<4 {
                weights[i] = max(0.1, weights[i] * stabilityScale)
            }
        }
        let targetRetention = min(max(round((retention * 0.5 + 0.45) * 100) / 100.0, 0.82), 0.95)
        let fitted = (try? FSRSParameters(weights: weights, desiredRetention: targetRetention)) ?? .default
        let pct = Int((retention * 100).rounded())
        let insight = "基于你最近 \(total) 次真实复习（实际保持率 \(pct)%），已微调初始稳定性系数 ×\(String(format: "%.2f", stabilityScale))，建议目标保持率 \(Int(targetRetention * 100))%。"
        return FSRSOptimizationSummary(
            totalLogs: total,
            observedRetention: retention,
            suggestedRetention: targetRetention,
            suggestedWeights: fitted,
            insight: insight
        )
    }
}

struct FSRSOptimizerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var summary: FSRSOptimizationSummary?

    var body: some View {
        NavigationStack {
            Form {
                if let s = summary {
                    Section("本地记忆曲线拟合分析") {
                        LabeledContent("有效复习样本", value: "\(s.totalLogs) 次")
                        LabeledContent("历史真实保持率", value: "\(Int((s.observedRetention * 100).rounded()))%")
                        LabeledContent("建议目标保持率", value: "\(Int((s.suggestedRetention * 100).rounded()))%")
                    }
                    Section("拟合结论") {
                        Text(s.insight)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        Button("应用我的专属 FSRS-5 参数") {
                            if let db = app.database {
                                try? SettingsRepository(db).set(s.suggestedWeights, for: .fsrsParameters)
                                app.info("已应用个人专属 FSRS-5 记忆参数")
                                dismiss()
                            }
                        }
                        .disabled(s.totalLogs < 20)
                        Button("恢复官方默认 FSRS-5 参数", role: .destructive) {
                            if let db = app.database {
                                try? SettingsRepository(db).set(FSRSParameters.default, for: .fsrsParameters)
                                app.info("已恢复默认 FSRS-5 参数")
                                dismiss()
                            }
                        }
                    }
                } else {
                    ProgressView("正在分析历史复习曲线…")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("FSRS-5 个人曲线拟合")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 360)
        #endif
        .task {
            if let db = app.database {
                summary = try? FSRSLocalOptimizer.analyze(database: db)
            }
        }
    }
}

// MARK: - 2. Hands-Free Audio Review Player (听觉磨耳朵模式)

@MainActor
@Observable
final class HandsFreeAudioReviewController: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    var cards: [(prompt: String, answer: String)] = []
    var currentIndex: Int = 0
    var isPlaying: Bool = false
    var showingAnswer: Bool = false
    var pauseSeconds: Double = 4.0
    var speechRate: Float = 0.50
    private var loopTask: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func start(cards: [(prompt: String, answer: String)]) {
        self.cards = cards
        self.currentIndex = 0
        guard !cards.isEmpty else { return }
        isPlaying = true
        runLoop()
    }

    func togglePlayPause() {
        if isPlaying {
            stop()
        } else if !cards.isEmpty {
            isPlaying = true
            runLoop()
        }
    }

    func skipNext() {
        guard !cards.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        currentIndex = (currentIndex + 1) % cards.count
        if isPlaying { runLoop() }
    }

    func stop() {
        isPlaying = false
        loopTask?.cancel()
        loopTask = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func runLoop() {
        loopTask?.cancel()
        loopTask = Task { @MainActor [weak self] in
            while let self, self.isPlaying, !self.cards.isEmpty, !Task.isCancelled {
                let item = self.cards[self.currentIndex]
                self.showingAnswer = false
                self.speak(item.prompt)
                try? await Task.sleep(for: .seconds(max(1.5, Double(item.prompt.count) * 0.14 + self.pauseSeconds)))
                guard self.isPlaying, !Task.isCancelled else { break }

                self.showingAnswer = true
                if !item.answer.isEmpty {
                    self.speak(item.answer)
                    try? await Task.sleep(for: .seconds(max(2.0, Double(item.answer.count) * 0.14 + 1.5)))
                }
                guard self.isPlaying, !Task.isCancelled else { break }
                self.currentIndex = (self.currentIndex + 1) % self.cards.count
            }
        }
    }

    private func speak(_ text: String) {
        let clean = InlineRichText.plainDisplayText(ClozeRenderer.plainText(text))
        guard !clean.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: clean)
        u.rate = speechRate
        let hasCJK = clean.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        u.voice = AVSpeechSynthesisVoice(language: hasCJK ? "zh-CN" : "en-US")
        synthesizer.speak(u)
    }
}

struct HandsFreeAudioReviewSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var player = HandsFreeAudioReviewController()

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if player.cards.isEmpty {
                    ContentUnavailableView("暂无可朗读的闪卡", systemImage: "headphones", description: Text("先在导图或牌组中创建闪卡后再开启磨耳朵模式。"))
                } else {
                    let cur = player.cards[min(player.currentIndex, player.cards.count - 1)]
                    Text("第 \(player.currentIndex + 1) / \(player.cards.count) 张")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    VStack(spacing: 14) {
                        Text(cur.prompt)
                            .font(.title3.weight(.bold))
                            .multilineTextAlignment(.center)
                        if player.showingAnswer {
                            Divider()
                            Text(cur.answer.isEmpty ? "（无背面解析）" : cur.answer)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .transition(.opacity)
                        } else {
                            Text("思考中… \(Int(player.pauseSeconds)) 秒后自动播报答案")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 18)

                    VStack(spacing: 10) {
                        HStack {
                            Text("思考停顿：\(Int(player.pauseSeconds)) 秒")
                                .font(.caption)
                            Slider(value: $player.pauseSeconds, in: 2...10, step: 1)
                        }
                        HStack {
                            Text("播报语速")
                                .font(.caption)
                            Slider(value: $player.speechRate, in: 0.35...0.65)
                        }
                    }
                    .padding(.horizontal, 24)

                    HStack(spacing: 24) {
                        Button {
                            player.togglePlayPause()
                        } label: {
                            Label(player.isPlaying ? "暂停" : "开始磨耳朵", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.headline)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            player.skipNext()
                        } label: {
                            Label("下一张", systemImage: "forward.fill")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(.vertical, 16)
            .navigationTitle("听觉磨耳朵复习")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        player.stop()
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
        .onAppear { loadDueCards() }
        .onDisappear { player.stop() }
    }

    private func loadDueCards() {
        guard let db = app.database else { return }
        player.cards = (try? ReviewAnalyticsSupport.audioReviewCards(database: db, limit: 60)) ?? []
    }
}

// MARK: - 3. 30-Day Review Load Forecast & Load Balancer (负荷均衡器)

struct ReviewLoadBalancerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var dailyCounts: [(dayOffset: Int, count: Int)] = []
    @State private var balancedMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                let maxCount = max(1, dailyCounts.map(\.count).max() ?? 1)
                let avg = dailyCounts.isEmpty ? 0 : dailyCounts.reduce(0) { $0 + $1.count } / dailyCounts.count

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("未来 30 天待复习负荷预测")
                            .font(.headline)
                        Spacer()
                        Text("日均约 \(avg) 张 · 峰值 \(maxCount) 张")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(dailyCounts, id: \.dayOffset) { bucket in
                            let ratio = CGFloat(bucket.count) / CGFloat(maxCount)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(bucket.count > max(12, Int(Double(avg) * 1.5)) ? Color.orange : Color.accentColor)
                                .frame(height: max(4, ratio * 120))
                        }
                    }
                    .frame(height: 126, alignment: .bottom)
                }
                .padding(16)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)

                if let msg = balancedMessage {
                    Text(msg)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }

                Button {
                    runLoadBalancer()
                } label: {
                    Label("一键平滑高峰日负荷（±1~2 天微调）", systemImage: "waveform.path.ecg")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 16)

                Text("负荷均衡器会在不影响核心 FSRS 记忆保持率的前提下，把未来单日异常堆积的到期卡片微调分散到邻近清闲日。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)

                Spacer()
            }
            .padding(.top, 16)
            .navigationTitle("30 天负荷预测与均衡")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 360)
        #endif
        .onAppear { reloadForecast() }
    }

    private func reloadForecast() {
        guard let db = app.database else { return }
        let startToday = Calendar.current.startOfDay(for: .now)
        var buckets = Array(repeating: 0, count: 30)
        let dueDates = (try? ReviewAnalyticsSupport.dueDatesNext30Days(database: db, startOfToday: startToday)) ?? []
        for d in dueDates {
            let idx = max(0, min(29, Int(d.timeIntervalSince(startToday) / 86_400)))
            buckets[idx] += 1
        }
        dailyCounts = buckets.enumerated().map { ($0.offset, $0.element) }
    }

    private func runLoadBalancer() {
        guard let db = app.database else { return }
        let startToday = Calendar.current.startOfDay(for: .now)
        let shifted = (try? ReviewAnalyticsSupport.balancePeakReviewDays(
            database: db,
            dailyCounts: dailyCounts.map(\.count),
            startOfToday: startToday
        )) ?? 0
        reloadForecast()
        balancedMessage = shifted > 0 ? "已平滑分散 \(shifted) 张高峰日到期卡片！" : "当前未来 30 天负荷已非常均衡，无需调整。"
    }
}

// MARK: - #11 顽固错题本与多维自定义临时组卷（Filtered / Cram Session）(`v0.21.0`)

struct FilteredCramSessionSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var query = ReviewAnalyticsSupport.FilteredStudyQuery(leechesOnly: true, limit: 40)
    @State private var recordToFSRS = false
    @State private var enableTypeInCheck = false
    @State private var matchedCards: [ReviewAnalyticsSupport.CramCardItem] = []

    // Interactive cram player state
    @State private var isStudying = false
    @State private var currentIndex = 0
    @State private var revealed = false
    @State private var typedAnswer = ""
    @State private var completedCount = 0

    var body: some View {
        NavigationStack {
            Group {
                if isStudying {
                    cramPlayerView
                } else {
                    builderFormView
                }
            }
            .navigationTitle(isStudying ? "专项组卷演练 (\(min(currentIndex + 1, max(1, matchedCards.count)))/\(matchedCards.count))" : "顽固错题与自定义组卷")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isStudying ? "返回筛选" : "关闭") {
                        if isStudying {
                            isStudying = false
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .onAppear { reloadMatches() }
            .onChange(of: query) { _, _ in reloadMatches() }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 540)
        #endif
    }

    private var builderFormView: some View {
        Form {
            Section("筛选维度（多条件叠加）") {
                Toggle("顽固错题（遗忘次数 ≥ 2）", isOn: $query.leechesOnly)
                Toggle("仅收藏卡片（★）", isOn: $query.starredOnly)
                Toggle("记忆薄弱卡（稳定性 < 3 天或曾遗忘）", isOn: $query.weakOnly)

                Picker("旗标颜色", selection: Binding<CardFlag>(
                    get: { query.flagFilter ?? .none },
                    set: { query.flagFilter = ($0 == .none ? nil : $0) }
                )) {
                    Text("不限旗标").tag(CardFlag.none)
                    ForEach(CardFlag.palette, id: \.self) { flag in
                        Text("\(app.preferences.flagName(flag))（\(flag.colorName)）").tag(flag)
                    }
                }

                TextField("按 #标签 或关键词过滤（如 #高频考点）", text: $query.tagKeyword)

                Stepper("最大题量：\(query.limit) 张", value: $query.limit, in: 10...150, step: 10)
            }

            Section("演练模式") {
                Toggle("计入 FSRS 正式调度（关闭则仅考前演练不改排期）", isOn: $recordToFSRS)
                Toggle("开启逐字默写校验", isOn: $enableTypeInCheck)
            }

            Section("命中卡片（共 \(matchedCards.count) 张）") {
                if matchedCards.isEmpty {
                    Text("当前筛选条件下暂无命中卡片，可适当放宽条件。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        currentIndex = 0
                        revealed = false
                        typedAnswer = ""
                        completedCount = 0
                        isStudying = true
                    } label: {
                        HStack {
                            Spacer()
                            Label("开始专项演练（\(matchedCards.count) 张）", systemImage: "play.fill")
                                .font(.headline)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)

                    ForEach(matchedCards.prefix(12)) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.prompt.isEmpty ? "（无题干）" : item.prompt)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                if item.lapses > 0 {
                                    Text("遗忘 \(item.lapses) 次")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.red)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.red.opacity(0.12), in: Capsule())
                                }
                            }
                            Text(item.documentTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var cramPlayerView: some View {
        if currentIndex >= matchedCards.count {
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.green)
                Text("本轮专项组卷演练完成！")
                    .font(.title3.weight(.bold))
                Text("共完成 \(completedCount) 张卡片 · \(recordToFSRS ? "已同步更新 FSRS 排期" : "考前演练模式，未改动原排期")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("返回重新组卷") {
                    isStudying = false
                    reloadMatches()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding()
        } else {
            let item = matchedCards[currentIndex]
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(item.documentTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(recordToFSRS ? "计入 FSRS" : "考前演练")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(recordToFSRS ? Color.blue : Color.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((recordToFSRS ? Color.blue : Color.orange).opacity(0.14), in: Capsule())
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text(item.prompt.isEmpty ? "（无题干）" : item.prompt)
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if revealed {
                            Divider()
                            Text(item.answer.isEmpty ? "（该节点暂无备注答案）" : item.answer)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(16)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                    )

                    if enableTypeInCheck && !revealed {
                        TextField("在此输入默写答案，翻面后自动逐字校验…", text: $typedAnswer, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(2...5)
                    }

                    if enableTypeInCheck && revealed && !typedAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        cramDiffBox(typed: typedAnswer, expected: item.answer)
                    }

                    if !revealed {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) { revealed = true }
                        } label: {
                            Text("显示答案")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        HStack(spacing: 10) {
                            cramGradeButton("困难", rating: .hard, tint: .orange, item: item)
                            cramGradeButton("一般", rating: .good, tint: .blue, item: item)
                            cramGradeButton("简单", rating: .easy, tint: .green, item: item)
                        }
                    }
                }
                .padding(18)
            }
            .background(Theme.groupedBackground)
        }
    }

    private func cramGradeButton(
        _ title: String,
        rating: Rating,
        tint: Color,
        item: ReviewAnalyticsSupport.CramCardItem
    ) -> some View {
        Button {
            if recordToFSRS {
                let scheduler = FSRSScheduler(parameters: app.settings.fsrsParameters())
                _ = try? app.review.grade(cardID: item.cardID, rating: rating, scheduler: scheduler, now: .now)
            }
            completedCount += 1
            revealed = false
            typedAnswer = ""
            currentIndex += 1
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func cramDiffBox(typed: String, expected: String) -> some View {
        let diff = AnswerDiffEngine.compare(typed: typed, expected: expected)
        let pct = Int((diff.accuracy * 100).rounded())
        let accent: Color = pct >= 90 ? .green : (pct >= 60 ? .orange : .red)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("默写校验", systemImage: "character.textbox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
                Text("匹配度 \(pct)%")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(accent)
            }
            diff.segments.reduce(Text("")) { acc, seg in
                switch seg.kind {
                case .matched:
                    return acc + Text(seg.text).foregroundColor(.green).fontWeight(.medium)
                case .missing:
                    return acc + Text(seg.text).foregroundColor(.orange).underline().fontWeight(.semibold)
                case .extra:
                    return acc + Text(seg.text).foregroundColor(.red).strikethrough()
                }
            }
            .font(.callout)
        }
        .padding(12)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent.opacity(0.28), lineWidth: 1))
    }

    private func reloadMatches() {
        guard let db = app.database else { return }
        matchedCards = (try? ReviewAnalyticsSupport.filteredCramCards(database: db, query: query)) ?? []
    }
}

// MARK: - Study Calendar Heatmap & Mastery Breakdown Dashboard (`v0.22.0`)

struct StudyHeatmapAndMasterySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var days: [ReviewAnalyticsSupport.StudyHeatmapDay] = []
    @State private var breakdown = ReviewAnalyticsSupport.MasteryBreakdown()
    @State private var selectedDay: ReviewAnalyticsSupport.StudyHeatmapDay? = nil

    private var totalReviews84d: Int {
        days.reduce(0) { $0 + $1.count }
    }

    private var activeDays84d: Int {
        days.filter { $0.count > 0 }.count
    }

    private var maxDailyCount: Int {
        max(1, days.map(\.count).max() ?? 1)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCardsRow
                    heatmapCard
                    masteryCard
                }
                .padding(18)
            }
            .background(Theme.groupedBackground)
            .navigationTitle("学习热力图与掌握度")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { reload() }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 500)
        #endif
    }

    private var summaryCardsRow: some View {
        HStack(spacing: 10) {
            metricTile(title: "近 12 周复习", value: "\(totalReviews84d)", unit: "次", tint: .green)
            metricTile(title: "活跃学习天数", value: "\(activeDays84d)", unit: "天", tint: .blue)
            metricTile(title: "顽固错题", value: "\(breakdown.leeches)", unit: "张", tint: .red)
        }
    }

    private func metricTile(title: String, value: String, unit: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var heatmapCard: some View {
        let weeks = stride(from: 0, to: days.count, by: 7).map { i in
            Array(days[i..<min(i + 7, days.count)])
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("近 12 周复习热力图", systemImage: "flame.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if let sel = selectedDay {
                    Text("\(sel.dayKey)：\(sel.count) 次复习")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("点击色块查看当日详情")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                        VStack(spacing: 4) {
                            ForEach(week) { day in
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(heatColor(for: day.count))
                                    .frame(width: 15, height: 15)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                            .strokeBorder(
                                                selectedDay?.id == day.id ? Color.primary : Color.clear,
                                                lineWidth: 1.2
                                            )
                                    )
                                    .onTapGesture { selectedDay = day }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 5) {
                Text("少")
                ForEach([0, 1, 2, 3, 4], id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(levelColor(level))
                        .frame(width: 10, height: 10)
                }
                Text("多")
                Spacer()
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var masteryCard: some View {
        let total = max(1, breakdown.total)
        let buckets: [(String, Int, Color)] = [
            ("已熟练", breakdown.mastered, .green),
            ("学习中", breakdown.learning, .blue),
            ("记忆薄弱", breakdown.weak, .orange),
            ("顽固错题", breakdown.leeches, .red),
            ("未学新卡", breakdown.newCards, .secondary.opacity(0.45))
        ]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("全库卡片掌握度分布", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("共 \(breakdown.total) 张")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(buckets, id: \.0) { item in
                        if item.1 > 0 {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(item.2)
                                .frame(width: max(4, geo.size.width * CGFloat(item.1) / CGFloat(total)))
                        }
                    }
                }
            }
            .frame(height: 14)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                ForEach(buckets, id: \.0) { item in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(item.2)
                            .frame(width: 8, height: 8)
                        Text(item.0)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(item.1)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func heatColor(for count: Int) -> Color {
        if count == 0 { return levelColor(0) }
        let ratio = Double(count) / Double(maxDailyCount)
        if ratio < 0.25 { return levelColor(1) }
        if ratio < 0.55 { return levelColor(2) }
        if ratio < 0.80 { return levelColor(3) }
        return levelColor(4)
    }

    private func levelColor(_ level: Int) -> Color {
        switch level {
        case 0: return Color.primary.opacity(0.07)
        case 1: return Color.green.opacity(0.28)
        case 2: return Color.green.opacity(0.52)
        case 3: return Color.green.opacity(0.76)
        default: return Color.green
        }
    }

    private func reload() {
        guard let db = app.database else { return }
        days = (try? ReviewAnalyticsSupport.studyHeatmap(database: db, days: 84)) ?? []
        breakdown = (try? ReviewAnalyticsSupport.masteryBreakdown(database: db)) ?? .init()
    }
}


