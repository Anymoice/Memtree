import SwiftUI
import WidgetKit

// MARK: - Shared Snapshot Model (Self-Contained for Lightweight Extension Binary)

private struct WidgetTodoItem: Codable, Identifiable {
    let id: UUID
    let title: String
    let isCompleted: Bool
}

private struct WidgetSnapshotData: Codable {
    var dueCardCount: Int = 0
    var newCardCount: Int = 0
    var streakDays: Int = 0
    var totalCheckInDays: Int = 0
    var levelNumber: Int = 1
    var levelTitle: String = "厦大蓝"
    var levelHexColor: UInt32 = 0x1E6FB8
    var countdownTitle: String? = nil
    var countdownDaysLeft: Int? = nil
    var todos: [WidgetTodoItem] = []
    var updatedAt: Date = .now

    static func load() -> WidgetSnapshotData {
        let appGroupID = "group.com.anymoice.memtree"
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            let url = dir.appendingPathComponent("widget-snapshot.json")
            if let data = try? Data(contentsOf: url),
               let decoded = try? decoder.decode(WidgetSnapshotData.self, from: data) {
                return decoded
            }
        }
        if let defaults = UserDefaults(suiteName: appGroupID),
           let data = defaults.data(forKey: "memtree.shared.widgetSnapshot"),
           let decoded = try? decoder.decode(WidgetSnapshotData.self, from: data) {
            return decoded
        }
        return WidgetSnapshotData()
    }
}

private extension Color {
    init(widgetHex: UInt32) {
        let r = Double((widgetHex >> 16) & 0xFF) / 255.0
        let g = Double((widgetHex >> 8) & 0xFF) / 255.0
        let b = Double(widgetHex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Timeline Provider

private struct MemtreeWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshotData
}

private struct MemtreeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MemtreeWidgetEntry {
        MemtreeWidgetEntry(
            date: .now,
            snapshot: WidgetSnapshotData(
                dueCardCount: 18,
                newCardCount: 12,
                streakDays: 21,
                totalCheckInDays: 68,
                levelNumber: 6,
                levelTitle: "浙大蓝",
                levelHexColor: 0x003F88,
                countdownTitle: "期末考试",
                countdownDaysLeft: 24,
                todos: [
                    WidgetTodoItem(id: UUID(), title: "复习第三章思维导图", isCompleted: false),
                    WidgetTodoItem(id: UUID(), title: "完成今日 20 张闪卡", isCompleted: true),
                ]
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MemtreeWidgetEntry) -> Void) {
        completion(MemtreeWidgetEntry(date: .now, snapshot: WidgetSnapshotData.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MemtreeWidgetEntry>) -> Void) {
        let entry = MemtreeWidgetEntry(date: .now, snapshot: WidgetSnapshotData.load())
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

// MARK: - Widget Views

private struct MemtreeStudyWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MemtreeWidgetEntry

    private var snap: WidgetSnapshotData { entry.snapshot }
    private var levelColor: Color { Color(widgetHex: snap.levelHexColor) }
    private var totalToday: Int { snap.dueCardCount + snap.newCardCount }

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        #if os(iOS)
        case .accessoryRectangular:
            lockScreenView
        #endif
        default:
            smallView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Memtree", systemImage: "brain.head.profile")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Lv.\(snap.levelNumber)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(levelColor, in: Capsule())
            }

            Spacer(minLength: 2)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(totalToday)")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text("今日待复习 \(snap.dueCardCount) · 新卡 \(snap.newCardCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                Label("\(snap.streakDays)天", systemImage: "flame.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                if let title = snap.countdownTitle, let days = snap.countdownDaysLeft {
                    Spacer(minLength: 2)
                    Text("\(title) \(days)天")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "memtree://review"))
    }

    private var mediumView: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Lv.\(snap.levelNumber) \(snap.levelTitle)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(levelColor, in: Capsule())
                    Label("连签 \(snap.streakDays)天", systemImage: "flame.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }

                Spacer(minLength: 2)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(totalToday)")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("张待学")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                if let title = snap.countdownTitle, let days = snap.countdownDaysLeft {
                    Text("距「\(title)」还有 \(days) 天")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("复习 \(snap.dueCardCount) · 新卡 \(snap.newCardCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("今日待办")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                if snap.todos.isEmpty {
                    Text("暂无待办，专注复习吧")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(snap.todos.prefix(3)) { todo in
                        HStack(spacing: 5) {
                            Image(systemName: todo.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.caption2)
                                .foregroundStyle(todo.isCompleted ? Color.green : Color.secondary)
                            Text(todo.title)
                                .font(.caption2)
                                .strikethrough(todo.isCompleted)
                                .foregroundStyle(todo.isCompleted ? .secondary : .primary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "memtree://review"))
    }

    #if os(iOS)
    private var lockScreenView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "brain.head.profile")
                Text("Memtree · 待学 \(totalToday)")
                    .font(.caption.weight(.bold))
            }
            if let title = snap.countdownTitle, let days = snap.countdownDaysLeft {
                Text("\(title) 倒计时 \(days) 天 · 连签 \(snap.streakDays) 天")
                    .font(.caption2)
                    .lineLimit(1)
            } else {
                Text("复习 \(snap.dueCardCount) · 新卡 \(snap.newCardCount) · 连签 \(snap.streakDays) 天")
                    .font(.caption2)
                    .lineLimit(1)
            }
        }
        .containerBackground(.clear, for: .widget)
        .widgetURL(URL(string: "memtree://review"))
    }
    #endif
}

// MARK: - Widget Bundle Entrypoint

struct MemtreeStudyWidget: Widget {
    let kind = "com.anymoice.memtree.studywidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MemtreeWidgetProvider()) { entry in
            MemtreeStudyWidgetView(entry: entry)
        }
        .configurationDisplayName("Memtree 学习概览")
        .description("实时查看今日待复习卡片、连续签到等级、倒计时与今日待办。")
        .supportedFamilies(supportedFamilies)
    }

    private var supportedFamilies: [WidgetFamily] {
        #if os(iOS)
        return [.systemSmall, .systemMedium, .accessoryRectangular]
        #else
        return [.systemSmall, .systemMedium]
        #endif
    }
}

@main
struct MemtreeWidgetBundle: WidgetBundle {
    var body: some Widget {
        MemtreeStudyWidget()
    }
}
