import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import ZIPFoundation

/// Exports and restores single-file `.memtree-backup` offline archives containing the full
/// `SyncSnapshot` JSON plus all media files under `media/`.
public enum FullArchiveBackupController {
    public static func exportArchive(database: AppDatabase, mediaDirectory: URL?) throws -> URL {
        let snap = try SyncRepository(database).exportSnapshot()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let snapData = try encoder.encode(snap)

        let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "-")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("Memtree-\(stamp).memtree-backup")
        try? FileManager.default.removeItem(at: outURL)

        let archive = try Archive(url: outURL, accessMode: .create)
        try archive.addEntry(with: "snapshot.json", type: .file, uncompressedSize: Int64(snapData.count)) { pos, size in
            snapData.subdata(in: Int(pos)..<Int(pos) + size)
        }

        if let mediaDir = mediaDirectory,
           let files = try? FileManager.default.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            for file in files {
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                try? archive.addEntry(with: "media/\(file.lastPathComponent)", fileURL: file)
            }
        }
        return outURL
    }

    @discardableResult
    public static func restoreArchive(at url: URL, into database: AppDatabase, mediaDirectory: URL?) throws -> Int {
        #if os(macOS) || os(iOS)
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        #endif
        let archive = try Archive(url: url, accessMode: .read)
        guard let snapEntry = archive["snapshot.json"] else {
            throw NSError(domain: "FullArchiveBackup", code: 1, userInfo: [NSLocalizedDescriptionKey: "归档中缺少 snapshot.json"])
        }
        var snapData = Data()
        _ = try archive.extract(snapEntry) { chunk in snapData.append(chunk) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let snap = try decoder.decode(SyncSnapshot.self, from: snapData)
        _ = try SyncRepository(database).restoreSnapshot(snap)

        var restoredMedia = 0
        if let mediaDir = mediaDirectory {
            try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
            for entry in archive where entry.path.hasPrefix("media/") && entry.type == .file {
                let filename = (entry.path as NSString).lastPathComponent
                let dst = mediaDir.appendingPathComponent(filename)
                try? FileManager.default.removeItem(at: dst)
                if (try? archive.extract(entry, to: dst)) != nil {
                    restoredMedia += 1
                }
            }
        }
        return restoredMedia
    }
}
