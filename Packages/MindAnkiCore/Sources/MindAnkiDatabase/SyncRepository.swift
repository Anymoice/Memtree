import Foundation
import GRDB
import MindAnkiModels

// Database side of iCloud sync (CloudKit `CKSyncEngine` lives in the app target).
//
// * Every synced row has a stable `sync_id` (→ `CKRecord.ID.recordName`).
// * Local edits are captured by triggers into `sync_outbox` (see SchemaV2.sql);
//   the app drains it with `pendingChanges` → `record(for:syncID:)` → `markSent`.
// * Server changes come back through `apply(_:deletions:)`, which runs with the
//   outbox triggers suppressed, resolves foreign keys through parent sync ids and
//   resolves conflicts last-writer-wins on `updated_at`.

// MARK: - Public types

/// Synced entity kinds, declared in dependency order (parents first).
public enum SyncEntity: String, CaseIterable, Sendable, Codable, Hashable {
    case folder
    case document
    case node
    case card
    case reviewLog

    /// CloudKit record type name.
    public var recordType: String {
        switch self {
        case .folder: "Folder"
        case .document: "Document"
        case .node: "OutlineNode"
        case .card: "Flashcard"
        case .reviewLog: "ReviewLog"
        }
    }

    public init?(recordType: String) {
        guard let match = Self.allCases.first(where: { $0.recordType == recordType }) else { return nil }
        self = match
    }

    /// Position in the parent → child order (`folder` = 0 … `reviewLog` = 4).
    public var dependencyOrder: Int { Self.allCases.firstIndex(of: self)! }

    /// Entities in the order records must be applied (parents before children).
    public static var dependencyOrdered: [SyncEntity] { allCases }

    /// Backing SQLite table.
    public var tableName: String {
        switch self {
        case .folder: "folders"
        case .document: "documents"
        case .node: "outline_nodes"
        case .card: "flashcards"
        case .reviewLog: "review_logs"
        }
    }
}

/// A CloudKit-compatible field value.
public enum SyncValue: Sendable, Hashable, Codable {
    case text(String)
    case int(Int64)
    case double(Double)
    case date(Date)
    case null

    public var isNull: Bool { if case .null = self { true } else { false } }

    public var textValue: String? {
        if case .text(let s) = self { return s }
        return nil
    }

    public var intValue: Int64? {
        switch self {
        case .int(let i): i
        case .double(let d) where d.isFinite: Int64(d)
        default: nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): d
        case .int(let i): Double(i)
        case .date(let date): date.timeIntervalSince1970
        default: nil
        }
    }

    public var dateValue: Date? {
        switch self {
        case .date(let d): d
        case .double(let d): Date(timeIntervalSince1970: d)
        case .int(let i): Date(timeIntervalSince1970: Double(i))
        default: nil
        }
    }
}

/// One synced row, with foreign keys expressed as the parents' sync ids
/// (`parent_sync_id`, `folder_sync_id`, `document_sync_id`, `node_sync_id`,
/// `card_sync_id`). Local row ids never appear.
public struct SyncRecord: Sendable, Hashable, Codable {
    public var entity: SyncEntity
    public var syncID: String
    public var fields: [String: SyncValue]

    public init(entity: SyncEntity, syncID: String, fields: [String: SyncValue]) {
        self.entity = entity
        self.syncID = syncID
        self.fields = fields
    }

    public var id: SyncRecordID { SyncRecordID(entity: entity, syncID: syncID) }

    public subscript(_ key: String) -> SyncValue {
        get { fields[key] ?? .null }
        set { fields[key] = newValue }
    }

    /// Last-writer-wins clock (`nil` for immutable review logs).
    public var updatedAt: Date? { self["updated_at"].dateValue }
}

/// Identity of a synced record.
public struct SyncRecordID: Sendable, Hashable, Codable {
    public var entity: SyncEntity
    public var syncID: String

    public init(entity: SyncEntity, syncID: String) {
        self.entity = entity
        self.syncID = syncID
    }
}

public enum SyncOperation: String, Sendable, Codable, Hashable {
    case upsert
    case delete
}

/// A pending local change from the outbox.
public struct SyncChange: Sendable, Hashable {
    public var entity: SyncEntity
    public var syncID: String
    public var op: SyncOperation
    public var changedAt: Date
    /// Outbox sequence number; `markSent` only clears the row if it is unchanged.
    public var sequence: Int64

    public init(entity: SyncEntity, syncID: String, op: SyncOperation, changedAt: Date, sequence: Int64) {
        self.entity = entity
        self.syncID = syncID
        self.op = op
        self.changedAt = changedAt
        self.sequence = sequence
    }

    public var recordID: SyncRecordID { SyncRecordID(entity: entity, syncID: syncID) }
}

/// Outcome of `SyncRepository.apply`.
public struct SyncApplyResult: Sendable, Hashable {
    /// Inserted or updated locally.
    public var applied: [SyncRecordID] = []
    /// Ignored because the local row is newer (last-writer-wins); the local
    /// version is (re-)queued for upload.
    public var skipped: [SyncRecordID] = []
    /// Parent not present yet — hand these back to `apply` later.
    public var deferred: [SyncRecord] = []
    /// Rows removed by remote deletions (explicitly named ones only, not cascades).
    public var deleted: [SyncRecordID] = []
    /// Records rejected by the database (malformed / constraint violations).
    public var failed: [SyncRecordID: String] = [:]

    public init() {}
}

public enum SyncError: Error, CustomStringConvertible, Sendable {
    case missingField(SyncEntity, String)
    case invalidValue(SyncEntity, String)

    public var description: String {
        switch self {
        case .missingField(let e, let f): "\(e.recordType): missing field \(f)"
        case .invalidValue(let e, let f): "\(e.recordType): invalid value for \(f)"
        }
    }
}

/// Deletion tombstone stored inside portable cloud sync snapshots (e.g. Baidu Netdisk).
public struct SyncTombstone: Sendable, Hashable, Codable {
    public var entity: SyncEntity
    public var syncID: String
    public var deletedAt: Date

    public init(entity: SyncEntity, syncID: String, deletedAt: Date) {
        self.entity = entity
        self.syncID = syncID
        self.deletedAt = deletedAt
    }

    public var recordID: SyncRecordID { SyncRecordID(entity: entity, syncID: syncID) }
}

/// Digest entry for one local media file (image/audio) enabling incremental delta sync across devices.
public struct MediaAssetDigest: Sendable, Hashable, Codable {
    public var filename: String
    public var sha1: String
    public var byteSize: Int64

    public init(filename: String, sha1: String, byteSize: Int64) {
        self.filename = filename
        self.sha1 = sha1
        self.byteSize = byteSize
    }
}

/// Portable daily writing-statistics record keyed by study day and optional document `sync_id`.
public struct SyncWritingStat: Sendable, Hashable, Codable {
    public var dayStart: Double
    public var documentSyncID: String?
    public var typedChars: Int
    public var updatedAt: Double

    public init(dayStart: Double, documentSyncID: String?, typedChars: Int, updatedAt: Double) {
        self.dayStart = dayStart
        self.documentSyncID = documentSyncID
        self.typedChars = typedChars
        self.updatedAt = updatedAt
    }
}

/// Portable, conflict-merging database snapshot used by multi-channel sync (WebDAV, iCloud Drive).
public struct SyncSnapshot: Sendable, Hashable, Codable {
    public var formatVersion: Int
    public var exportedAt: Date
    public var records: [SyncRecord]
    public var tombstones: [SyncTombstone]
    public var appSettings: [String: String]?
    /// Optional SHA-1 manifest of local media files for incremental multi-channel media sync (v0.14.0+).
    public var mediaManifest: [MediaAssetDigest]?
    /// Daily paste-filtered writing statistics across devices (v0.15.0+).
    public var writingStats: [SyncWritingStat]?

    public init(
        formatVersion: Int = 1,
        exportedAt: Date = .now,
        records: [SyncRecord],
        tombstones: [SyncTombstone] = [],
        appSettings: [String: String]? = nil,
        mediaManifest: [MediaAssetDigest]? = nil,
        writingStats: [SyncWritingStat]? = nil
    ) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.records = records
        self.tombstones = tombstones
        self.appSettings = appSettings
        self.mediaManifest = mediaManifest
        self.writingStats = writingStats
    }
}

// MARK: - Repository

public struct SyncRepository: Sendable {
    public typealias ApplyResult = SyncApplyResult

    let database: AppDatabase

    public init(_ database: AppDatabase) { self.database = database }

    // MARK: Outbox

    /// Pending local changes: upserts parents-first, then deletions children-first.
    public func pendingChanges(limit: Int = 400) throws -> [SyncChange] {
        try database.reader.read { try Self.pendingChanges($0, limit: limit) }
    }

    public static func pendingChanges(_ db: Database, limit: Int = 400) throws -> [SyncChange] {
        let rank = SyncEntity.allCases.map { "WHEN '\($0.rawValue)' THEN \($0.dependencyOrder)" }.joined(separator: " ")
        let rows = try Row.fetchAll(db, sql: """
            SELECT entity, sync_id, op, changed_at, seq FROM sync_outbox
            ORDER BY CASE op WHEN 'upsert' THEN 0 ELSE 1 END,
                     CASE op WHEN 'upsert' THEN (CASE entity \(rank) END) ELSE -(CASE entity \(rank) END) END,
                     seq
            LIMIT ?
            """, arguments: [max(0, limit)])
        return rows.compactMap { row in
            guard let entity = SyncEntity(rawValue: row["entity"]),
                  let op = SyncOperation(rawValue: row["op"]) else { return nil }
            return SyncChange(
                entity: entity, syncID: row["sync_id"], op: op,
                changedAt: Date(timeIntervalSince1970: row["changed_at"]), sequence: row["seq"]
            )
        }
    }

    /// Number of rows waiting in the outbox.
    public func pendingCount() throws -> Int {
        try database.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_outbox") ?? 0 }
    }

    /// Acknowledges sent changes. A row is only removed if it was not modified
    /// again since it was read (same sequence number).
    public func markSent(_ changes: [SyncChange]) throws {
        guard !changes.isEmpty else { return }
        try database.writer.write { db in
            for change in changes {
                try db.execute(
                    sql: "DELETE FROM sync_outbox WHERE entity = ? AND sync_id = ? AND seq = ?",
                    arguments: [change.entity.rawValue, change.syncID, change.sequence]
                )
            }
        }
    }

    /// Queues every synced row for upload (first enable of iCloud / account change).
    /// Pending deletions are kept.
    public func resetOutboxForFullUpload() throws {
        try database.writer.write { db in
            let base = try Int64.fetchOne(db, sql: "SELECT IFNULL(MAX(seq), 0) FROM sync_outbox") ?? 0
            let now = Date().timeIntervalSince1970
            for entity in SyncEntity.dependencyOrdered {
                try db.execute(sql: """
                    INSERT OR REPLACE INTO sync_outbox (entity, sync_id, op, changed_at, seq)
                    SELECT ?, sync_id, 'upsert', ?, ? + id FROM \(entity.tableName) WHERE sync_id IS NOT NULL
                    """, arguments: [entity.rawValue, now, base])
            }
        }
    }

    // MARK: Portable Cloud Snapshot (Baidu Netdisk / File Sync)

    /// Exports every live row across all synced tables in parent-first dependency order,
    /// together with local deletion tombstones, without mutating `sync_outbox`.
    public func exportSnapshot(now: Date = .now) throws -> SyncSnapshot {
        try database.reader.read { db in
            try Self.exportSnapshot(db, now: now)
        }
    }

    public static func exportSnapshot(_ db: Database, now: Date = .now) throws -> SyncSnapshot {
        var all: [SyncRecord] = []
        for entity in SyncEntity.dependencyOrdered {
            let syncIDs = try String.fetchAll(
                db,
                sql: "SELECT sync_id FROM \(entity.tableName) WHERE sync_id IS NOT NULL ORDER BY id"
            )
            for sid in syncIDs {
                if let rec = try record(db, for: entity, syncID: sid) {
                    all.append(rec)
                }
            }
        }
        let delRows = try Row.fetchAll(
            db,
            sql: "SELECT entity, sync_id, changed_at FROM sync_outbox WHERE op = 'delete'"
        )
        let tombstones: [SyncTombstone] = delRows.compactMap { row in
            guard let entity = SyncEntity(rawValue: row["entity"]) else { return nil }
            return SyncTombstone(
                entity: entity,
                syncID: row["sync_id"],
                deletedAt: Date(timeIntervalSince1970: row["changed_at"])
            )
        }
        let syncedSettingKeys = [
            SettingsRepository.Key.homeTodoItems.rawValue,
            SettingsRepository.Key.homeCountdownGoal.rawValue,
            SettingsRepository.Key.userProfile.rawValue,
            SettingsRepository.Key.userCheckIn.rawValue,
            SettingsRepository.Key.syncedPreferences.rawValue,
            SettingsRepository.Key.fsrsParameters.rawValue,
            SettingsRepository.Key.rolloverHour.rawValue,
        ]
        var settingsMap: [String: String] = [:]
        for key in syncedSettingKeys {
            if let val = try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = ?", arguments: [key]) {
                settingsMap[key] = val
            }
        }
        let statRows = try Row.fetchAll(db, sql: """
            SELECT ws.day_start, d.sync_id AS doc_sync_id, ws.typed_chars, ws.updated_at
            FROM writing_stats ws
            LEFT JOIN documents d ON d.id = ws.document_id
            ORDER BY ws.day_start, ws.document_id
            """)
        let writingStats: [SyncWritingStat] = statRows.map { row in
            SyncWritingStat(
                dayStart: row["day_start"],
                documentSyncID: row["doc_sync_id"],
                typedChars: row["typed_chars"],
                updatedAt: row["updated_at"]
            )
        }
        return SyncSnapshot(
            exportedAt: now,
            records: all,
            tombstones: tombstones,
            appSettings: settingsMap.isEmpty ? nil : settingsMap,
            writingStats: writingStats.isEmpty ? nil : writingStats
        )
    }

    /// Bidirectionally merges a remote `SyncSnapshot` into the local SQLite database using
    /// Last-Writer-Wins timestamps and returns the unified `SyncSnapshot` ready for re-upload.
    public func mergeSnapshot(_ remote: SyncSnapshot?, now: Date = .now) throws -> (snapshot: SyncSnapshot, applied: SyncApplyResult) {
        try database.writer.write { db in
            let localBefore = try Self.exportSnapshot(db, now: now)
            var localDeleteMap: [SyncRecordID: Date] = [:]
            for t in localBefore.tombstones {
                localDeleteMap[t.recordID] = t.deletedAt
            }
            var localRecordClock: [SyncRecordID: Date] = [:]
            for r in localBefore.records {
                if let u = r.updatedAt ?? r["created_at"].dateValue ?? r["reviewed_at"].dateValue {
                    localRecordClock[r.id] = u
                }
            }

            var applyResult = SyncApplyResult()
            var mergedTombstoneMap = localDeleteMap

            if let remote {
                for rt in remote.tombstones {
                    if let prev = mergedTombstoneMap[rt.recordID] {
                        if rt.deletedAt > prev { mergedTombstoneMap[rt.recordID] = rt.deletedAt }
                    } else {
                        mergedTombstoneMap[rt.recordID] = rt.deletedAt
                    }
                }

                // Filter out remote records that were deleted more recently locally or remotely.
                let survivingRemoteRecords = remote.records.filter { rec in
                    guard let deletedAt = mergedTombstoneMap[rec.id] else { return true }
                    let recClock = rec.updatedAt ?? rec["created_at"].dateValue ?? rec["reviewed_at"].dateValue ?? .distantPast
                    return recClock > deletedAt
                }

                // Only apply remote deletions that outdate the local row's updated_at.
                let effectiveDeletions: [(SyncEntity, String)] = remote.tombstones.compactMap { rt in
                    if let localClock = localRecordClock[rt.recordID], localClock > rt.deletedAt {
                        return nil
                    }
                    return (rt.entity, rt.syncID)
                }

                applyResult = try Self.apply(db, survivingRemoteRecords, deletions: effectiveDeletions)

                // Merge portable app settings with semantic conflict-free resolvers where applicable.
                if let remoteSettings = remote.appSettings {
                    for (k, v) in remoteSettings {
                        let localVal = try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = ?", arguments: [k])
                        let resolvedValue: String? = Self.mergeSettingValue(
                            key: k,
                            local: localVal,
                            remote: v,
                            remoteIsNewer: remote.exportedAt >= localBefore.exportedAt
                        )
                        if let resolvedValue {
                            try db.execute(
                                sql: "INSERT INTO app_settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                                arguments: [k, resolvedValue]
                            )
                        }
                    }
                }

                // Merge daily writing statistics (take max typed_chars per (day_start, document_id)).
                if let remoteStats = remote.writingStats {
                    for stat in remoteStats {
                        let docID: RowID
                        if let docSyncID = stat.documentSyncID,
                           let found = try RowID.fetchOne(db, sql: "SELECT id FROM documents WHERE sync_id = ?", arguments: [docSyncID]) {
                            docID = found
                        } else {
                            docID = 0
                        }
                        try db.execute(sql: """
                            INSERT INTO writing_stats (day_start, document_id, typed_chars, updated_at)
                            VALUES (?, ?, ?, ?)
                            ON CONFLICT(day_start, document_id) DO UPDATE SET
                                typed_chars = MAX(writing_stats.typed_chars, excluded.typed_chars),
                                updated_at = MAX(writing_stats.updated_at, excluded.updated_at)
                            """, arguments: [stat.dayStart, docID, max(0, stat.typedChars), stat.updatedAt])
                    }
                }
            }

            let after = try Self.exportSnapshot(db, now: now)
            let liveIDs = Set(after.records.map(\.id))
            let retentionCutoff = now.addingTimeInterval(-90 * 86_400)
            let finalTombstones: [SyncTombstone] = mergedTombstoneMap
                .filter { !liveIDs.contains($0.key) && $0.value >= retentionCutoff }
                .map { SyncTombstone(entity: $0.key.entity, syncID: $0.key.syncID, deletedAt: $0.value) }
                .sorted {
                    if $0.entity.dependencyOrder != $1.entity.dependencyOrder {
                        return $0.entity.dependencyOrder < $1.entity.dependencyOrder
                    }
                    return $0.syncID < $1.syncID
                }

            let unified = SyncSnapshot(
                exportedAt: now,
                records: after.records,
                tombstones: finalTombstones,
                appSettings: after.appSettings,
                writingStats: after.writingStats
            )
            return (unified, applyResult)
        }
    }

    private static func mergeSettingValue(
        key: String,
        local: String?,
        remote: String,
        remoteIsNewer: Bool
    ) -> String? {
        guard let local else { return remote }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        // 1. Check-in state: union of all checked dates & max daily usage seconds.
        if key == SettingsRepository.Key.userCheckIn.rawValue,
           let localState = try? decoder.decode(CheckInState.self, from: Data(local.utf8)),
           let remoteState = try? decoder.decode(CheckInState.self, from: Data(remote.utf8)) {
            let merged = CheckInState.merge(localState, remoteState)
            if let data = try? encoder.encode(merged) {
                return String(decoding: data, as: UTF8.self)
            }
        }

        // 2. User profile: pick whichever has the newer updatedAt timestamp.
        if key == SettingsRepository.Key.userProfile.rawValue,
           let localProfile = try? decoder.decode(UserProfile.self, from: Data(local.utf8)),
           let remoteProfile = try? decoder.decode(UserProfile.self, from: Data(remote.utf8)) {
            return remoteProfile.updatedAt >= localProfile.updatedAt ? remote : local
        }

        // 3. Home Todos: union by UUID, taking latest updatedAt per item.
        if key == SettingsRepository.Key.homeTodoItems.rawValue,
           let localTodos = try? decoder.decode([HomeTodoItem].self, from: Data(local.utf8)),
           let remoteTodos = try? decoder.decode([HomeTodoItem].self, from: Data(remote.utf8)) {
            var byID: [UUID: HomeTodoItem] = [:]
            for item in localTodos { byID[item.id] = item }
            for item in remoteTodos {
                if let existing = byID[item.id] {
                    if item.updatedAt > existing.updatedAt {
                        byID[item.id] = item
                    }
                } else {
                    byID[item.id] = item
                }
            }
            let merged = byID.values.sorted { $0.createdAt > $1.createdAt }
            if let data = try? encoder.encode(merged) {
                return String(decoding: data, as: UTF8.self)
            }
        }

        return remoteIsNewer ? remote : nil
    }

    /// Atomically rolls back the entire local SQLite knowledge base to an archived `SyncSnapshot`
    /// while keeping the `DatabasePool` and SwiftUI `ValueObservation` streams live.
    @discardableResult
    public func restoreSnapshot(_ snapshot: SyncSnapshot) throws -> SyncApplyResult {
        try database.writer.write { db in
            try db.execute(sql: "UPDATE sync_flags SET applying_remote = 1 WHERE id = 1")
            defer { try? db.execute(sql: "UPDATE sync_flags SET applying_remote = 0 WHERE id = 1") }
            for entity in SyncEntity.dependencyOrdered.reversed() {
                try db.execute(sql: "DELETE FROM \(entity.tableName)")
            }
            try db.execute(sql: "DELETE FROM sync_aliases")
            try db.execute(sql: "DELETE FROM sync_outbox")
            try db.execute(sql: "DELETE FROM writing_stats")
            let result = try Self.apply(db, snapshot.records, deletions: [])
            if let settings = snapshot.appSettings {
                for (k, v) in settings {
                    try db.execute(
                        sql: "INSERT INTO app_settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        arguments: [k, v]
                    )
                }
            }
            if let stats = snapshot.writingStats {
                for stat in stats {
                    let docID: RowID
                    if let docSyncID = stat.documentSyncID,
                       let found = try RowID.fetchOne(db, sql: "SELECT id FROM documents WHERE sync_id = ?", arguments: [docSyncID]) {
                        docID = found
                    } else {
                        docID = 0
                    }
                    try db.execute(sql: """
                        INSERT OR REPLACE INTO writing_stats (day_start, document_id, typed_chars, updated_at)
                        VALUES (?, ?, ?, ?)
                        """, arguments: [stat.dayStart, docID, max(0, stat.typedChars), stat.updatedAt])
                }
            }
            // Re-queue restored records so optional cloud sync converges cleanly if enabled.
            let now = Date().timeIntervalSince1970
            for entity in SyncEntity.dependencyOrdered {
                try db.execute(sql: """
                    INSERT OR REPLACE INTO sync_outbox (entity, sync_id, op, changed_at, seq)
                    SELECT ?, sync_id, 'upsert', ?, id FROM \(entity.tableName) WHERE sync_id IS NOT NULL
                    """, arguments: [entity.rawValue, now])
            }
            return result
        }
    }

    // MARK: Lookup

    /// Snapshot of one row as a sync record, or `nil` if it no longer exists.
    public func record(for entity: SyncEntity, syncID: String) throws -> SyncRecord? {
        try database.reader.read { try Self.record($0, for: entity, syncID: syncID) }
    }

    /// Records for a batch of changes (deletions and vanished rows are omitted).
    public func records(for changes: [SyncChange]) throws -> [SyncRecord] {
        try database.reader.read { db in
            try changes.filter { $0.op == .upsert }.compactMap { try Self.record(db, for: $0.entity, syncID: $0.syncID) }
        }
    }

    /// Local row id ⇄ sync id helpers for the app layer.
    public func syncID(for entity: SyncEntity, rowID: RowID) throws -> String? {
        try database.reader.read {
            try String.fetchOne($0, sql: "SELECT sync_id FROM \(entity.tableName) WHERE id = ?", arguments: [rowID])
        }
    }

    public func rowID(for entity: SyncEntity, syncID: String) throws -> RowID? {
        try database.reader.read { try Self.localID($0, entity, syncID) }
    }

    public static func record(_ db: Database, for entity: SyncEntity, syncID: String) throws -> SyncRecord? {
        let sql: String
        let text: [String], ints: [String], doubles: [String], dates: [String]
        switch entity {
        case .folder:
            sql = """
                SELECT f.*, p.sync_id AS parent_sync_id FROM folders f
                LEFT JOIN folders p ON p.id = f.parent_id WHERE f.sync_id = ?
                """
            text = ["name", "parent_sync_id", "color"]; ints = []; doubles = ["sort_order"]
            dates = ["created_at", "updated_at", "deleted_at"]
        case .document:
            sql = """
                SELECT d.*, f.sync_id AS folder_sync_id FROM documents d
                LEFT JOIN folders f ON f.id = d.folder_id WHERE d.sync_id = ?
                """
            text = ["title", "folder_sync_id", "map_structure", "map_theme", "map_edge",
                    "map_node_shape", "map_background_hex",
                    "map_rainbow_scheme", "map_branch_color_mode", "map_layout_mode", "map_line_finish",
                    "map_relations_json", "map_groups_json"]
            ints = ["daily_new_limit", "is_card_deck", "map_uniform_width", "map_compact", "map_show_notes", "is_locked"]; doubles = ["sort_order"]
            dates = ["created_at", "updated_at", "deleted_at"]
        case .node:
            sql = """
                SELECT n.*, d.sync_id AS document_sync_id, p.sync_id AS parent_sync_id FROM outline_nodes n
                JOIN documents d ON d.id = n.document_id
                LEFT JOIN outline_nodes p ON p.id = n.parent_id WHERE n.sync_id = ?
                """
            text = ["document_sync_id", "parent_sync_id", "content", "note", "qa_card_mode", "text_color", "highlight", "numbering", "markers",
                    "rich_front_html", "rich_back_html", "rich_css", "card_template_json", "link_url", "link_title", "table_json"]
            ints = ["is_collapsed", "heading", "heading_level", "text_style", "is_done", "custom_width", "is_todo"]; doubles = ["sort_order"]
            dates = ["created_at", "updated_at"]
        case .card:
            sql = """
                SELECT c.*, n.sync_id AS node_sync_id FROM flashcards c
                JOIN outline_nodes n ON n.id = c.node_id WHERE c.sync_id = ?
                """
            text = ["node_sync_id", "card_type", "state", "last_grade"]
            ints = ["cloze_index", "is_suspended", "is_starred", "flag", "is_familiar", "elapsed_days", "scheduled_days", "learning_steps", "reps", "lapses"]
            doubles = ["stability", "difficulty"]
            dates = ["due_at", "last_review_at", "created_at", "updated_at"]
        case .reviewLog:
            sql = """
                SELECT l.*, c.sync_id AS card_sync_id FROM review_logs l
                LEFT JOIN flashcards c ON c.id = l.card_id WHERE l.sync_id = ?
                """
            text = ["card_sync_id", "state_before"]
            ints = ["rating", "elapsed_days", "scheduled_days", "review_duration_ms"]
            doubles = ["stability_before", "difficulty_before"]
            dates = ["reviewed_at"]
        }
        guard let row = try Row.fetchOne(db, sql: sql, arguments: [syncID]) else { return nil }
        var fields: [String: SyncValue] = [:]
        for key in text { fields[key] = (row[key] as String?).map(SyncValue.text) ?? .null }
        for key in ints { fields[key] = (row[key] as Int64?).map(SyncValue.int) ?? .null }
        for key in doubles { fields[key] = (row[key] as Double?).map(SyncValue.double) ?? .null }
        for key in dates {
            fields[key] = (row[key] as Double?).map { .date(Date(timeIntervalSince1970: $0)) } ?? .null
        }
        return SyncRecord(entity: entity, syncID: syncID, fields: fields)
    }

    // MARK: Apply remote changes

    /// Applies server records and deletions in one write transaction with the
    /// outbox suppressed. Records whose parent is missing are returned in
    /// `deferred`; retry them with a later batch.
    @discardableResult
    public func apply(_ records: [SyncRecord], deletions: [(SyncEntity, String)] = []) throws -> SyncApplyResult {
        try database.writer.write { db in try Self.apply(db, records, deletions: deletions) }
    }

    public static func apply(_ db: Database, _ records: [SyncRecord], deletions: [(SyncEntity, String)] = []) throws -> SyncApplyResult {
        try db.execute(sql: "UPDATE sync_flags SET applying_remote = 1 WHERE id = 1")
        var result = SyncApplyResult()

        // Last occurrence of a record wins; then parents before children.
        var latest: [SyncRecordID: Int] = [:]
        for (index, record) in records.enumerated() { latest[record.id] = index }
        var pending = records.enumerated()
            .filter { latest[$0.element.id] == $0.offset }
            .map(\.element)
            .sorted { $0.entity.dependencyOrder < $1.entity.dependencyOrder }

        // Cards projected by `CardSync` during this call: never uploaded, so a
        // remote card for the same slot simply takes them over.
        var generatedCards = Set<RowID>()

        // Multi-pass so a child listed before its parent (same entity) still lands.
        var progress = true
        while progress, !pending.isEmpty {
            progress = false
            var retry: [SyncRecord] = []
            for record in pending {
                var outcome = Outcome.deferred
                let generatedBefore = generatedCards
                do {
                    try db.inSavepoint {
                        outcome = try applyOne(db, record, generatedCards: &generatedCards)
                        return outcome == .deferred ? .rollback : .commit
                    }
                } catch {
                    generatedCards = generatedBefore
                    result.failed[record.id] = String(describing: error)
                    progress = true
                    continue
                }
                switch outcome {
                case .applied: result.applied.append(record.id); progress = true
                case .skipped: result.skipped.append(record.id); progress = true
                case .deferred: retry.append(record)
                }
            }
            pending = retry
        }
        result.deferred = pending

        // Deletions children-first; FK cascades take care of descendants.
        let orderedDeletions = deletions.sorted { $0.0.dependencyOrder > $1.0.dependencyOrder }
        for (entity, syncID) in orderedDeletions {
            try db.execute(sql: "DELETE FROM \(entity.tableName) WHERE sync_id = ?", arguments: [syncID])
            if db.changesCount > 0 { result.deleted.append(SyncRecordID(entity: entity, syncID: syncID)) }
            try db.execute(sql: "DELETE FROM sync_outbox WHERE entity = ? AND sync_id = ?", arguments: [entity.rawValue, syncID])
        }
        if !deletions.isEmpty {
            // Pending uploads of rows that vanished through cascades are moot.
            for entity in SyncEntity.allCases {
                try db.execute(sql: """
                    DELETE FROM sync_outbox WHERE entity = ? AND op = 'upsert'
                      AND sync_id NOT IN (SELECT sync_id FROM \(entity.tableName) WHERE sync_id IS NOT NULL)
                    """, arguments: [entity.rawValue])
            }
        }

        try db.execute(sql: "UPDATE sync_flags SET applying_remote = 0 WHERE id = 1")
        return result
    }

    // MARK: - Internals

    enum Outcome: Equatable { case applied, skipped, deferred }

    enum Parent: Equatable {
        case absent           // no parent (root)
        case found(RowID)
        case missing          // referenced but not (yet) present locally

        var rowID: RowID? { if case .found(let id) = self { id } else { nil } }
    }

    static func localID(_ db: Database, _ entity: SyncEntity, _ syncID: String) throws -> RowID? {
        try RowID.fetchOne(db, sql: "SELECT id FROM \(entity.tableName) WHERE sync_id = ?", arguments: [syncID])
    }

    /// Resolves a parent reference, following merge aliases.
    static func resolve(_ db: Database, _ entity: SyncEntity, _ value: SyncValue) throws -> Parent {
        guard let syncID = value.textValue, !syncID.isEmpty else { return .absent }
        if let id = try localID(db, entity, syncID) { return .found(id) }
        if let canonical = try String.fetchOne(
            db, sql: "SELECT sync_id FROM sync_aliases WHERE entity = ? AND alias = ?",
            arguments: [entity.rawValue, syncID]),
           let id = try localID(db, entity, canonical) {
            return .found(id)
        }
        return .missing
    }

    /// Queues an op from inside `apply` (bypasses the suppressed triggers).
    static func enqueue(_ db: Database, _ entity: SyncEntity, _ syncID: String, _ op: SyncOperation, replace: Bool = true) throws {
        try db.execute(sql: """
            INSERT OR \(replace ? "REPLACE" : "IGNORE") INTO sync_outbox (entity, sync_id, op, changed_at, seq)
            VALUES (?, ?, ?, ?, (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
            """, arguments: [entity.rawValue, syncID, op.rawValue, Date().timeIntervalSince1970])
    }

    /// `true` if making `newParent` the parent of `id` would create a cycle.
    static func wouldCycle(_ db: Database, table: String, id: RowID, newParent: RowID) throws -> Bool {
        if id == newParent { return true }
        let hits = try Int.fetchOne(db, sql: """
            WITH RECURSIVE anc(x) AS (
                SELECT ?
                UNION
                SELECT t.parent_id FROM \(table) t JOIN anc ON t.id = anc.x WHERE t.parent_id IS NOT NULL
            )
            SELECT COUNT(*) FROM anc WHERE x = ?
            """, arguments: [newParent, id]) ?? 0
        return hits > 0
    }

    /// LWW: remote wins ties so re-applying the same record is idempotent.
    static func remoteWins(remote: Double?, local: Double?) -> Bool {
        guard let remote, let local else { return true }
        return remote >= local
    }

    static func applyOne(_ db: Database, _ r: SyncRecord, generatedCards: inout Set<RowID>) throws -> Outcome {
        switch r.entity {
        case .folder: try applyFolder(db, r)
        case .document: try applyDocument(db, r)
        case .node: try applyNode(db, r, generatedCards: &generatedCards)
        case .card: try applyCard(db, r, generatedCards: &generatedCards)
        case .reviewLog: try applyReviewLog(db, r)
        }
    }

    static func applyFolder(_ db: Database, _ r: SyncRecord) throws -> Outcome {
        let parent = try resolve(db, .folder, r["parent_sync_id"])
        if parent == .missing { return .deferred }
        let name = try r.requiredText("name")
        let sortOrder = r["sort_order"].doubleValue ?? 0
        let createdAt = try r.requiredTime("created_at")
        let updatedAt = r["updated_at"].doubleValue ?? createdAt
        let deletedAt = r["deleted_at"].doubleValue
        let color = r["color"].textValue.flatMap(NodeColor.init(rawValue:))?.rawValue

        if let local = try Row.fetchOne(db, sql: "SELECT id, parent_id, updated_at FROM folders WHERE sync_id = ?", arguments: [r.syncID]) {
            let id: RowID = local["id"]
            guard remoteWins(remote: updatedAt, local: local["updated_at"]) else {
                try enqueue(db, .folder, r.syncID, .upsert, replace: false)
                return .skipped
            }
            var parentID = parent.rowID
            if let p = parentID, try wouldCycle(db, table: "folders", id: id, newParent: p) { parentID = local["parent_id"] }
            try db.execute(sql: """
                UPDATE folders SET parent_id = ?, name = ?, color = ?, sort_order = ?, created_at = ?, updated_at = ?, deleted_at = ? WHERE id = ?
                """, arguments: [parentID, name, color, sortOrder, createdAt, updatedAt, deletedAt, id])
        } else {
            try db.execute(sql: """
                INSERT INTO folders (parent_id, name, color, sort_order, created_at, updated_at, deleted_at, sync_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [parent.rowID, name, color, sortOrder, createdAt, updatedAt, deletedAt, r.syncID])
        }
        return .applied
    }

    static func applyDocument(_ db: Database, _ r: SyncRecord) throws -> Outcome {
        let folder = try resolve(db, .folder, r["folder_sync_id"])
        if folder == .missing { return .deferred }
        let title = try r.requiredText("title")
        let sortOrder = r["sort_order"].doubleValue ?? 0
        let limit = r["daily_new_limit"].intValue ?? Int64(Document.defaultDailyNewLimit)
        // Presentation fields are absent in records from pre-v3 / pre-v8 / pre-v9 peers → defaults.
        let structure = r["map_structure"].textValue.map(MapStructure.compatible(rawValue:)) ?? .balanced
        let theme = r["map_theme"].textValue.map(MapTheme.compatible(rawValue:)) ?? .mistSlate
        let edge = r["map_edge"].textValue.map(MapEdgeStyle.compatible(rawValue:)) ?? .elbow
        let nodeShape = r["map_node_shape"].textValue.map(MapNodeShape.compatible(rawValue:)) ?? .roundedRect
        let backgroundHex = HexColorValidator.normalize(r["map_background_hex"].textValue)
        let showNotes = (r["map_show_notes"].intValue ?? 1) != 0
        let rainbowScheme = r["map_rainbow_scheme"].textValue.map(MapRainbowScheme.compatible(rawValue:)) ?? .none
        let branchColorMode = r["map_branch_color_mode"].textValue.map(MapBranchColorMode.compatible(rawValue:)) ?? .tinted
        let layoutMode = r["map_layout_mode"].textValue.map(MapLayoutMode.compatible(rawValue:)) ?? .tidy
        let lineFinish = r["map_line_finish"].textValue.map(MapLineFinishStyle.compatible(rawValue:)) ?? .none
        let uniformWidth = (r["map_uniform_width"].intValue ?? 0) != 0
        let compact = (r["map_compact"].intValue ?? 0) != 0
        let relationsJson = r["map_relations_json"].textValue ?? "[]"
        let groupsJson = r["map_groups_json"].textValue ?? "[]"
        let isCardDeck = (r["is_card_deck"].intValue ?? 0) != 0
        let isLocked = (r["is_locked"].intValue ?? 0) != 0
        let createdAt = try r.requiredTime("created_at")
        let updatedAt = r["updated_at"].doubleValue ?? createdAt
        let deletedAt = r["deleted_at"].doubleValue

        if let local = try Row.fetchOne(db, sql: "SELECT id, updated_at FROM documents WHERE sync_id = ?", arguments: [r.syncID]) {
            guard remoteWins(remote: updatedAt, local: local["updated_at"]) else {
                try enqueue(db, .document, r.syncID, .upsert, replace: false)
                return .skipped
            }
            try db.execute(sql: """
                UPDATE documents SET folder_id = ?, title = ?, sort_order = ?, daily_new_limit = ?,
                       created_at = ?, updated_at = ?, deleted_at = ?, map_structure = ?, map_theme = ?, map_edge = ?,
                       map_node_shape = ?, map_background_hex = ?, map_show_notes = ?,
                       map_rainbow_scheme = ?, map_branch_color_mode = ?, map_layout_mode = ?, map_line_finish = ?,
                       map_uniform_width = ?, map_compact = ?,
                       map_relations_json = ?, map_groups_json = ?, is_card_deck = ?, is_locked = ? WHERE id = ?
                """, arguments: [folder.rowID, title, sortOrder, limit, createdAt, updatedAt, deletedAt,
                                 structure.rawValue, theme.rawValue, edge.rawValue,
                                 nodeShape.rawValue, backgroundHex, showNotes,
                                 rainbowScheme.rawValue, branchColorMode.rawValue, layoutMode.rawValue, lineFinish.rawValue,
                                 uniformWidth, compact,
                                 relationsJson, groupsJson, isCardDeck, isLocked, local["id"] as RowID])
        } else {
            try db.execute(sql: """
                INSERT INTO documents (folder_id, title, sort_order, daily_new_limit, created_at, updated_at, deleted_at, sync_id,
                                       map_structure, map_theme, map_edge,
                                       map_node_shape, map_background_hex, map_show_notes,
                                       map_rainbow_scheme, map_branch_color_mode, map_layout_mode, map_line_finish,
                                       map_uniform_width, map_compact,
                                       map_relations_json, map_groups_json, is_card_deck, is_locked)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [folder.rowID, title, sortOrder, limit, createdAt, updatedAt, deletedAt, r.syncID,
                                 structure.rawValue, theme.rawValue, edge.rawValue,
                                 nodeShape.rawValue, backgroundHex, showNotes,
                                 rainbowScheme.rawValue, branchColorMode.rawValue, layoutMode.rawValue, lineFinish.rawValue,
                                 uniformWidth, compact,
                                 relationsJson, groupsJson, isCardDeck, isLocked])
        }
        return .applied
    }

    static func applyNode(_ db: Database, _ r: SyncRecord, generatedCards: inout Set<RowID>) throws -> Outcome {
        guard case .found(let documentID) = try resolve(db, .document, r["document_sync_id"]) else {
            if r["document_sync_id"].isNull { throw SyncError.missingField(.node, "document_sync_id") }
            return .deferred
        }
        let parent = try resolve(db, .node, r["parent_sync_id"])
        if parent == .missing { return .deferred }
        let content = r["content"].textValue ?? ""
        let note = r["note"].textValue
        let collapsed = (r["is_collapsed"].intValue ?? 0) != 0
        let modeRaw = r["qa_card_mode"].textValue ?? QACardMode.none.rawValue
        guard QACardMode(rawValue: modeRaw) != nil else { throw SyncError.invalidValue(.node, "qa_card_mode") }
        let sortOrder = r["sort_order"].doubleValue ?? 0
        let createdAt = try r.requiredTime("created_at")
        let updatedAt = r["updated_at"].doubleValue ?? createdAt
        // Formatting (absent from pre-v3 / pre-v5 / pre-v7 / pre-v9 peers → defaults).
        let rawHeading = r["heading_level"].intValue ?? r["heading"].intValue ?? 0
        let headingLevel = NodeHeading.clamp(Int(rawHeading))
        let legacyHeading = min(headingLevel, 3)
        let textStyle = NodeTextStyle(rawValue: Int(r["text_style"].intValue ?? 0)).intersection([.bold, .italic, .underline, .strikethrough])
        let textColor = r["text_color"].textValue.flatMap(NodeColor.init(rawValue:))?.rawValue
        let highlight = r["highlight"].textValue.flatMap(NodeColor.init(rawValue:))?.rawValue
        let isDone = (r["is_done"].intValue ?? 0) != 0
        let customWidth = r["custom_width"].intValue.map { NodeWidth.clamp(Int($0)) }
        let numbering = (r["numbering"].textValue.flatMap(NodeNumbering.init(rawValue:)) ?? .none).rawValue
        let markers = NodeMarker.encode(NodeMarker.parse(r["markers"].textValue ?? ""))
        let richFront = r["rich_front_html"].textValue
        let richBack = r["rich_back_html"].textValue
        let richCSS = r["rich_css"].textValue
        let cardTemplateJson = r["card_template_json"].textValue
        let isTodo = (r["is_todo"].intValue ?? 0) != 0
        let linkURL = r["link_url"].textValue
        let linkTitle = r["link_title"].textValue
        let tableJson = r["table_json"].textValue

        let nodeID: RowID
        if let local = try Row.fetchOne(db, sql: "SELECT id, parent_id, updated_at FROM outline_nodes WHERE sync_id = ?", arguments: [r.syncID]) {
            nodeID = local["id"]
            guard remoteWins(remote: updatedAt, local: local["updated_at"]) else {
                try enqueue(db, .node, r.syncID, .upsert, replace: false)
                return .skipped
            }
            var parentID = parent.rowID
            if let p = parentID, try wouldCycle(db, table: "outline_nodes", id: nodeID, newParent: p) { parentID = local["parent_id"] }
            try db.execute(sql: """
                UPDATE outline_nodes SET document_id = ?, parent_id = ?, sort_order = ?, content = ?, note = ?,
                       is_collapsed = ?, qa_card_mode = ?, created_at = ?, updated_at = ?,
                       heading = ?, heading_level = ?, text_style = ?, text_color = ?, highlight = ?, is_done = ?,
                       custom_width = ?, numbering = ?, markers = ?,
                       rich_front_html = ?, rich_back_html = ?, rich_css = ?, card_template_json = ?,
                       is_todo = ?, link_url = ?, link_title = ?, table_json = ? WHERE id = ?
                """,
                arguments: [documentID, parentID, sortOrder, content, note, collapsed, modeRaw, createdAt, updatedAt,
                            legacyHeading, headingLevel, textStyle.rawValue, textColor, highlight, isDone,
                            customWidth, numbering, markers, richFront, richBack, richCSS, cardTemplateJson,
                            isTodo, linkURL, linkTitle, tableJson, nodeID])
        } else {
            try db.execute(sql: """
                INSERT INTO outline_nodes (document_id, parent_id, sort_order, content, note, is_collapsed,
                                           qa_card_mode, created_at, updated_at, sync_id,
                                           heading, heading_level, text_style, text_color, highlight, is_done,
                                           custom_width, numbering, markers,
                                           rich_front_html, rich_back_html, rich_css, card_template_json,
                                           is_todo, link_url, link_title, table_json)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [documentID, parent.rowID, sortOrder, content, note, collapsed, modeRaw, createdAt, updatedAt, r.syncID,
                                 legacyHeading, headingLevel, textStyle.rawValue, textColor, highlight, isDone,
                                 customWidth, numbering, markers, richFront, richBack, richCSS, cardTemplateJson,
                                 isTodo, linkURL, linkTitle, tableJson])
            nodeID = db.lastInsertedRowID
        }
        // Keep the card projection and #tag index consistent with the new text.
        // Locally generated cards are later merged with the remote ones per slot.
        if let node = try OutlineNode.fetchOne(db, key: nodeID) {
            let cardsSQL = "SELECT id FROM flashcards WHERE node_id = ?"
            let before = Set(try RowID.fetchAll(db, sql: cardsSQL, arguments: [nodeID]))
            try CardSync.afterEdit(db, node: node, now: Date(timeIntervalSince1970: updatedAt))
            let after = Set(try RowID.fetchAll(db, sql: cardsSQL, arguments: [nodeID]))
            generatedCards.subtract(before.subtracting(after))
            generatedCards.formUnion(after.subtracting(before))
        }
        return .applied
    }

    static let cardStateColumns = [
        "is_suspended", "is_starred", "flag", "is_familiar", "last_grade",
        "state", "due_at", "stability", "difficulty", "elapsed_days", "scheduled_days",
        "learning_steps", "reps", "lapses", "last_review_at", "created_at", "updated_at",
    ]

    static func cardStateArguments(_ r: SyncRecord) throws -> [DatabaseValue] {
        let state = r["state"].textValue ?? CardState.new.rawValue
        guard CardState(rawValue: state) != nil else { throw SyncError.invalidValue(.card, "state") }
        let createdAt = try r.requiredTime("created_at")
        let dueAt = try r.requiredTime("due_at")
        let flag = min(max(r["flag"].intValue ?? 0, 0), 7)
        let lastGrade = r["last_grade"].textValue.flatMap(CardGrade.init(rawValue:))?.rawValue
        let values: [DatabaseValue] = [
            ((r["is_suspended"].intValue ?? 0) != 0 ? Int64(1) : Int64(0)).databaseValue,
            ((r["is_starred"].intValue ?? 0) != 0 ? Int64(1) : Int64(0)).databaseValue,
            flag.databaseValue,
            ((r["is_familiar"].intValue ?? 0) != 0 ? Int64(1) : Int64(0)).databaseValue,
            lastGrade?.databaseValue ?? .null,
            state.databaseValue,
            dueAt.databaseValue,
            (r["stability"].doubleValue ?? 0).databaseValue,
            (r["difficulty"].doubleValue ?? 0).databaseValue,
            (r["elapsed_days"].intValue ?? 0).databaseValue,
            (r["scheduled_days"].intValue ?? 0).databaseValue,
            (r["learning_steps"].intValue ?? 0).databaseValue,
            (r["reps"].intValue ?? 0).databaseValue,
            (r["lapses"].intValue ?? 0).databaseValue,
            r["last_review_at"].doubleValue?.databaseValue ?? .null,
            createdAt.databaseValue,
            (r["updated_at"].doubleValue ?? createdAt).databaseValue,
        ]
        return values
    }

    static func updateCardState(_ db: Database, id: RowID, _ r: SyncRecord) throws {
        let assignments = cardStateColumns.map { "\($0) = ?" }.joined(separator: ", ")
        var values = try cardStateArguments(r)
        values.append(id.databaseValue)
        try db.execute(sql: "UPDATE flashcards SET \(assignments) WHERE id = ?", arguments: StatementArguments(values))
    }

    static func applyCard(_ db: Database, _ r: SyncRecord, generatedCards: inout Set<RowID>) throws -> Outcome {
        let remoteUpdated = r["updated_at"].doubleValue

        // 1. Known card → plain LWW on the scheduling state. Slot identity
        //    (node, cloze index, type) is owned by the local projection.
        if let local = try Row.fetchOne(db, sql: "SELECT id, updated_at FROM flashcards WHERE sync_id = ?", arguments: [r.syncID]) {
            guard remoteWins(remote: remoteUpdated, local: local["updated_at"]) else {
                try enqueue(db, .card, r.syncID, .upsert, replace: false)
                return .skipped
            }
            try updateCardState(db, id: local["id"], r)
            return .applied
        }

        guard case .found(let nodeID) = try resolve(db, .node, r["node_sync_id"]) else {
            if r["node_sync_id"].isNull { throw SyncError.missingField(.card, "node_sync_id") }
            return .deferred
        }
        guard let clozeIndex = r["cloze_index"].intValue else { throw SyncError.missingField(.card, "cloze_index") }

        // 2. Same slot generated independently on this device → merge into one card.
        if let slot = try Row.fetchOne(db, sql: """
            SELECT id, sync_id, updated_at, last_review_at FROM flashcards WHERE node_id = ? AND cloze_index = ?
            """, arguments: [nodeID, clozeIndex]) {
            let localID: RowID = slot["id"]
            let localSyncID: String = slot["sync_id"]
            if generatedCards.remove(localID) != nil {
                // Projected moments ago by this very apply → adopt the remote card wholesale.
                try db.execute(sql: "UPDATE flashcards SET sync_id = ? WHERE id = ?", arguments: [r.syncID, localID])
                try updateCardState(db, id: localID, r)
                return .applied
            }
            // Prefer the more recently *reviewed* state; a freshly generated local
            // card must never clobber real review history.
            let remoteKey = (r["last_review_at"].doubleValue ?? -.infinity, remoteUpdated ?? -.infinity)
            let localKey = ((slot["last_review_at"] as Double?) ?? -.infinity, (slot["updated_at"] as Double?) ?? -.infinity)
            let remoteBetter = remoteKey >= localKey
            if remoteBetter { try updateCardState(db, id: localID, r) }

            // Deterministic canonical id (smallest) so both devices converge.
            if r.syncID < localSyncID {
                try db.execute(sql: "UPDATE flashcards SET sync_id = ? WHERE id = ?", arguments: [r.syncID, localID])
                try db.execute(sql: "INSERT OR REPLACE INTO sync_aliases (entity, alias, sync_id) VALUES ('card', ?, ?)",
                               arguments: [localSyncID, r.syncID])
                try db.execute(sql: "DELETE FROM sync_outbox WHERE entity = 'card' AND sync_id = ?", arguments: [localSyncID])
                try enqueue(db, .card, localSyncID, .delete)
                if !remoteBetter { try enqueue(db, .card, r.syncID, .upsert) }
            } else {
                try db.execute(sql: "INSERT OR REPLACE INTO sync_aliases (entity, alias, sync_id) VALUES ('card', ?, ?)",
                               arguments: [r.syncID, localSyncID])
                // The other device adopts our id when it receives this upload.
                try enqueue(db, .card, localSyncID, .upsert)
            }
            return remoteBetter ? .applied : .skipped
        }

        // 3. New card.
        guard let documentID = try RowID.fetchOne(db, sql: "SELECT document_id FROM outline_nodes WHERE id = ?", arguments: [nodeID]) else {
            return .deferred
        }
        let cardType = try r.requiredText("card_type")
        guard CardType(rawValue: cardType) != nil else { throw SyncError.invalidValue(.card, "card_type") }
        let columns = ["document_id", "node_id", "card_type", "cloze_index", "sync_id"] + cardStateColumns
        var values: [DatabaseValue] = [
            documentID.databaseValue, nodeID.databaseValue, cardType.databaseValue,
            clozeIndex.databaseValue, r.syncID.databaseValue,
        ]
        values += try cardStateArguments(r)
        try db.execute(
            sql: "INSERT INTO flashcards (\(columns.joined(separator: ", "))) VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")))",
            arguments: StatementArguments(values)
        )
        return .applied
    }

    static func applyReviewLog(_ db: Database, _ r: SyncRecord) throws -> Outcome {
        let card = try resolve(db, .card, r["card_sync_id"])
        if card == .missing { return .deferred }

        // Immutable: only the card link may change (card deleted → NULL).
        if let localID = try localID(db, .reviewLog, r.syncID) {
            try db.execute(sql: "UPDATE review_logs SET card_id = ? WHERE id = ?", arguments: [card.rowID, localID])
            return .applied
        }
        let rating = try r.requiredInt("rating")
        let stateBefore = try r.requiredText("state_before")
        guard CardState(rawValue: stateBefore) != nil else { throw SyncError.invalidValue(.reviewLog, "state_before") }
        try db.execute(sql: """
            INSERT INTO review_logs (card_id, rating, state_before, stability_before, difficulty_before,
                                     elapsed_days, scheduled_days, review_duration_ms, reviewed_at, sync_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                card.rowID, rating, stateBefore,
                r["stability_before"].doubleValue ?? 0, r["difficulty_before"].doubleValue ?? 0,
                r["elapsed_days"].intValue ?? 0, r["scheduled_days"].intValue ?? 0,
                max(0, r["review_duration_ms"].intValue ?? 0),
                try r.requiredTime("reviewed_at"), r.syncID,
            ])
        return .applied
    }
}

extension SyncRecord {
    func requiredText(_ key: String) throws -> String {
        guard let value = self[key].textValue else { throw SyncError.missingField(entity, key) }
        return value
    }

    func requiredInt(_ key: String) throws -> Int64 {
        guard let value = self[key].intValue else { throw SyncError.missingField(entity, key) }
        return value
    }

    /// Unix seconds of a date field.
    func requiredTime(_ key: String) throws -> Double {
        guard let value = self[key].doubleValue else { throw SyncError.missingField(entity, key) }
        return value
    }
}

// MARK: - Incremental Media Sync & Orphan Cleanup

public struct MediaStorageReport: Sendable, Hashable {
    public var totalFileCount: Int
    public var totalBytes: Int64
    public var orphanFilenames: [String]
    public var orphanBytes: Int64

    public init(totalFileCount: Int = 0, totalBytes: Int64 = 0, orphanFilenames: [String] = [], orphanBytes: Int64 = 0) {
        self.totalFileCount = totalFileCount
        self.totalBytes = totalBytes
        self.orphanFilenames = orphanFilenames
        self.orphanBytes = orphanBytes
    }
}

extension SyncRepository {
    /// Builds a sorted SHA-1 manifest of every regular media file in `mediaDirectory`.
    public static func buildMediaManifest(mediaDirectory: URL, fileManager: FileManager = .default) throws -> [MediaAssetDigest] {
        guard fileManager.fileExists(atPath: mediaDirectory.path) else { return [] }
        let urls = try fileManager.contentsOfDirectory(
            at: mediaDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        var result: [MediaAssetDigest] = []
        result.reserveCapacity(urls.count)
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            guard !name.isEmpty, !name.contains("/"), !name.contains("..") else { continue }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            result.append(MediaAssetDigest(
                filename: name,
                sha1: sha1Hex(data),
                byteSize: Int64(data.count)
            ))
        }
        return result.sorted { $0.filename < $1.filename }
    }

    /// Computes delta sets between local and remote media manifests by `(filename, sha1)`.
    public static func diffMediaManifests(
        local: [MediaAssetDigest],
        remote: [MediaAssetDigest]
    ) -> (toUpload: [MediaAssetDigest], toDownload: [MediaAssetDigest]) {
        let localMap = Dictionary(uniqueKeysWithValues: local.map { ($0.filename, $0.sha1) })
        let remoteMap = Dictionary(uniqueKeysWithValues: remote.map { ($0.filename, $0.sha1) })
        let toUpload = local.filter { remoteMap[$0.filename] != $0.sha1 }
        let toDownload = remote.filter { localMap[$0.filename] != $0.sha1 }
        return (toUpload, toDownload)
    }

    /// Scans all nodes (including trashed documents so items in 30-day Trash keep their images intact)
    /// and collects every referenced local media filename.
    public func referencedMediaFilenames() throws -> Set<String> {
        try database.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT content, note, rich_front_html, rich_back_html, card_template_json FROM outline_nodes
                """)
            var refs = Set<String>()
            for row in rows {
                if let content: String = row["content"], !content.isEmpty {
                    Self.collectMediaReferences(in: content, into: &refs)
                }
                if let note: String = row["note"], !note.isEmpty {
                    Self.collectMediaReferences(in: note, into: &refs)
                }
                if let front: String = row["rich_front_html"], !front.isEmpty {
                    Self.collectMediaReferences(in: front, into: &refs)
                }
                if let back: String = row["rich_back_html"], !back.isEmpty {
                    Self.collectMediaReferences(in: back, into: &refs)
                }
                if let tpl: String = row["card_template_json"], !tpl.isEmpty {
                    Self.collectMediaReferences(in: tpl, into: &refs)
                }
            }
            return refs
        }
    }

    /// Returns media storage stats and list of orphan files not referenced by any node in the database.
    public func mediaStorageReport(mediaDirectory: URL, fileManager: FileManager = .default) throws -> MediaStorageReport {
        guard fileManager.fileExists(atPath: mediaDirectory.path) else { return MediaStorageReport() }
        let referenced = try referencedMediaFilenames()
        let urls = try fileManager.contentsOfDirectory(
            at: mediaDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        var totalCount = 0
        var totalBytes: Int64 = 0
        var orphans: [String] = []
        var orphanBytes: Int64 = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            let size = Int64(values?.fileSize ?? 0)
            let name = url.lastPathComponent
            totalCount += 1
            totalBytes += size
            if !referenced.contains(name) {
                orphans.append(name)
                orphanBytes += size
            }
        }
        return MediaStorageReport(
            totalFileCount: totalCount,
            totalBytes: totalBytes,
            orphanFilenames: orphans.sorted(),
            orphanBytes: orphanBytes
        )
    }

    /// Removes unreferenced orphan media files from `mediaDirectory` and returns `(deletedCount, freedBytes)`.
    @discardableResult
    public func purgeOrphanMedia(mediaDirectory: URL, fileManager: FileManager = .default) throws -> (deletedCount: Int, freedBytes: Int64) {
        let report = try mediaStorageReport(mediaDirectory: mediaDirectory, fileManager: fileManager)
        var deleted = 0
        var freed: Int64 = 0
        for name in report.orphanFilenames {
            let url = mediaDirectory.appendingPathComponent(name)
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if (try? fileManager.removeItem(at: url)) != nil {
                deleted += 1
                freed += size
            }
        }
        return (deleted, freed)
    }

    private static func collectMediaReferences(in text: String, into refs: inout Set<String>) {
        // 1. Markdown images ![alt](filename)
        for name in MathAndMediaFormatter.extractImageFilenames(text) {
            refs.insert(name)
        }
        // 2. Anki audio [sound:filename]
        var searchRange = text.startIndex..<text.endIndex
        while let start = text.range(of: "[sound:", range: searchRange) {
            if let end = text[start.upperBound...].firstIndex(of: "]") {
                let raw = String(text[start.upperBound..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty, !raw.contains("/"), !raw.contains("..") {
                    refs.insert(raw)
                }
                searchRange = text.index(after: end)..<text.endIndex
            } else {
                break
            }
        }
        // 3. HTML src="..." / src='...'
        for marker in ["src=\"", "src='"] {
            let quote = marker.last!
            var range = text.startIndex..<text.endIndex
            while let start = text.range(of: marker, options: .caseInsensitive, range: range) {
                if let end = text[start.upperBound...].firstIndex(of: quote) {
                    let raw = String(text[start.upperBound..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let base = URL(string: raw)?.lastPathComponent ?? raw
                    if !base.isEmpty, !base.contains("/"), !base.contains(".."), !raw.lowercased().hasPrefix("http") {
                        refs.insert(base)
                    }
                    range = text.index(after: end)..<text.endIndex
                } else {
                    break
                }
            }
        }
        // 4. JSON "imageFilename":"..." (used by ImageOcclusionPayload)
        var jsonRange = text.startIndex..<text.endIndex
        while let start = text.range(of: "\"imageFilename\":\"", range: jsonRange) {
            if let end = text[start.upperBound...].firstIndex(of: "\"") {
                let raw = String(text[start.upperBound..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty, !raw.contains("/"), !raw.contains("..") {
                    refs.insert(raw)
                }
                jsonRange = text.index(after: end)..<text.endIndex
            } else {
                break
            }
        }
    }

    /// Pure-Swift SHA-1 hex digest (FIPS 180-4) — works identically on iOS, macOS, and Linux with zero extra deps.
    public static func sha1Hex(_ data: Data) -> String {
        var h0: UInt32 = 0x67452301
        var h1: UInt32 = 0xEFCDAB89
        var h2: UInt32 = 0x98BADCFE
        var h3: UInt32 = 0x10325476
        var h4: UInt32 = 0xC3D2E1F0

        var bytes = [UInt8](data)
        let bitLen = UInt64(bytes.count) &* 8
        bytes.append(0x80)
        while (bytes.count % 64) != 56 { bytes.append(0x00) }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitLen >> shift) & 0xFF))
        }

        var w = [UInt32](repeating: 0, count: 80)
        var offset = 0
        while offset < bytes.count {
            for i in 0..<16 {
                let j = offset + i * 4
                w[i] = (UInt32(bytes[j]) << 24)
                    | (UInt32(bytes[j + 1]) << 16)
                    | (UInt32(bytes[j + 2]) << 8)
                    | UInt32(bytes[j + 3])
            }
            for i in 16..<80 {
                let v = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]
                w[i] = (v << 1) | (v >> 31)
            }
            var a = h0, b = h1, c = h2, d = h3, e = h4
            for i in 0..<80 {
                let f: UInt32
                let k: UInt32
                switch i {
                case 0..<20:
                    f = (b & c) | ((~b) & d)
                    k = 0x5A827999
                case 20..<40:
                    f = b ^ c ^ d
                    k = 0x6ED9EBA1
                case 40..<60:
                    f = (b & c) | (b & d) | (c & d)
                    k = 0x8F1BBCDC
                default:
                    f = b ^ c ^ d
                    k = 0xCA62C1D6
                }
                let temp = ((a << 5) | (a >> 27)) &+ f &+ e &+ k &+ w[i]
                e = d
                d = c
                c = (b << 30) | (b >> 2)
                b = a
                a = temp
            }
            h0 = h0 &+ a
            h1 = h1 &+ b
            h2 = h2 &+ c
            h3 = h3 &+ d
            h4 = h4 &+ e
            offset += 64
        }

        return [h0, h1, h2, h3, h4].map { String(format: "%08x", $0) }.joined()
    }
}
