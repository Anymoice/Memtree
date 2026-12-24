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
        try database.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT rating, elapsed_days, scheduled_days
                FROM review_logs
                ORDER BY reviewed_at DESC
                LIMIT 2000
                """)
            let total = rows.count
            guard total >= 20 else {
                return FSRSOptimizationSummary(
                    totalLogs: total,
                    observedRetention: 0.90,
                    suggestedRetention: 0.90,
                    suggestedWeights: .default,
                    insight: "当前复习样本（\(total) 条）较少，建议累积满 20 次以上复习后再拟合个人专属记忆曲线。"
                )
            }

            var passed = 0
            var easyCount = 0
            var hardCount = 0
            for r in rows {
                let rating: Int = r["rating"] ?? 3
                if rating >= 2 { passed += 1 }
                if rating == 4 { easyCount += 1 }
                if rating <= 2 { hardCount += 1 }
            }

            let retention = Double(passed) / Double(total)
            let easyRatio = Double(easyCount) / Double(total)
            let hardRatio = Double(hardCount) / Double(total)

            // Scale initial stability gently according to observed mastery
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
        let items: [(String, String)] = (try? db.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT n.content, n.note
                FROM cards c
                JOIN outline_nodes n ON n.id = c.node_id
                WHERE c.suspended = 0
                ORDER BY c.due ASC
                LIMIT 60
                """)
            return rows.map { row in
                let front: String = row["content"] ?? ""
                let back: String = row["note"] ?? ""
                return (InlineRichText.plainDisplayText(front), InlineRichText.plainDisplayText(back))
            }
        }) ?? []
        player.cards = items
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
        let dueDates: [Date] = (try? db.reader.read { db in
            try Date.fetchAll(db, sql: """
                SELECT due FROM cards
                WHERE suspended = 0 AND state >= 2 AND due >= ? AND due < ?
                """, arguments: [startToday, startToday.addingTimeInterval(30 * 86_400)])
        }) ?? []
        for d in dueDates {
            let idx = max(0, min(29, Int(d.timeIntervalSince(startToday) / 86_400)))
            buckets[idx] += 1
        }
        dailyCounts = buckets.enumerated().map { ($0.offset, $0.element) }
    }

    private func runLoadBalancer() {
        guard let db = app.database else { return }
        let startToday = Calendar.current.startOfDay(for: .now)
        let avg = max(8, dailyCounts.reduce(0) { $0 + $1.count } / max(1, dailyCounts.count))
        let threshold = Int(Double(avg) * 1.45)
        var shifted = 0

        try? db.writer.write { db in
            for day in 1..<28 {
                guard dailyCounts[day].count > threshold else { continue }
                let excess = dailyCounts[day].count - avg
                let dayStart = startToday.addingTimeInterval(Double(day) * 86_400)
                let dayEnd = dayStart.addingTimeInterval(86_400)
                let ids = try RowID.fetchAll(db, sql: """
                    SELECT id FROM cards
                    WHERE suspended = 0 AND state >= 2 AND due >= ? AND due < ?
                    LIMIT ?
                    """, arguments: [dayStart, dayEnd, max(1, excess / 2)])
                for (i, cid) in ids.enumerated() {
                    let deltaDays: Double = (i % 2 == 0) ? 1 : -1
                    let newDue = dayStart.addingTimeInterval(deltaDays * 86_400 + 3600 * 9)
                    try db.execute(sql: "UPDATE cards SET due = ?, updated_at = ? WHERE id = ?", arguments: [newDue, Date.now, cid])
                    shifted += 1
                }
            }
        }
        reloadForecast()
        balancedMessage = shifted > 0 ? "已平滑分散 \(shifted) 张高峰日到期卡片！" : "当前未来 30 天负荷已非常均衡，无需调整。"
    }
}
