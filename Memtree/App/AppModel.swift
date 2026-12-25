import Foundation
import MindAnkiCore
import MindAnkiModels
import Observation
import SwiftUI

/// Disambiguates our domain `Document` model from Xcode 26/27's `SwiftUI.Document`.
typealias Document = MindAnkiModels.Document

/// Snapshot of the library observed from the database.
struct LibrarySnapshot: Sendable, Equatable {
    var folders: [Folder] = []
    var documents: [Document] = []
    var counts: [RowID: DeckCounts] = [:]
}

/// Process-wide application state: owns the database, repositories, preferences,
/// the observed library and 4-tab navigation.
@MainActor
@Observable
final class AppModel {
    enum LaunchState {
        case launching
        case ready(AppDatabase)
        case failed(String)
    }

    private(set) var launchState: LaunchState = .launching
    /// Active top-level tab (1: 文件, 2: 卡片, 3: 统计, 4: 设置).
    var tab: AppSection = .mindMap
    /// Selected document inside the 文件 workspace.
    var selectedDocumentID: RowID?
    /// Incremented on explicit `open(_:)` calls so compact NavigationStack pushes reliably.
    var openDocumentToken = UUID()

    private(set) var library = LibrarySnapshot()
    /// Home page `待办` tasks persisted in `app_settings` (and synced via SyncSnapshot).
    private(set) var homeTodos: [HomeTodoItem] = []
    /// Home page customizable countdown goal persisted in `app_settings`.
    private(set) var countdownGoal: HomeCountdownGoal?
    /// User profile shown on「我的」and synced across devices via `app_settings`.
    private(set) var userProfile = UserProfile()
    /// 12-level daily check-in state synced across devices via `app_settings`.
    private(set) var checkInState = CheckInState()
    /// Number of flashcards reviewed today (used for the 5-card daily check-in rule).
    private(set) var todayReviewCount: Int = 0
    /// Tracks whether the app is currently active in foreground (for 10-min usage check-in timer).
    var isAppInForeground = true
    /// Currently running review session (presented full screen on iOS / sheet on macOS).
    var session: ReviewSession?
    /// Global, user-visible error / info banner.
    var banner: Banner?
    /// Node to reveal after navigation (search hits, card browser, review "edit").
    var pendingReveal: (documentID: RowID, nodeID: RowID)?
    /// Currently open mind map document tabs for fast multi-open switching.
    var openDocumentTabIDs: [RowID] = []

    private(set) var scheduler = FSRSScheduler()
    private var observationTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var spotlightDebounceTask: Task<Void, Never>?
    private var documentStores: [RowID: DocumentStore] = [:]
    private var lastAppliedSyncedPrefsTimestamp: TimeInterval = 0

    let preferences = AppPreferences()
    let updater = UpdateChecker()
    let cloud = CloudSyncController()
    let webdav = WebDAVSyncController()
    let folderSync = FolderSyncController()
    let lanSync = LanPeerSyncController()
    let transfer = TransferController()
    let biometricLock = BiometricLockController()
    let reminders = ReviewReminderController()
    let systemReminders = SystemRemindersSyncController()
    let snapshots = LocalSnapshotManager()
    /// Becomes `true` once the first SQLite library snapshot has been published, preventing cold-start empty-state flicker.
    private(set) var isLibraryReady = false

    /// Global presentation state for standalone「新建卡片」sheet (pure card decks only, never mind map).
    var isPresentingNewStandaloneCard = false
    var newStandaloneCardDeckID: RowID?
    var newStandaloneCardFolderID: RowID?
    /// Global cross-document search palette (`⌘K`).
    var showGlobalSearch = false
    /// 30-day Trash (`最近删除`) sheet.
    var showTrashSheet = false

    init() {
        transfer.app = self
        preferences.onSyncablePreferenceChanged = { [weak self] in
            self?.persistSyncablePreferences()
        }
    }

    func presentNewStandaloneCard(deckID: RowID? = nil, folderID: RowID? = nil) {
        newStandaloneCardDeckID = deckID
        newStandaloneCardFolderID = folderID
        isPresentingNewStandaloneCard = true
    }

    var activeSyncSummaryLabel: String {
        var active: [String] = []
        if webdav.isConfigured { active.append("坚果云 WebDAV") }
        if folderSync.isConfigured || (CloudSyncController.isCapable && cloud.isEnabled) { active.append("iCloud") }
        if lanSync.isEnabled { active.append("局域网") }
        return active.isEmpty ? "未开启" : active.joined(separator: " · ")
    }

    struct Banner: Identifiable, Equatable {
        let id = UUID()
        var message: String
        var isError: Bool
    }

    var database: AppDatabase? {
        if case let .ready(db) = launchState { return db }
        return nil
    }

    // MARK: Repositories

    var outline: OutlineRepository { OutlineRepository(database!) }
    var review: ReviewRepository { ReviewRepository(database!, studyDay: studyDay) }
    var search: SearchRepository { SearchRepository(database!) }
    var browser: BrowserRepository { BrowserRepository(database!) }
    var statistics: StatisticsRepository { StatisticsRepository(database!, studyDay: studyDay) }
    var settings: SettingsRepository { SettingsRepository(database!) }
    private(set) var studyDay = StudyDay()

    // MARK: Lifecycle

    /// Opens (and migrates) the on-disk database. Idempotent.
    func bootstrap() {
        guard case .launching = launchState else { return }
        do {
            let db = try AppDatabase.openShared()
            try SampleLibrary.installIfNeeded(db)
            _ = try? OutlineRepository(db).purgeExpiredTrash(olderThanDays: 30)
            attach(db)
            snapshots.createAutomaticDailySnapshotIfNeeded(database: db)
            scheduleSpotlightReindex(delayMs: 300)
            cloud.start(database: db)
            webdav.start(database: db)
            folderSync.start(database: db)
            lanSync.start(database: db)
            updater.checkAutomaticallyIfDue()
        } catch {
            launchState = .failed(String(describing: error))
        }
    }

    func refreshSpotlightIndex() {
        scheduleSpotlightReindex(delayMs: 150)
    }

    /// Debounces Spotlight indexing so rapid node/document edits never block the UI or flood CoreSpotlight.
    func scheduleSpotlightReindex(delayMs: Int = 1500) {
        guard let db = database else { return }
        let enabled = preferences.enableSpotlightIndexing
        spotlightDebounceTask?.cancel()
        spotlightDebounceTask = Task { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(delayMs))
            }
            guard !Task.isCancelled, self != nil else { return }
            SpotlightIndexer.reindex(database: db, enabled: enabled)
        }
    }

    /// Runs FTS node/tag search off the main thread to keep search typing at locked 120Hz.
    func searchAsync(_ query: String, limit: Int = 100) async -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let db = database else { return [] }
        return await Task.detached(priority: .userInitiated) {
            (try? SearchRepository(db).search(trimmed, limit: limit)) ?? []
        }.value
    }

    func handleSpotlightActivity(_ identifier: String) {
        guard let target = SpotlightIndexer.parseIdentifier(identifier) else { return }
        open(target.documentID, revealing: target.nodeID)
    }

    /// In-memory model with the sample library (SwiftUI previews and tests).
    static func preview() -> AppModel {
        let model = AppModel()
        do {
            let db = try AppDatabase.inMemory()
            try SampleLibrary.installIfNeeded(db)
            model.attach(db)
        } catch {
            model.launchState = .failed(String(describing: error))
        }
        return model
    }

    private func attach(_ db: AppDatabase) {
        launchState = .ready(db)
        reloadSettings()
        if let first = try? OutlineRepository(db).documents().first?.id {
            selectedDocumentID = first
        }
        startObserving(db)
    }

    func reloadSettings() {
        guard database != nil else { return }
        scheduler = FSRSScheduler(parameters: settings.fsrsParameters())
        studyDay = StudyDay(rolloverHour: settings.rolloverHour())
        homeTodos = settings.homeTodos()
        countdownGoal = settings.countdownGoal()
        userProfile = settings.userProfile()
        checkInState = settings.checkInState()
        if let synced = try? settings.value(SyncedPreferencesPayload.self, for: .syncedPreferences),
           synced.updatedAt > lastAppliedSyncedPrefsTimestamp {
            lastAppliedSyncedPrefsTimestamp = synced.updatedAt
            preferences.applySyncPayload(synced)
        }
    }

    private func persistSyncablePreferences() {
        guard database != nil else { return }
        let payload = preferences.exportSyncPayload(now: .now)
        lastAppliedSyncedPrefsTimestamp = payload.updatedAt
        try? settings.set(payload, for: .syncedPreferences)
        webdav.notifyLocalChange()
    }

    func saveUserProfile(_ profile: UserProfile) {
        guard database != nil else { return }
        var updated = profile
        updated.updatedAt = Date.now.timeIntervalSince1970
        userProfile = updated
        do {
            try settings.setUserProfile(updated)
            webdav.notifyLocalChange()
        } catch {
            show(error)
        }
    }

    @discardableResult
    func performCheckIn(silent: Bool = false) -> Bool {
        guard database != nil else { return false }
        guard !checkInState.isCheckedIn(on: .now) else { return false }
        guard checkInState.canCheckInToday(todayReviews: todayReviewCount, now: .now) else { return false }
        var next = checkInState
        let added = next.checkIn(on: .now)
        guard added else { return false }
        checkInState = next
        do {
            try settings.setCheckInState(next)
            webdav.notifyLocalChange()
            if !silent {
                info("签到成功！当前 Lv.\(next.currentLevel.level) \(next.currentLevel.title) · 累计 \(next.totalDays) 天")
            }
            return true
        } catch {
            show(error)
            return false
        }
    }

    private struct ObservedAppPayload: Sendable, Equatable {
        var library: LibrarySnapshot
        var todos: [HomeTodoItem]
        var countdown: HomeCountdownGoal?
        var profile: UserProfile
        var checkIn: CheckInState
        var todayReviews: Int
        var syncedPrefs: SyncedPreferencesPayload?
    }

    private func startObserving(_ db: AppDatabase) {
        observationTask?.cancel()
        let day = studyDay
        observationTask = Task { [weak self] in
            let stream = db.observe { db in
                let startOfDay = day.start(of: .now).timeIntervalSince1970
                let reviewedToday = (try? Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM review_logs WHERE reviewed_at >= ?",
                    arguments: [startOfDay]
                )) ?? 0
                return ObservedAppPayload(
                    library: LibrarySnapshot(
                        folders: try OutlineRepository.allFolders(db),
                        documents: try OutlineRepository.allDocuments(db),
                        counts: try ReviewRepository.deckCounts(db, now: .now, studyDay: day)
                    ),
                    todos: try SettingsRepository.value(db, [HomeTodoItem].self, for: .homeTodoItems) ?? [],
                    countdown: try SettingsRepository.value(db, HomeCountdownGoal.self, for: .homeCountdownGoal),
                    profile: try SettingsRepository.value(db, UserProfile.self, for: .userProfile) ?? UserProfile(),
                    checkIn: try SettingsRepository.value(db, CheckInState.self, for: .userCheckIn) ?? CheckInState(),
                    todayReviews: reviewedToday,
                    syncedPrefs: try SettingsRepository.value(db, SyncedPreferencesPayload.self, for: .syncedPreferences)
                )
            }
            var hasReceivedInitial = false
            do {
                for try await payload in stream {
                    guard let self else { return }
                    if payload.todos != self.homeTodos {
                        self.homeTodos = payload.todos
                    }
                    if payload.countdown != self.countdownGoal {
                        self.countdownGoal = payload.countdown
                    }
                    if payload.profile != self.userProfile {
                        self.userProfile = payload.profile
                    }
                    if payload.checkIn != self.checkInState {
                        self.checkInState = payload.checkIn
                    }
                    if payload.todayReviews != self.todayReviewCount {
                        self.todayReviewCount = payload.todayReviews
                        if self.checkInState.canCheckInToday(todayReviews: payload.todayReviews, now: .now) {
                            self.performCheckIn(silent: false)
                        }
                    }
                    self.publishWidgetSnapshot()
                    if !hasReceivedInitial {
                        self.drainSharedInbox()
                    }
                    if let synced = payload.syncedPrefs, synced.updatedAt > self.lastAppliedSyncedPrefsTimestamp {
                        self.lastAppliedSyncedPrefsTimestamp = synced.updatedAt
                        self.preferences.applySyncPayload(synced)
                    }
                    let snapshot = payload.library
                    if snapshot != self.library {
                        let docsChanged = snapshot.documents != self.library.documents
                        let liveDocIDs = Set(snapshot.documents.compactMap(\.id))
                        for (docID, store) in self.documentStores where !liveDocIDs.contains(docID) {
                            store.stop()
                            self.documentStores.removeValue(forKey: docID)
                        }
                        if let sel = self.selectedDocumentID, !liveDocIDs.contains(sel) {
                            self.selectedDocumentID = nil
                        }
                        if let rev = self.pendingReveal, !liveDocIDs.contains(rev.documentID) {
                            self.pendingReveal = nil
                        }
                        self.library = snapshot
                        if !self.isLibraryReady { self.isLibraryReady = true }
                        self.reminders.reschedule(dueCount: self.totalDue)
                        if hasReceivedInitial && !self.webdav.status.isBusy {
                            self.webdav.notifyLocalChange()
                        }
                        if hasReceivedInitial && !self.lanSync.status.isBusy {
                            self.lanSync.notifyLocalChange()
                        }
                        if docsChanged {
                            self.scheduleSpotlightReindex(delayMs: 1500)
                        }
                    }
                    hasReceivedInitial = true
                }
            } catch {
                self?.show(error)
            }
        }
        // Refresh due counts & accumulate foreground usage time for the 10-minute daily check-in rule.
        // Only publish checkInState changes when displayed minutes actually advance (and stop once checked in & >= 10 min)
        // so active views are never unnecessarily invalidated mid-scroll.
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            var pendingForegroundSeconds = 0
            var tickCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, let db = self.database else { return }
                tickCount += 1
                if self.isAppInForeground {
                    let alreadySatisfied = self.checkInState.isCheckedIn(on: .now)
                        && self.checkInState.usageSeconds(on: .now) >= CheckInState.requiredDailySeconds
                    if !alreadySatisfied {
                        pendingForegroundSeconds += 30
                        if pendingForegroundSeconds >= 60
                            || (self.checkInState.usageSeconds(on: .now) + pendingForegroundSeconds) >= CheckInState.requiredDailySeconds {
                            var next = self.checkInState
                            next.recordUsage(seconds: pendingForegroundSeconds, now: .now)
                            pendingForegroundSeconds = 0
                            self.checkInState = next
                            try? self.settings.setCheckInState(next)
                            if next.canCheckInToday(todayReviews: self.todayReviewCount, now: .now) {
                                self.performCheckIn(silent: false)
                            }
                        }
                    }
                }
                if tickCount % 2 == 0 {
                    let day = self.studyDay
                    if let counts = try? await db.reader.read({ try ReviewRepository.deckCounts($0, now: .now, studyDay: day) }) {
                        if self.library.counts != counts {
                            self.library.counts = counts
                            self.reminders.reschedule(dueCount: self.totalDue)
                        }
                    }
                }
            }
        }
    }

    /// Shared per-document store (keeps hoist / view mode while navigating).
    func store(for documentID: RowID) -> DocumentStore {
        if let s = documentStores[documentID] { return s }
        let s = DocumentStore(app: self, documentID: documentID)
        documentStores[documentID] = s
        return s
    }

    /// Whether a cached `DocumentStore` is currently retained for `documentID`.
    func hasLoadedStore(for documentID: RowID) -> Bool {
        documentStores[documentID] != nil
    }

    // MARK: Home Todo, Apple Reminders Bidirectional Sync & Custom Countdown Actions

    func syncSystemReminders(requestPermission: Bool) async {
        guard database != nil else { return }
        if requestPermission {
            let granted = await systemReminders.requestAccess()
            if !granted {
                info("请在系统设置中允许 Memtree 访问「提醒事项」以开启双向同步")
                return
            }
        }
        let merged = await systemReminders.syncBidirectionally(localTodos: homeTodos)
        if merged != homeTodos {
            homeTodos = merged
            perform { try settings.setHomeTodos(merged) }
            webdav.notifyLocalChange()
        } else if requestPermission {
            info("已与系统「提醒事项」完成同步")
        }
    }

    func addHomeTodo(_ rawTitle: String) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, database != nil else { return }
        let ekID = systemReminders.createSystemReminder(title: trimmed, completed: false)
        var next = homeTodos
        next.insert(HomeTodoItem(title: trimmed, ekReminderID: ekID), at: 0)
        homeTodos = next
        perform { try settings.setHomeTodos(next) }
        webdav.notifyLocalChange()
    }

    func toggleHomeTodo(_ id: UUID) {
        guard database != nil, let idx = homeTodos.firstIndex(where: { $0.id == id }) else { return }
        var next = homeTodos
        next[idx].isCompleted.toggle()
        next[idx].updatedAt = Date.now.timeIntervalSince1970
        let item = next[idx]
        homeTodos = next
        systemReminders.updateSystemReminder(ekReminderID: item.ekReminderID, isCompleted: item.isCompleted)
        perform {
            try settings.setHomeTodos(next)
            if let nodeID = item.linkedNodeID {
                try outline.setNodeTodo(nodeID, isTodo: true, isDone: item.isCompleted)
            }
        }
        webdav.notifyLocalChange()
    }

    /// Active (non-deleted) home todos shown in the UI.
    var activeHomeTodos: [HomeTodoItem] {
        homeTodos.filter { !$0.isDeleted }
    }

    private func pruneOldTodoTombstones(_ list: [HomeTodoItem]) -> [HomeTodoItem] {
        let cutoff = Date.now.timeIntervalSince1970 - 30 * 86_400
        return list.filter { !$0.isDeleted || $0.updatedAt >= cutoff }
    }

    func deleteHomeTodo(_ id: UUID) {
        guard database != nil else { return }
        var next = homeTodos
        guard let idx = next.firstIndex(where: { $0.id == id }) else { return }
        let removed = next[idx]
        systemReminders.deleteSystemReminder(ekReminderID: removed.ekReminderID)
        next[idx].isDeleted = true
        next[idx].updatedAt = Date.now.timeIntervalSince1970
        next = pruneOldTodoTombstones(next)
        homeTodos = next
        perform {
            try settings.setHomeTodos(next)
            if let nodeID = removed.linkedNodeID {
                try outline.setNodeTodo(nodeID, isTodo: false, isDone: false)
            }
        }
        webdav.notifyLocalChange()
    }

    /// Synchronizes a mind map node's todo state (`isTodo` / `isDone` / `title`) bidirectionally
    /// with the Home Todo list and Apple Reminders.
    func syncMindMapTodoNode(documentID: RowID, nodeID: RowID, title: String, isTodo: Bool, isDone: Bool) {
        guard database != nil else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanTitle.isEmpty ? "未命名待办" : cleanTitle
        var next = homeTodos
        let existingIdx = next.firstIndex {
            $0.linkedDocumentID == documentID && $0.linkedNodeID == nodeID
        }
        if isTodo {
            if let idx = existingIdx {
                next[idx].title = displayTitle
                next[idx].isCompleted = isDone
                next[idx].isDeleted = false
                next[idx].updatedAt = Date.now.timeIntervalSince1970
                systemReminders.updateSystemReminder(ekReminderID: next[idx].ekReminderID, isCompleted: isDone)
            } else {
                let ekID = systemReminders.createSystemReminder(title: displayTitle, completed: isDone)
                next.insert(
                    HomeTodoItem(
                        title: displayTitle,
                        isCompleted: isDone,
                        ekReminderID: ekID,
                        linkedDocumentID: documentID,
                        linkedNodeID: nodeID
                    ),
                    at: 0
                )
            }
        } else if let idx = existingIdx {
            let removed = next[idx]
            systemReminders.deleteSystemReminder(ekReminderID: removed.ekReminderID)
            next[idx].isDeleted = true
            next[idx].updatedAt = Date.now.timeIntervalSince1970
        } else {
            return
        }
        next = pruneOldTodoTombstones(next)
        homeTodos = next
        perform { try settings.setHomeTodos(next) }
        webdav.notifyLocalChange()
    }

    func clearCompletedHomeTodos() {
        guard database != nil else { return }
        let nowTS = Date.now.timeIntervalSince1970
        var next = homeTodos
        for idx in next.indices where !next[idx].isDeleted && next[idx].isCompleted {
            systemReminders.deleteSystemReminder(ekReminderID: next[idx].ekReminderID)
            next[idx].isDeleted = true
            next[idx].updatedAt = nowTS
        }
        next = pruneOldTodoTombstones(next)
        homeTodos = next
        perform { try settings.setHomeTodos(next) }
        webdav.notifyLocalChange()
    }

    func saveCountdownGoal(_ goal: HomeCountdownGoal?) {
        guard database != nil else { return }
        let cleaned: HomeCountdownGoal?
        if var g = goal {
            g.title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if g.title.isEmpty { g.title = "目标日" }
            cleaned = g
        } else {
            cleaned = nil
        }
        countdownGoal = cleaned
        perform { try settings.setCountdownGoal(cleaned) }
        webdav.notifyLocalChange()
    }

    // MARK: Safe Folder & Document Deletion

    /// Recursively collects `folderID` and all nested sub-folder IDs (consulting both memory and SQLite).
    func recursiveFolderIDs(inFolder folderID: RowID) -> Set<RowID> {
        var allFolders = library.folders
        if let db = database,
           let dbFolders = try? db.reader.read({ try OutlineRepository.allFolders($0) }),
           dbFolders.count >= allFolders.count {
            allFolders = dbFolders
        }
        var folderIDs: Set<RowID> = [folderID]
        var changed = true
        while changed {
            changed = false
            for f in allFolders {
                if let pid = f.parentID, let fid = f.id, folderIDs.contains(pid), !folderIDs.contains(fid) {
                    folderIDs.insert(fid)
                    changed = true
                }
            }
        }
        return folderIDs
    }

    /// Recursively collects all document IDs living inside `folderID` and any nested sub-folders.
    func recursiveDocumentIDs(inFolder folderID: RowID) -> Set<RowID> {
        let folderIDs = recursiveFolderIDs(inFolder: folderID)
        var allDocs = library.documents
        if let db = database,
           let dbDocs = try? db.reader.read({ try OutlineRepository.allDocuments($0) }),
           dbDocs.count >= allDocs.count {
            allDocs = dbDocs
        }
        return Set(
            allDocs.compactMap { doc in
                guard let fid = doc.folderID, folderIDs.contains(fid), let did = doc.id else { return nil }
                return did
            }
        )
    }

    /// Evicts active document stores, clears selection/reveal references, updates the in-memory snapshot
    /// without list-diff animation conflicts, and deletes the folder from SQLite.
    func deleteFolderNow(_ folderID: RowID) throws {
        let affectedDocIDs = recursiveDocumentIDs(inFolder: folderID)

        for docID in affectedDocIDs {
            documentStores[docID]?.stop()
            documentStores.removeValue(forKey: docID)
        }
        openDocumentTabIDs.removeAll { affectedDocIDs.contains($0) }
        if let sel = selectedDocumentID, affectedDocIDs.contains(sel) {
            selectedDocumentID = openDocumentTabIDs.last
        }
        if let rev = pendingReveal, affectedDocIDs.contains(rev.documentID) {
            pendingReveal = nil
        }

        try outline.softDeleteFolder(folderID)
        info("已移入最近删除（30 天内可恢复）")
    }

    /// Evicts active store, clears selection/tab/reveal references, and soft-deletes a document into 30-day Trash.
    func deleteDocumentNow(_ documentID: RowID) throws {
        documentStores[documentID]?.stop()
        documentStores.removeValue(forKey: documentID)
        openDocumentTabIDs.removeAll { $0 == documentID }
        if selectedDocumentID == documentID {
            selectedDocumentID = openDocumentTabIDs.last
        }
        if pendingReveal?.documentID == documentID {
            pendingReveal = nil
        }

        // Perform DB soft-delete first; GRDB ValueObservation emits a single consistent library update
        // without double-mutating SwiftUI List sections mid-animation on iOS.
        try outline.softDeleteDocument(documentID)
        info("已移入最近删除（30 天内可恢复）")
    }

    /// UI-safe folder deletion invoked from confirmation dialogs / swipe actions:
    /// lets UIKit/AppKit finish dismissing the confirmation sheet before mutating `List` sections.
    func deleteFolderSafely(_ folderID: RowID) {
        let affectedDocIDs = recursiveDocumentIDs(inFolder: folderID)
        openDocumentTabIDs.removeAll { affectedDocIDs.contains($0) }
        if let sel = selectedDocumentID, affectedDocIDs.contains(sel) {
            selectedDocumentID = openDocumentTabIDs.last
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self else { return }
            self.perform { try self.deleteFolderNow(folderID) }
        }
    }

    /// UI-safe document deletion invoked from confirmation dialogs / swipe actions.
    func deleteDocumentSafely(_ documentID: RowID) {
        openDocumentTabIDs.removeAll { $0 == documentID }
        if selectedDocumentID == documentID {
            selectedDocumentID = openDocumentTabIDs.last
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self else { return }
            self.perform { try self.deleteDocumentNow(documentID) }
        }
    }

    // MARK: Derived

    var totalDue: Int { library.counts.values.reduce(0) { $0 + $1.dueTotal } }

    func documents(in folderID: RowID?) -> [Document] {
        library.documents.filter { $0.folderID == folderID }
    }

    func folders(in parentID: RowID?) -> [Folder] {
        library.folders.filter { $0.parentID == parentID }
    }

    /// Looks up a document by ID, falling back to SQLite if the async observation snapshot hasn't emitted yet.
    func document(_ id: RowID) -> Document? {
        if let cached = library.documents.first(where: { $0.id == id }) {
            return cached
        }
        guard let db = database else { return nil }
        return try? db.reader.read { try OutlineRepository.document($0, id: id) }
    }

    /// Looks up a folder by ID, falling back to SQLite if the async observation snapshot hasn't emitted yet.
    func folder(_ id: RowID) -> Folder? {
        if let cached = library.folders.first(where: { $0.id == id }) {
            return cached
        }
        guard let db = database else { return nil }
        return try? db.reader.read { try OutlineRepository.allFolders($0).first(where: { $0.id == id }) }
    }

    /// Top-level folders serving as clean card groups (`群组`) in the Cards workspace.
    var topLevelFolderGroups: [Folder] {
        folders(in: nil)
    }

    /// Standalone documents at the root directory (not nested inside any folder).
    var standaloneRootDocuments: [Document] {
        documents(in: nil)
    }

    /// Aggregated `DeckCounts` across all documents inside `folderID` (including sub-folders).
    func aggregatedCounts(inFolder folderID: RowID) -> DeckCounts {
        let docIDs = recursiveDocumentIDs(inFolder: folderID)
        var sum = DeckCounts()
        for id in docIDs {
            guard let c = library.counts[id] else { continue }
            sum.total += c.total
            sum.newAvailable += c.newAvailable
            sum.learning += c.learning
            sum.review += c.review
            sum.familiar += c.familiar
        }
        return sum
    }

    // MARK: Actions

    func perform(_ action: () throws -> Void) {
        do { try action() } catch { show(error) }
    }

    func show(_ error: any Error) {
        banner = Banner(message: error.localizedDescription, isError: true)
    }

    func info(_ message: String) {
        banner = Banner(message: message, isError: false)
    }

    /// Native Apple pull-to-refresh action for `文件`, `卡片`, and `统计`:
    /// synchronizes across enabled sync channels (WebDAV 坚果云 and iCloud).
    func pullToRefreshSync() async {
        guard let db = database else { return }
        var syncedChannels: [String] = []
        var firstError: String?

        if webdav.isConfigured {
            await webdav.syncNow()
            if case let .failed(msg) = webdav.status {
                firstError = firstError ?? msg
            } else {
                syncedChannels.append("坚果云 WebDAV")
            }
        }

        if folderSync.isConfigured {
            await folderSync.syncNow()
            if case let .failed(msg) = folderSync.status {
                firstError = firstError ?? msg
            } else {
                syncedChannels.append("iCloud")
            }
        }

        if cloud.isEnabled {
            await cloud.syncNow()
            if !syncedChannels.contains("iCloud") {
                syncedChannels.append("iCloud")
            }
        }

        if lanSync.isEnabled && !lanSync.peers.isEmpty {
            await lanSync.syncWithAllPeers()
            if case let .failed(msg) = lanSync.status {
                firstError = firstError ?? msg
            } else {
                syncedChannels.append("局域网")
            }
        }

        reloadSettings()
        let day = studyDay
        if let fresh = try? await db.reader.read({ db in
            LibrarySnapshot(
                folders: try OutlineRepository.allFolders(db),
                documents: try OutlineRepository.allDocuments(db),
                counts: try ReviewRepository.deckCounts(db, now: .now, studyDay: day)
            )
        }) {
            library = fresh
            reminders.reschedule(dueCount: totalDue)
        }

        if let firstError {
            banner = Banner(message: firstError, isError: true)
        } else if !syncedChannels.isEmpty {
            info("已完成同步：\(syncedChannels.joined(separator: " · "))")
        } else {
            info("前往「我的 → 同步」开启坚果云 WebDAV 或 iCloud 后即可下拉同步")
        }
    }

    /// Records genuinely typed/edited characters (automatically excluding large pasted blocks).
    func recordTypedDelta(
        from old: String,
        to new: String,
        documentID: RowID,
        isExplicitPaste: Bool = false,
        hadMarkedIME: Bool = false
    ) {
        guard database != nil else { return }
        let count = EditCharacterCounter.typedDelta(
            from: old,
            to: new,
            isExplicitPaste: isExplicitPaste,
            hadMarkedIME: hadMarkedIME
        )
        if count > 0 {
            try? statistics.recordTypedCharacters(count, documentID: documentID)
        }
    }

    /// Flushes pre-accumulated typed character counts (e.g. from isolated inline editors).
    func recordTypedCount(_ count: Int, documentID: RowID) {
        guard count > 0, database != nil else { return }
        try? statistics.recordTypedCharacters(count, documentID: documentID)
    }

    @discardableResult
    func createDocument(in folderID: RowID? = nil, title: String = "未命名导图") -> Document? {
        do {
            let doc = try outline.createDocument(
                title: title,
                folderID: folderID,
                dailyNewLimit: preferences.defaultDailyNewLimit,
                mapStructure: preferences.defaultMapStructure,
                mapTheme: preferences.defaultMapTheme,
                mapEdge: preferences.defaultMapEdge,
                mapNodeShape: preferences.defaultMapNodeShape
            )
            if let docID = doc.id {
                open(docID)
            }
            return doc
        } catch {
            show(error)
            return nil
        }
    }

    func registerOpenDocumentTab(_ documentID: RowID) {
        if !openDocumentTabIDs.contains(documentID) {
            openDocumentTabIDs.append(documentID)
            if openDocumentTabIDs.count > 12 {
                openDocumentTabIDs.removeFirst(openDocumentTabIDs.count - 12)
            }
        }
    }

    func closeDocumentTab(_ documentID: RowID) {
        openDocumentTabIDs.removeAll { $0 == documentID }
        if selectedDocumentID == documentID {
            selectedDocumentID = openDocumentTabIDs.last
            if selectedDocumentID != nil {
                openDocumentToken = UUID()
            }
        }
    }

    func open(_ documentID: RowID, revealing nodeID: RowID? = nil) {
        if let nodeID { pendingReveal = (documentID, nodeID) }
        registerOpenDocumentTab(documentID)
        selectedDocumentID = documentID
        openDocumentToken = UUID()
        tab = .mindMap
    }

    /// Starts a review session for a scope.
    func startReview(_ scope: ReviewScope, updatesSchedule: Bool = true) {
        guard let db = database else { return }
        do {
            let cards = try review.queue(scope)
            guard !cards.isEmpty else {
                info(scope.isDaily ? "今天的卡片都复习完了" : "当前筛选范围内没有需要复习的卡片")
                return
            }
            session = ReviewSession(app: self, database: db, scope: scope, cards: cards,
                                    updatesSchedule: scope.isDaily || updatesSchedule)
        } catch {
            show(error)
        }
    }
}
