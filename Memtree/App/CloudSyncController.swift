@preconcurrency import CloudKit
import Foundation
import MindAnkiCore
import Observation

/// iCloud sync (CloudKit private database, `CKSyncEngine`).
///
/// CloudKit requires the `com.apple.developer.icloud-*` entitlements, which only a
/// build signed with a paid Apple Developer team can carry. Touching `CKContainer`
/// without them crashes, so everything is gated behind the `MemtreeCloudKitEnabled`
/// Info.plist flag that the build sets only together with the entitlements
/// (`MEMTREE_CLOUDKIT=YES`, see README).
@MainActor
@Observable
final class CloudSyncController {
    enum Status: Equatable {
        case unavailable(String)
        case disabled
        case starting
        case syncing
        case idle(Date?)
        case failed(String)
    }

    nonisolated static let containerIdentifier = "iCloud.com.anymoice.memtree"
    private static let enabledKey = "cloud.enabled"

    /// `true` when this binary was built with the CloudKit entitlements.
    static var isCapable: Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: "MemtreeCloudKitEnabled")
        if let flag = value as? Bool { return flag }
        if let text = value as? String { return ["YES", "TRUE", "1"].contains(text.uppercased()) }
        return false
    }

    private(set) var status: Status
    private(set) var isEnabled: Bool
    private var database: AppDatabase?
    private var engine: CloudSyncEngine?
    private var outboxTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        isEnabled = Self.isCapable && defaults.bool(forKey: Self.enabledKey)
        status = Self.isCapable ? .disabled : .unavailable("需要开发者签名")
    }

    func start(database: AppDatabase) {
        self.database = database
        guard Self.isCapable, isEnabled else { return }
        launch(database)
    }

    func setEnabled(_ enabled: Bool) {
        guard Self.isCapable else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled, let database {
            do { try SyncRepository(database).resetOutboxForFullUpload() } catch { status = .failed(error.localizedDescription) }
            launch(database)
        } else if !enabled {
            stop()
        }
    }

    func syncNow() async {
        guard let engine else { return }
        status = .syncing
        await engine.syncNow()
    }

    private func launch(_ database: AppDatabase) {
        guard engine == nil else { return }
        status = .starting
        let engine = CloudSyncEngine(database: database) { [weak self] status in
            Task { @MainActor in self?.status = status }
        }
        self.engine = engine
        Task { await engine.start() }
        observeOutbox(database, engine: engine)
    }

    private func stop() {
        outboxTask?.cancel()
        outboxTask = nil
        if let engine { Task { await engine.stop() } }
        engine = nil
        status = .disabled
    }

    /// Feeds local changes (the trigger-maintained outbox) into the sync engine.
    private func observeOutbox(_ database: AppDatabase, engine: CloudSyncEngine) {
        outboxTask?.cancel()
        outboxTask = Task {
            let stream = database.observe { db in try SyncRepository.pendingChanges(db, limit: 400) }
            do {
                for try await changes in stream where !changes.isEmpty {
                    await engine.enqueue(changes)
                }
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }
}

/// `CKSyncEngine` delegate: maps `SyncRecord` ⇄ `CKRecord` and persists engine state.
actor CloudSyncEngine: CKSyncEngineDelegate {
    typealias StatusSink = @Sendable (CloudSyncController.Status) -> Void

    private let database: AppDatabase
    private let repository: SyncRepository
    private let report: StatusSink
    private let zoneID = CKRecordZone.ID(zoneName: "Memtree", ownerName: CKCurrentUserDefaultName)
    private var engine: CKSyncEngine?
    /// Remote records whose parent has not arrived yet; retried after every fetch.
    private var deferred: [SyncRecord] = []
    /// Archived CKRecord system fields (change tags) keyed by record name.
    private var systemFields: [String: Data] = [:]
    private var lastSync: Date?

    init(database: AppDatabase, report: @escaping StatusSink) {
        self.database = database
        self.repository = SyncRepository(database)
        self.report = report
    }

    // MARK: Lifecycle

    func start() {
        guard engine == nil else { return }
        systemFields = Self.load([String: Data].self, from: Self.systemFieldsURL) ?? [:]
        let serialization = Self.load(CKSyncEngine.State.Serialization.self, from: Self.stateURL)
        let container = CKContainer(identifier: CloudSyncController.containerIdentifier)
        var configuration = CKSyncEngine.Configuration(
            database: container.privateCloudDatabase,
            stateSerialization: serialization,
            delegate: self
        )
        configuration.automaticallySync = true
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        if serialization == nil {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
        }
        report(.idle(nil))
    }

    func stop() {
        engine = nil
    }

    func syncNow() async {
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
            lastSync = .now
            report(.idle(lastSync))
        } catch {
            report(.failed(error.localizedDescription))
        }
    }

    /// Moves outbox rows into the engine's (persisted) pending changes.
    func enqueue(_ changes: [SyncChange]) {
        guard let engine else { return }
        let pending: [CKSyncEngine.PendingRecordZoneChange] = changes.map { change in
            let id = recordID(change.entity, change.syncID)
            return change.op == .delete ? .deleteRecord(id) : .saveRecord(id)
        }
        engine.state.add(pendingRecordZoneChanges: pending)
        do { try repository.markSent(changes) } catch { report(.failed(error.localizedDescription)) }
    }

    // MARK: CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            Self.save(update.stateSerialization, to: Self.stateURL)

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                try? repository.resetOutboxForFullUpload()
            case .signOut, .switchAccounts:
                systemFields = [:]
                Self.save(systemFields, to: Self.systemFieldsURL)
                try? FileManager.default.removeItem(at: Self.stateURL)
                report(.unavailable("未登录 iCloud"))
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == zoneID {
                // Zone deleted remotely (e.g. user reset iCloud data): re-upload everything.
                systemFields = [:]
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
                try? repository.resetOutboxForFullUpload()
            }

        case .fetchedRecordZoneChanges(let changes):
            var records: [SyncRecord] = []
            for modification in changes.modifications {
                let record = modification.record
                cacheSystemFields(of: record)
                if let sync = Self.syncRecord(from: record) { records.append(sync) }
            }
            let deletions: [(SyncEntity, String)] = changes.deletions.compactMap { deletion in
                systemFields[deletion.recordID.recordName] = nil
                return Self.parse(recordName: deletion.recordID.recordName)
            }
            applyRemote(records, deletions: deletions)

        case .sentRecordZoneChanges(let sent):
            for record in sent.savedRecords { cacheSystemFields(of: record) }
            for id in sent.deletedRecordIDs { systemFields[id.recordName] = nil }
            var retry: [CKSyncEngine.PendingRecordZoneChange] = []
            var serverRecords: [SyncRecord] = []
            for failure in sent.failedRecordSaves {
                let id = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    if let server = failure.error.serverRecord {
                        cacheSystemFields(of: server)
                        if let sync = Self.syncRecord(from: server) { serverRecords.append(sync) }
                    }
                    retry.append(.saveRecord(id))
                case .zoneNotFound:
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
                    retry.append(.saveRecord(id))
                case .unknownItem:
                    systemFields[id.recordName] = nil
                    retry.append(.saveRecord(id))
                case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                    break // the engine retries these automatically
                default:
                    report(.failed(failure.error.localizedDescription))
                }
            }
            // Last-writer-wins: the repository only applies server versions newer than local.
            if !serverRecords.isEmpty { applyRemote(serverRecords, deletions: []) }
            if !retry.isEmpty { syncEngine.state.add(pendingRecordZoneChanges: retry) }
            Self.save(systemFields, to: Self.systemFieldsURL)

        case .willFetchChanges, .willSendChanges:
            report(.syncing)

        case .didFetchChanges, .didSendChanges:
            lastSync = .now
            report(.idle(lastSync))

        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        var built: [CKRecord.ID: CKRecord] = [:]
        var missing: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in pending {
            guard case .saveRecord(let id) = change else { continue }
            if let record = buildRecord(id) { built[id] = record } else { missing.append(change) }
        }
        // Rows deleted locally before upload: nothing to send.
        if !missing.isEmpty { syncEngine.state.remove(pendingRecordZoneChanges: missing) }
        let snapshot = built
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { id in snapshot[id] }
    }

    // MARK: Mapping

    private func recordID(_ entity: SyncEntity, _ syncID: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "\(entity.recordType).\(syncID)", zoneID: zoneID)
    }

    private static func parse(recordName: String) -> (SyncEntity, String)? {
        guard let dot = recordName.firstIndex(of: ".") else { return nil }
        guard let entity = SyncEntity(recordType: String(recordName[..<dot])) else { return nil }
        return (entity, String(recordName[recordName.index(after: dot)...]))
    }

    private func buildRecord(_ id: CKRecord.ID) -> CKRecord? {
        guard let (entity, syncID) = Self.parse(recordName: id.recordName),
              let sync = try? repository.record(for: entity, syncID: syncID) else { return nil }
        let record: CKRecord
        if let data = systemFields[id.recordName], let cached = Self.unarchive(data) {
            record = cached
        } else {
            record = CKRecord(recordType: entity.recordType, recordID: id)
        }
        for (key, value) in sync.fields {
            switch value {
            case .text(let s): record.setObject(s as NSString, forKey: key)
            case .int(let i): record.setObject(NSNumber(value: i), forKey: key)
            case .double(let d): record.setObject(NSNumber(value: d), forKey: key)
            case .date(let d): record.setObject(d as NSDate, forKey: key)
            case .null: record.setObject(nil, forKey: key)
            }
        }
        return record
    }

    private static func syncRecord(from record: CKRecord) -> SyncRecord? {
        guard let (entity, syncID) = parse(recordName: record.recordID.recordName) else { return nil }
        var fields: [String: SyncValue] = [:]
        for key in record.allKeys() {
            let value = record.object(forKey: key)
            if let s = value as? NSString {
                fields[key] = .text(s as String)
            } else if let d = value as? NSDate {
                fields[key] = .date(d as Date)
            } else if let n = value as? NSNumber {
                fields[key] = CFNumberIsFloatType(n) ? .double(n.doubleValue) : .int(n.int64Value)
            } else {
                fields[key] = .null
            }
        }
        return SyncRecord(entity: entity, syncID: syncID, fields: fields)
    }

    private func applyRemote(_ records: [SyncRecord], deletions: [(SyncEntity, String)]) {
        let batch = deferred + records
        guard !batch.isEmpty || !deletions.isEmpty else { return }
        do {
            let result = try repository.apply(batch, deletions: deletions)
            deferred = result.deferred
        } catch {
            report(.failed(error.localizedDescription))
        }
    }

    private func cacheSystemFields(of record: CKRecord) {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        systemFields[record.recordID.recordName] = coder.encodedData
    }

    private static func unarchive(_ data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    // MARK: Persistence

    private static var directory: URL {
        let dir = (try? AppPaths.databaseDirectory()) ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("CloudSync", isDirectory: true)
    }

    private static var stateURL: URL { directory.appendingPathComponent("engine-state.plist") }
    private static var systemFieldsURL: URL { directory.appendingPathComponent("system-fields.plist") }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            // Losing the cache only costs a re-fetch; never crash the app over it.
        }
    }
}
