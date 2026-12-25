import Foundation

/// User-customizable profile shown on the「我的」tab and synced across devices via `app_settings`.
public struct UserProfile: Codable, Equatable, Sendable {
    public var nickname: String
    public var bio: String
    public var avatarEmoji: String
    public var updatedAt: TimeInterval

    public init(
        nickname: String = "Memtree 学习者",
        bio: String = "用思维导图与间隔重复构建长期记忆",
        avatarEmoji: String = "🌱",
        updatedAt: TimeInterval = 0
    ) {
        self.nickname = nickname
        self.bio = bio
        self.avatarEmoji = avatarEmoji
        self.updatedAt = updatedAt
    }

    public static let presetAvatars: [String] = [
        "🌱", "🌿", "🌳", "🍃", "🦊", "🦉", "🐱", "🐼", "🚀", "📚", "✨", "🎯"
    ]
}

/// 12-level check-in progression reaching Lv.12 (max level) at 356 cumulative check-in days,
/// styled with a fresh 12-step botanical-to-aurora palette.
public struct CheckInLevel: Equatable, Sendable, Identifiable {
    public var id: Int { level }
    public let level: Int
    public let title: String
    public let requiredDays: Int
    public let hexColor: UInt32

    public static let ladder: [CheckInLevel] = [
        CheckInLevel(level: 1, title: "Lv.1", requiredDays: 0, hexColor: 0x5BB5F0),
        CheckInLevel(level: 2, title: "Lv.2", requiredDays: 3, hexColor: 0x38C6D9),
        CheckInLevel(level: 3, title: "Lv.3", requiredDays: 7, hexColor: 0x2EC49A),
        CheckInLevel(level: 4, title: "Lv.4", requiredDays: 15, hexColor: 0x57C96B),
        CheckInLevel(level: 5, title: "Lv.5", requiredDays: 30, hexColor: 0x8CD147),
        CheckInLevel(level: 6, title: "Lv.6", requiredDays: 60, hexColor: 0xF2B830),
        CheckInLevel(level: 7, title: "Lv.7", requiredDays: 100, hexColor: 0xFA9438),
        CheckInLevel(level: 8, title: "Lv.8", requiredDays: 150, hexColor: 0xF77265),
        CheckInLevel(level: 9, title: "Lv.9", requiredDays: 200, hexColor: 0xEE6496),
        CheckInLevel(level: 10, title: "Lv.10", requiredDays: 250, hexColor: 0xC06CF0),
        CheckInLevel(level: 11, title: "Lv.11", requiredDays: 300, hexColor: 0x8A76F5),
        CheckInLevel(level: 12, title: "Lv.12", requiredDays: 356, hexColor: 0x5B6BF5)
    ]

    public static let maxLevelDays = 356

    public static func level(forTotalDays days: Int) -> CheckInLevel {
        let clamped = max(0, days)
        var current = ladder[0]
        for entry in ladder where clamped >= entry.requiredDays {
            current = entry
        }
        return current
    }

    public static func nextLevel(after current: CheckInLevel) -> CheckInLevel? {
        ladder.first { $0.level == current.level + 1 }
    }
}

/// Persisted daily check-in state synced across devices via `app_settings`.
/// Daily qualification: review >= 5 cards OR use the app >= 10 minutes (600 seconds).
public struct CheckInState: Codable, Equatable, Sendable {
    public static let requiredDailyCards = 5
    public static let requiredDailySeconds = 600

    /// Sorted unique local calendar date keys (`YYYY-MM-DD`).
    public var checkedDates: [String]
    /// Local calendar date key (`YYYY-MM-DD`) for `todayUsageSeconds`.
    public var todayDateKey: String
    /// Foreground active usage seconds accumulated on `todayDateKey`.
    public var todayUsageSeconds: Int
    public var updatedAt: TimeInterval

    public init(
        checkedDates: [String] = [],
        todayDateKey: String = "",
        todayUsageSeconds: Int = 0,
        updatedAt: TimeInterval = 0
    ) {
        self.checkedDates = Array(Set(checkedDates)).sorted()
        self.todayDateKey = todayDateKey
        self.todayUsageSeconds = max(0, todayUsageSeconds)
        self.updatedAt = updatedAt
    }

    public static func dateKey(for date: Date = .now, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public var totalDays: Int {
        Set(checkedDates).count
    }

    public var currentLevel: CheckInLevel {
        CheckInLevel.level(forTotalDays: totalDays)
    }

    public var nextLevel: CheckInLevel? {
        CheckInLevel.nextLevel(after: currentLevel)
    }

    public var progressToNextLevel: Double {
        guard let next = nextLevel else { return 1.0 }
        let span = max(1, next.requiredDays - currentLevel.requiredDays)
        let progressed = max(0, totalDays - currentLevel.requiredDays)
        return min(1.0, Double(progressed) / Double(span))
    }

    public func isCheckedIn(on date: Date = .now, calendar: Calendar = .current) -> Bool {
        let key = Self.dateKey(for: date, calendar: calendar)
        return checkedDates.contains(key)
    }

    public func usageSeconds(on date: Date = .now, calendar: Calendar = .current) -> Int {
        let key = Self.dateKey(for: date, calendar: calendar)
        return todayDateKey == key ? max(0, todayUsageSeconds) : 0
    }

    public func canCheckInToday(todayReviews: Int, now: Date = .now, calendar: Calendar = .current) -> Bool {
        if isCheckedIn(on: now, calendar: calendar) { return false }
        return todayReviews >= Self.requiredDailyCards || usageSeconds(on: now, calendar: calendar) >= Self.requiredDailySeconds
    }

    public func currentStreak(asOf date: Date = .now, calendar: Calendar = .current) -> Int {
        let set = Set(checkedDates)
        guard !set.isEmpty else { return 0 }
        let todayStart = calendar.startOfDay(for: date)
        let todayKey = Self.dateKey(for: todayStart, calendar: calendar)

        var cursor: Date
        if set.contains(todayKey) {
            cursor = todayStart
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
                  set.contains(Self.dateKey(for: yesterday, calendar: calendar)) {
            cursor = yesterday
        } else {
            return 0
        }

        var streak = 0
        while set.contains(Self.dateKey(for: cursor, calendar: calendar)) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    public mutating func recordUsage(seconds: Int, now: Date = .now, calendar: Calendar = .current) {
        guard seconds > 0 else { return }
        let key = Self.dateKey(for: now, calendar: calendar)
        if todayDateKey != key {
            todayDateKey = key
            todayUsageSeconds = seconds
        } else {
            todayUsageSeconds += seconds
        }
        updatedAt = now.timeIntervalSince1970
    }

    @discardableResult
    public mutating func checkIn(on date: Date = .now, calendar: Calendar = .current) -> Bool {
        let key = Self.dateKey(for: date, calendar: calendar)
        if checkedDates.contains(key) { return false }
        checkedDates.append(key)
        checkedDates = Array(Set(checkedDates)).sorted()
        updatedAt = date.timeIntervalSince1970
        return true
    }

    /// Conflict-free merge across devices: union of all check-in dates + max usage for the latest date key.
    public static func merge(_ local: CheckInState, _ remote: CheckInState) -> CheckInState {
        let mergedDates = Array(Set(local.checkedDates).union(remote.checkedDates)).sorted()
        let latestKey: String
        let mergedUsage: Int
        if local.todayDateKey == remote.todayDateKey {
            latestKey = local.todayDateKey
            mergedUsage = max(local.todayUsageSeconds, remote.todayUsageSeconds)
        } else if local.todayDateKey > remote.todayDateKey {
            latestKey = local.todayDateKey
            mergedUsage = local.todayUsageSeconds
        } else {
            latestKey = remote.todayDateKey
            mergedUsage = remote.todayUsageSeconds
        }
        return CheckInState(
            checkedDates: mergedDates,
            todayDateKey: latestKey,
            todayUsageSeconds: mergedUsage,
            updatedAt: max(local.updatedAt, remote.updatedAt)
        )
    }
}
