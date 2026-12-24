import EventKit
import Foundation
import MindAnkiCore
import Observation

/// Bidirectional bridge between Memtree's Home「待办」list and Apple's native「提醒事项」(EventKit).
/// - Reads incomplete reminders from the user's default Reminders list into Memtree Home Todos.
/// - Pushes newly created Memtree Home Todos into Apple Reminders and keeps completion/deletion in sync.
@MainActor
@Observable
final class SystemRemindersSyncController {
    enum AuthState: Equatable {
        case notDetermined
        case authorized
        case denied
    }

    private struct ReminderSnapshot: Sendable {
        let id: String
        let title: String
        let isCompleted: Bool
        let creationDate: Date?
        let lastModifiedDate: Date?
    }

    private let store = EKEventStore()
    private(set) var authState: AuthState = .notDetermined
    private(set) var isSyncing = false

    init() {
        refreshAuthorizationStatus()
    }

    func refreshAuthorizationStatus() {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .fullAccess, .authorized:
            authState = .authorized
        case .denied, .restricted, .writeOnly:
            authState = .denied
        case .notDetermined:
            authState = .notDetermined
        @unknown default:
            authState = .notDetermined
        }
    }

    /// Requests full access to Apple Reminders on iOS 17+ / macOS 14+.
    @discardableResult
    func requestAccess() async -> Bool {
        refreshAuthorizationStatus()
        if authState == .authorized { return true }
        do {
            let granted = try await store.requestFullAccessToReminders()
            refreshAuthorizationStatus()
            return granted
        } catch {
            refreshAuthorizationStatus()
            return false
        }
    }

    /// Bidirectionally merges `localTodos` with Apple Reminders and returns the merged list.
    func syncBidirectionally(localTodos: [HomeTodoItem]) async -> [HomeTodoItem] {
        refreshAuthorizationStatus()
        guard authState == .authorized else { return localTodos }
        guard !isSyncing else { return localTodos }
        isSyncing = true
        defer { isSyncing = false }

        let systemReminders = await fetchReminderSnapshots()
        var byEKID: [String: ReminderSnapshot] = [:]
        for rem in systemReminders {
            byEKID[rem.id] = rem
        }

        var merged = localTodos
        var claimedEKIDs = Set<String>()

        // 1. Reconcile existing local items with Apple Reminders (respecting tombstones!).
        for idx in merged.indices {
            var item = merged[idx]
            if item.isDeleted {
                if let ekID = item.ekReminderID {
                    claimedEKIDs.insert(ekID)
                    if byEKID[ekID] != nil, let live = store.calendarItem(withIdentifier: ekID) as? EKReminder {
                        try? store.remove(live, commit: true)
                    }
                }
                continue
            }
            if let ekID = item.ekReminderID, let snap = byEKID[ekID] {
                claimedEKIDs.insert(ekID)
                let remMod = snap.lastModifiedDate?.timeIntervalSince1970 ?? 0
                if remMod > item.updatedAt + 1 {
                    item.title = snap.title.isEmpty ? item.title : snap.title
                    item.isCompleted = snap.isCompleted
                    item.updatedAt = remMod
                } else if snap.isCompleted != item.isCompleted || snap.title != item.title {
                    if let live = store.calendarItem(withIdentifier: ekID) as? EKReminder {
                        live.title = item.title
                        live.isCompleted = item.isCompleted
                        try? store.save(live, commit: true)
                    }
                }
                merged[idx] = item
            } else if item.ekReminderID == nil {
                // Match by exact title to avoid duplicates if user already added the same task in Reminders
                if let match = systemReminders.first(where: {
                    !claimedEKIDs.contains($0.id)
                        && $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == item.title
                }) {
                    claimedEKIDs.insert(match.id)
                    item.ekReminderID = match.id
                    if match.isCompleted != item.isCompleted,
                       let live = store.calendarItem(withIdentifier: match.id) as? EKReminder {
                        live.isCompleted = item.isCompleted
                        try? store.save(live, commit: true)
                    }
                    merged[idx] = item
                } else if !item.isCompleted, let createdID = createSystemReminder(title: item.title, completed: item.isCompleted) {
                    claimedEKIDs.insert(createdID)
                    item.ekReminderID = createdID
                    merged[idx] = item
                }
            }
        }

        // 2. Import unclaimed incomplete Apple Reminders into Memtree Home Todos.
        for snap in systemReminders where !claimedEKIDs.contains(snap.id) {
            guard !snap.isCompleted else { continue }
            let cleanTitle = snap.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { continue }
            let created = snap.creationDate ?? .now
            let updated = snap.lastModifiedDate?.timeIntervalSince1970 ?? created.timeIntervalSince1970
            merged.append(
                HomeTodoItem(
                    title: cleanTitle,
                    isCompleted: snap.isCompleted,
                    createdAt: created,
                    ekReminderID: snap.id,
                    updatedAt: updated
                )
            )
        }

        return merged.sorted { lhs, rhs in
            if lhs.isDeleted != rhs.isDeleted { return !lhs.isDeleted }
            if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
            return lhs.createdAt > rhs.createdAt
        }
    }

    /// Immediately creates a matching Apple Reminder when a user adds a Home Todo.
    func createSystemReminder(title: String, completed: Bool = false) -> String? {
        refreshAuthorizationStatus()
        guard authState == .authorized else { return nil }
        guard let calendar = store.defaultCalendarForNewReminders() else { return nil }
        let rem = EKReminder(eventStore: store)
        rem.calendar = calendar
        rem.title = title
        rem.isCompleted = completed
        do {
            try store.save(rem, commit: true)
            return rem.calendarItemIdentifier
        } catch {
            return nil
        }
    }

    /// Propagates completion toggle to Apple Reminders.
    func updateSystemReminder(ekReminderID: String?, isCompleted: Bool) {
        refreshAuthorizationStatus()
        guard authState == .authorized, let ekReminderID, !ekReminderID.isEmpty else { return }
        guard let rem = store.calendarItem(withIdentifier: ekReminderID) as? EKReminder else { return }
        rem.isCompleted = isCompleted
        rem.completionDate = isCompleted ? .now : nil
        try? store.save(rem, commit: true)
    }

    /// Propagates deletion to Apple Reminders.
    func deleteSystemReminder(ekReminderID: String?) {
        refreshAuthorizationStatus()
        guard authState == .authorized, let ekReminderID, !ekReminderID.isEmpty else { return }
        guard let rem = store.calendarItem(withIdentifier: ekReminderID) as? EKReminder else { return }
        try? store.remove(rem, commit: true)
    }

    private func fetchReminderSnapshots() async -> [ReminderSnapshot] {
        guard let defaultCal = store.defaultCalendarForNewReminders() else { return [] }
        let predicate = store.predicateForReminders(in: [defaultCal])
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let snapshots = (reminders ?? []).map { rem in
                    ReminderSnapshot(
                        id: rem.calendarItemIdentifier,
                        title: rem.title ?? "",
                        isCompleted: rem.isCompleted,
                        creationDate: rem.creationDate,
                        lastModifiedDate: rem.lastModifiedDate
                    )
                }
                continuation.resume(returning: snapshots)
            }
        }
    }
}
