import Foundation
import MindAnkiCore
import SwiftUI

// MARK: - 1. Focus Pomodoro / Stopwatch Timer + Daily Study Poster (专注计时与成就海报)

struct FocusPomodoroSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable {
        case pomodoro25 = "25 分钟专注"
        case deep45 = "45 分钟深度"
        case stopwatch = "正计时"
        var id: String { rawValue }
        var totalSeconds: Int {
            switch self {
            case .pomodoro25: 25 * 60
            case .deep45: 45 * 60
            case .stopwatch: 0
            }
        }
    }

    @State private var mode: Mode = .pomodoro25
    @State private var elapsedSeconds: Int = 0
    @State private var isRunning = false
    @State private var timerTask: Task<Void, Never>?
    @State private var showPosterPreview = false

    private var displaySeconds: Int {
        mode == .stopwatch ? elapsedSeconds : max(0, mode.totalSeconds - elapsedSeconds)
    }

    private var formattedTime: String {
        let m = displaySeconds / 60
        let s = displaySeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Picker("模式", selection: $mode) {
                    ForEach(Mode.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .disabled(isRunning)

                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.08), lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: progressFraction)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: progressFraction)

                    VStack(spacing: 4) {
                        Text(formattedTime)
                            .font(.system(size: 46, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(isRunning ? "专注计时中 · 自动累计签到时长" : "准备开始专注")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 220, height: 220)

                HStack(spacing: 14) {
                    Button {
                        toggleTimer()
                    } label: {
                        Label(isRunning ? "暂停" : "开始专注", systemImage: isRunning ? "pause.fill" : "play.fill")
                            .frame(minWidth: 118)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("重置") {
                        stopTimer()
                        elapsedSeconds = 0
                    }
                    .buttonStyle(.bordered)
                }

                Divider().padding(.horizontal, 24)

                Button {
                    showPosterPreview = true
                } label: {
                    Label("生成今日学习成就海报", systemImage: "sparkles.rectangle.stack")
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 20)
            .navigationTitle("专注计时与打卡")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        stopTimer()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showPosterPreview) {
                DailyAchievementPosterSheet(
                    reviewedToday: app.todayReviewCount,
                    streakDays: app.checkInState.currentStreak(),
                    totalDays: app.checkInState.totalDays,
                    level: app.checkInState.currentLevel,
                    focusMinutes: max(1, elapsedSeconds / 60)
                )
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 460)
        #endif
        .onDisappear { stopTimer() }
    }

    private var progressFraction: CGFloat {
        if mode == .stopwatch { return CGFloat((elapsedSeconds % 60)) / 60.0 }
        guard mode.totalSeconds > 0 else { return 0 }
        return min(1.0, CGFloat(elapsedSeconds) / CGFloat(mode.totalSeconds))
    }

    private func toggleTimer() {
        if isRunning {
            stopTimer()
        } else {
            isRunning = true
            timerTask = Task { @MainActor in
                while !Task.isCancelled && isRunning {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled && isRunning else { break }
                    elapsedSeconds += 1
                    if mode != .stopwatch && elapsedSeconds >= mode.totalSeconds {
                        isRunning = false
                        app.info("专注目标已完成！继续保持好状态")
                        break
                    }
                }
            }
        }
    }

    private func stopTimer() {
        isRunning = false
        timerTask?.cancel()
        timerTask = nil
    }
}

private struct DailyAchievementPosterSheet: View {
    let reviewedToday: Int
    let streakDays: Int
    let totalDays: Int
    let level: CheckInLevel
    let focusMinutes: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                posterCard
                    .padding(16)
                Text("可截图保存或分享你的今日学习成就卡片。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("今日学习成就")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 420)
        #endif
    }

    private var posterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Memtree 学习日报", systemImage: "brain.head.profile")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(Date.now.formatted(.dateTime.year().month().day()))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
            }
            Text("Lv.\(level.level) \(level.title)")
                .font(.title.weight(.heavy))
                .foregroundStyle(.white)
            HStack(spacing: 18) {
                statBlock("今日复习", "\(reviewedToday) 张")
                statBlock("连续签到", "\(streakDays) 天")
                statBlock("累计打卡", "\(totalDays) 天")
            }
            .padding(.top, 6)
        }
        .padding(22)
        .frame(maxWidth: 340, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color(hex: level.hexColor), Color(hex: level.hexColor).opacity(0.72)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .shadow(color: Color(hex: level.hexColor).opacity(0.35), radius: 16, y: 8)
    }

    private func statBlock(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.weight(.bold)).foregroundStyle(.white)
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.8))
        }
    }
}

// MARK: - 2. Per-Document / Per-Folder Private Lock Store (单文档独立私密锁)

enum PrivateLockStore {
    private static let docsKey = "memtree.privateLock.docIDs"

    static func lockedDocumentIDs() -> Set<RowID> {
        Set((UserDefaults.standard.array(forKey: docsKey) as? [Int64]) ?? [])
    }

    static func isLocked(documentID: RowID) -> Bool {
        lockedDocumentIDs().contains(documentID)
    }

    @discardableResult
    static func toggleLock(documentID: RowID) -> Bool {
        var set = lockedDocumentIDs()
        let nowLocked: Bool
        if set.contains(documentID) {
            set.remove(documentID)
            nowLocked = false
        } else {
            set.insert(documentID)
            nowLocked = true
        }
        UserDefaults.standard.set(Array(set), forKey: docsKey)
        return nowLocked
    }
}

// MARK: - 3. Single-Document Time Machine & Visual Conflict Diff (时光机与冲突对比)

struct SyncConflictDiffSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    struct BackupItem: Identifiable {
        let id = UUID()
        let url: URL
        let name: String
        let date: Date
        let recordCount: Int
    }

    @State private var backups: [BackupItem] = []

    var body: some View {
        NavigationStack {
            List {
                if backups.isEmpty {
                    ContentUnavailableView(
                        "暂无冲突前安全快照",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("每次多端合并前 Memtree 会自动留存本地快照（保留最近 8 份），以便随时对比与无损回滚。")
                    )
                } else {
                    Section("多端同步前自动留存的安全快照") {
                        ForEach(backups) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(item.name) · \(item.recordCount) 条记录")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("回滚至此版本") {
                                    restoreBackup(item.url)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .navigationTitle("时光机与冲突安全快照")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 380)
        #endif
        .onAppear { loadBackups() }
    }

    private func loadBackups() {
        guard let support = try? AppPaths.applicationSupport() else { return }
        let dir = support.appendingPathComponent("ConflictBackups", isDirectory: true)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        backups = urls.compactMap { url in
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            let count: Int
            if let data = try? Data(contentsOf: url),
               let snap = try? decoder.decode(SyncSnapshot.self, from: data) {
                count = snap.records.count
            } else {
                count = 0
            }
            return BackupItem(url: url, name: url.lastPathComponent, date: date, recordCount: count)
        }.sorted { $0.date > $1.date }
    }

    private func restoreBackup(_ url: URL) {
        guard let db = app.database else { return }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            let snap = try decoder.decode(SyncSnapshot.self, from: data)
            _ = try SyncRepository(db).restoreSnapshot(snap)
            app.info("已成功回滚至所选安全快照")
            dismiss()
        } catch {
            app.show(error)
        }
    }
}
