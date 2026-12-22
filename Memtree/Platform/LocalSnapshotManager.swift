import Foundation
import MindAnkiCore
import Observation

/// Metadata for one local rolling snapshot archive in `AppPaths.snapshotsDirectory()`.
struct LocalSnapshotItem: Identifiable, Hashable, Sendable {
    var id: String { filename }
    var filename: String
    var url: URL
    var createdAt: Date
    var sizeBytes: Int64
    var tagLabel: String
}

/// Automatic & manual rolling local snapshot vault (`设置 → 备份与维护`):
/// - Automatically creates one snapshot per calendar day on launch (and before rollbacks/imports).
/// - Retains the most recent 10 snapshots (`*.memtreesnap.json`).
/// - Supports atomic 1-click live rollback via `SyncRepository.restoreSnapshot(_:)`.
@MainActor
@Observable
final class LocalSnapshotManager {
    static let maxRetainedSnapshots = 10
    static let fileSuffix = ".memtreesnap.json"

    private enum Keys {
        static let autoDaily = "backup.autoDailySnapshotEnabled"
        static let lastAutoDay = "backup.lastAutoSnapshotDay"
    }

    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let explicitDirectory: URL?

    var autoDailyEnabled: Bool {
        didSet { defaults.set(autoDailyEnabled, forKey: Keys.autoDaily) }
    }

    private(set) var snapshots: [LocalSnapshotItem] = []

    init(defaults: UserDefaults = .standard, directory: URL? = nil, fileManager: FileManager = .default) {
        self.defaults = defaults
        self.explicitDirectory = directory
        self.fileManager = fileManager
        self.autoDailyEnabled = (defaults.object(forKey: Keys.autoDaily) as? Bool) ?? true
        refreshList()
    }

    private func resolveDirectory() throws -> URL {
        if let explicitDirectory {
            try fileManager.createDirectory(at: explicitDirectory, withIntermediateDirectories: true)
            return explicitDirectory
        }
        return try AppPaths.snapshotsDirectory(fileManager: fileManager)
    }

    func refreshList() {
        guard let dir = try? resolveDirectory(),
              let urls = try? fileManager.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            snapshots = []
            return
        }
        var items: [LocalSnapshotItem] = []
        for url in urls where url.lastPathComponent.hasSuffix(Self.fileSuffix) {
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])
            let created = values?.creationDate ?? values?.contentModificationDate ?? .now
            let size = Int64(values?.fileSize ?? 0)
            let name = url.lastPathComponent
            let tag: String = if name.contains("-auto") {
                "每日自动快照"
            } else if name.contains("-prerollback") {
                "回滚前保护点"
            } else {
                "手动快照"
            }
            items.append(LocalSnapshotItem(
                filename: name,
                url: url,
                createdAt: created,
                sizeBytes: size,
                tagLabel: tag
            ))
        }
        snapshots = items.sorted { $0.createdAt > $1.createdAt }
    }

    func createAutomaticDailySnapshotIfNeeded(database: AppDatabase, now: Date = .now) {
        guard autoDailyEnabled else { return }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let dayKey = formatter.string(from: now)
        guard defaults.string(forKey: Keys.lastAutoDay) != dayKey else { return }
        // Only snapshot if the library actually contains data.
        let docCount = (try? OutlineRepository(database).documents().count) ?? 0
        guard docCount > 0 else { return }
        if (try? createSnapshot(database: database, tag: "auto", now: now)) != nil {
            defaults.set(dayKey, forKey: Keys.lastAutoDay)
        }
    }

    @discardableResult
    func createSnapshot(database: AppDatabase, tag: String = "manual", now: Date = .now) throws -> LocalSnapshotItem {
        let dir = try resolveDirectory()
        let sync = SyncRepository(database)
        let snapshot = try sync.exportSnapshot(now: now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(snapshot)

        let stampFormatter = DateFormatter()
        stampFormatter.calendar = Calendar(identifier: .gregorian)
        stampFormatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = stampFormatter.string(from: now)
        let uniqueSuffix = UUID().uuidString.prefix(4).lowercased()
        let filename = "memtree-\(stamp)-\(uniqueSuffix)-\(tag)\(Self.fileSuffix)"
        let url = dir.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)

        pruneExcessSnapshots(in: dir)
        refreshList()
        return snapshots.first(where: { $0.filename == filename }) ?? LocalSnapshotItem(
            filename: filename,
            url: url,
            createdAt: now,
            sizeBytes: Int64(data.count),
            tagLabel: tag == "auto" ? "每日自动快照" : "手动快照"
        )
    }

    /// Atomically rolls back the live database to `item`, automatically saving a `"prerollback"` safety snapshot first.
    func restoreSnapshot(_ item: LocalSnapshotItem, into database: AppDatabase) throws {
        if let newest = snapshots.first,
           newest.id != item.id,
           Date().timeIntervalSince(newest.createdAt) > 60 {
            _ = try? createSnapshot(database: database, tag: "prerollback")
        } else if snapshots.count <= 1 {
            _ = try? createSnapshot(database: database, tag: "prerollback")
        }

        let data = try Data(contentsOf: item.url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let decoded = try decoder.decode(SyncSnapshot.self, from: data)
        _ = try SyncRepository(database).restoreSnapshot(decoded)
        refreshList()
    }

    func deleteSnapshot(_ item: LocalSnapshotItem) {
        try? fileManager.removeItem(at: item.url)
        refreshList()
    }

    private func pruneExcessSnapshots(in dir: URL) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let snapURLs = urls.filter { $0.lastPathComponent.hasSuffix(Self.fileSuffix) }
        guard snapURLs.count > Self.maxRetainedSnapshots else { return }
        let sorted = snapURLs.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return da > db
        }
        for old in sorted.dropFirst(Self.maxRetainedSnapshots) {
            try? fileManager.removeItem(at: old)
        }
    }
}
