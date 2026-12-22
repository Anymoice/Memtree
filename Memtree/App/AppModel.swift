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
    /// Active top-level tab (1: 思维导图, 2: 卡片, 3: 学习统计, 4: 设置).
    var tab: AppSection = .mindMap
    /// Selected document inside the 思维导图 workspace.
    var selectedDocumentID: RowID?
    /// Incremented on explicit `open(_:)` calls so compact NavigationStack pushes reliably.
    var openDocumentToken = UUID()

    private(set) var library = LibrarySnapshot()
    /// Currently running review session (presented full screen on iOS / sheet on macOS).
    var session: ReviewSession?
    /// Global, user-visible error / info banner.
    var banner: Banner?
    /// Node to reveal after navigation (search hits, card browser, review "edit").
    var pendingReveal: (documentID: RowID, nodeID: RowID)?

    private(set) var scheduler = FSRSScheduler()
    private var observationTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var documentStores: [RowID: DocumentStore] = [:]

    let preferences = AppPreferences()
    let updater = UpdateChecker()
    let cloud = CloudSyncController()
    let baiduPan = BaiduPanSyncController()
    let transfer = TransferController()
    let biometricLock = BiometricLockController()
    let reminders = ReviewReminderController()
    let snapshots = LocalSnapshotManager()

    init() {
        transfer.app = self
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
            attach(db)
            snapshots.createAutomaticDailySnapshotIfNeeded(database: db)
            SpotlightIndexer.reindex(database: db, enabled: preferences.enableSpotlightIndexing)
            cloud.start(database: db)
            baiduPan.start(database: db)
            updater.checkAutomaticallyIfDue()
        } catch {
            launchState = .failed(String(describing: error))
        }
    }

    func refreshSpotlightIndex() {
        guard let db = database else { return }
        SpotlightIndexer.reindex(database: db, enabled: preferences.enableSpotlightIndexing)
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
    }

    private func startObserving(_ db: AppDatabase) {
        observationTask?.cancel()
        let day = studyDay
        observationTask = Task { [weak self] in
            let stream = db.observe { db in
                LibrarySnapshot(
                    folders: try OutlineRepository.allFolders(db),
                    documents: try OutlineRepository.allDocuments(db),
                    counts: try ReviewRepository.deckCounts(db, now: .now, studyDay: day)
                )
            }
            do {
                for try await snapshot in stream {
                    guard let self else { return }
                    if snapshot != self.library {
                        let docsChanged = snapshot.documents != self.library.documents
                        self.library = snapshot
                        if let sel = self.selectedDocumentID, !snapshot.documents.contains(where: { $0.id == sel }) {
                            self.selectedDocumentID = nil
                        }
                        self.reminders.reschedule(dueCount: self.totalDue)
                        if docsChanged {
                            SpotlightIndexer.reindex(database: db, enabled: self.preferences.enableSpotlightIndexing)
                        }
                    }
                }
            } catch {
                self?.show(error)
            }
        }
        // Due counts change with time even without writes: refresh every minute.
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, let db = self.database else { return }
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

    /// Shared per-document store (keeps hoist / view mode while navigating).
    func store(for documentID: RowID) -> DocumentStore {
        if let s = documentStores[documentID] { return s }
        let s = DocumentStore(app: self, documentID: documentID)
        documentStores[documentID] = s
        return s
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

    /// Recursively collects all document IDs living inside `folderID` and any nested sub-folders.
    func recursiveDocumentIDs(inFolder folderID: RowID) -> Set<RowID> {
        var folderIDs: Set<RowID> = [folderID]
        var changed = true
        while changed {
            changed = false
            for f in library.folders {
                if let pid = f.parentID, let fid = f.id, folderIDs.contains(pid), !folderIDs.contains(fid) {
                    folderIDs.insert(fid)
                    changed = true
                }
            }
        }
        return Set(
            library.documents.compactMap { doc in
                guard let fid = doc.folderID, folderIDs.contains(fid), let did = doc.id else { return nil }
                return did
            }
        )
    }

    /// Aggregated `DeckCounts` across all documents inside `folderID` (including sub-folders).
    func aggregatedCounts(inFolder folderID: RowID) -> DeckCounts {
        let docIDs = recursiveDocumentIDs(inFolder: folderID)
        var sum = DeckCounts()
        for id in docIDs {
            guard let c = library.counts[id] else { continue }
            sum.total += c.total
            sum.new += c.new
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

    /// Native Apple pull-to-refresh action for `文件`, `卡片`, and `学习统计`:
    /// synchronizes with Baidu Netdisk (and iCloud if enabled) and refreshes due counts.
    func pullToRefreshSync() async {
        guard let db = database else { return }
        var ranRemoteSync = false

        if baiduPan.isConnected {
            ranRemoteSync = true
            await baiduPan.syncNow()
            if case let .failed(msg) = baiduPan.status {
                banner = Banner(message: "百度网盘同步失败：\(msg)", isError: true)
            } else {
                info("已与百度网盘完成同步")
            }
        }

        if cloud.isEnabled {
            ranRemoteSync = true
            await cloud.syncNow()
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

        if !ranRemoteSync {
            info("尚未绑定百度网盘，前往「设置 → 百度网盘同步」绑定后即可下拉同步")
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
                mapEdge: preferences.defaultMapEdge
            )
            open(doc.id!)
            return doc
        } catch {
            show(error)
            return nil
        }
    }

    func open(_ documentID: RowID, revealing nodeID: RowID? = nil) {
        if let nodeID { pendingReveal = (documentID, nodeID) }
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
