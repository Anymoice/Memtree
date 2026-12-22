import Foundation
import Observation
import UserNotifications

/// Smart local daily review reminder (`UNUserNotificationCenter`):
/// -Zero servers, zero push tokens.
/// - Only notifies at the chosen time when cards are due; if today's review queue is already `0`,
///   defers the notification until tomorrow's reminder time so completed days are never disturbed.
@MainActor
@Observable
final class ReviewReminderController {
    private enum Keys {
        static let enabled = "notifications.dailyReminderEnabled"
        static let hour = "notifications.reminderHour"
        static let minute = "notifications.reminderMinute"
    }

    private static let notificationID = "com.anymoice.memtree.dailyReviewReminder"

    private let defaults: UserDefaults
    private(set) var isEnabled: Bool
    var hour: Int {
        didSet { defaults.set(hour, forKey: Keys.hour) }
    }
    var minute: Int {
        didSet { defaults.set(minute, forKey: Keys.minute) }
    }
    private(set) var authorizationDenied = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Keys.enabled)
        self.hour = defaults.object(forKey: Keys.hour) as? Int ?? 20
        self.minute = defaults.object(forKey: Keys.minute) as? Int ?? 30
    }

    /// Safe guard so unit-test hosts without an app bundle never invoke `UNUserNotificationCenter.current()`.
    private var canAccessNotificationCenter: Bool {
        Bundle.main.bundleIdentifier != nil && !Bundle.main.bundlePath.hasSuffix(".xctest")
    }

    var timeDate: Date {
        get {
            var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
            comps.hour = hour
            comps.minute = minute
            return Calendar.current.date(from: comps) ?? Date()
        }
        set {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            hour = comps.hour ?? 20
            minute = comps.minute ?? 30
        }
    }

    func setEnabled(_ target: Bool, dueCount: Int) async {
        guard canAccessNotificationCenter else {
            isEnabled = target
            defaults.set(target, forKey: Keys.enabled)
            return
        }
        let center = UNUserNotificationCenter.current()
        if target {
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                authorizationDenied = !granted
                isEnabled = granted
                defaults.set(granted, forKey: Keys.enabled)
                if granted {
                    reschedule(dueCount: dueCount)
                }
            } catch {
                authorizationDenied = true
                isEnabled = false
                defaults.set(false, forKey: Keys.enabled)
            }
        } else {
            isEnabled = false
            defaults.set(false, forKey: Keys.enabled)
            center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        }
    }

    /// Refreshes the local notification schedule whenever due counts or reminder time change.
    func reschedule(dueCount: Int) {
        guard canAccessNotificationCenter else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        guard isEnabled else { return }

        let content = UNMutableNotificationContent()
        content.title = "Memtree 今日记忆巩固"
        content.sound = .default

        let cal = Calendar.current
        let now = Date()

        if dueCount > 0 {
            content.body = "当前有 \(dueCount) 张思维导图卡片待复习，花几分钟顺着知识脉络巩固一下吧。"
            var comps = DateComponents()
            comps.hour = hour
            comps.minute = minute
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            let req = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger)
            center.add(req)
        } else {
            // Today's queue is completely done! If today's reminder hour hasn't passed yet, skip today
            // and schedule a next-day reminder so the user is never nagged on a completed study day.
            content.body = "新的一天到了，打开 Memtree 检查今日到期的思维导图卡片吧。"
            var todayTarget = cal.dateComponents([.year, .month, .day], from: now)
            todayTarget.hour = hour
            todayTarget.minute = minute
            let targetDate: Date
            if let todayDate = cal.date(from: todayTarget), todayDate > now {
                targetDate = cal.date(byAdding: .day, value: 1, to: todayDate) ?? todayDate.addingTimeInterval(86_400)
            } else {
                let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
                var tComps = cal.dateComponents([.year, .month, .day], from: tomorrow)
                tComps.hour = hour
                tComps.minute = minute
                targetDate = cal.date(from: tComps) ?? tomorrow
            }
            let exactComps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: targetDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: exactComps, repeats: false)
            let req = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger)
            center.add(req)
        }
    }
}
