import Foundation
import ZIPFoundation

/// Every on-disk `.apkg` / `.colpkg` generation produced by Anki clients.
public enum ApkgFormat: Int, Sendable, Comparable, CaseIterable {
    /// Anki 2.0: `collection.anki2` (schema 11), JSON media map, raw media files.
    case legacy1 = 1
    /// Anki 2.1 – 2.1.49, and newer clients with "Support older Anki versions":
    /// `collection.anki21` (schema 11), JSON media map, raw media files.
    case legacy2 = 2
    /// Anki ≥ 2.1.50 default: zstd `collection.anki21b` (schema 18), protobuf `meta`,
    /// zstd+protobuf media manifest, zstd-compressed media files.
    case latest = 3

    public static func < (lhs: ApkgFormat, rhs: ApkgFormat) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One media file inside the package.
public struct ApkgMediaEntry: Sendable, Hashable {
    /// ZIP entry name (`"0"`, `"1"`, … in every format).
    public var archiveName: String
    /// Real filename referenced from note fields (`<img src="…">`, `[sound:…]`).
    public var filename: String
    /// SHA-1 recorded by modern packages (`nil` for legacy ones).
    public var sha1: Data?
}

public enum ApkgError: Error, Sendable, Equatable, CustomStringConvertible {
    case notAZipArchive
    case missingCollection
    case unsupportedMetadataVersion(Int)
    case corruptMediaManifest(String)
    case unsafeFilename(String)

    public var description: String {
        switch self {
        case .notAZipArchive: "文件不是有效的 .apkg（ZIP）压缩包"
        case .missingCollection: ".apkg 中缺少 collection 数据库"
        case let .unsupportedMetadataVersion(v): "不支持的 .apkg 元数据版本 \(v)"
        case let .corruptMediaManifest(why): "媒体清单损坏：\(why)"
        case let .unsafeFilename(name): "媒体文件名不安全：\(name)"
        }
    }
}

/// An `.apkg` opened into a private scratch directory.
///
/// Opening detects the format, materialises the collection as a plain SQLite file
/// (decompressing zstd when needed) and parses the media manifest. Media bytes are only
/// extracted on demand. Call `close()` (or let the instance deinit) to delete scratch files.
public final class ApkgPackage {
    public let format: ApkgFormat
    /// Plain (decompressed) SQLite collection file inside `workDirectory`.
    public let collectionURL: URL
    public let media: [ApkgMediaEntry]
    public let workDirectory: URL

    private let archive: Archive
    private let mediaIsCompressed: Bool

    public init(contentsOf url: URL, fileManager: FileManager = .default) throws {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw ApkgError.notAZipArchive
        }
        self.archive = archive

        let work = fileManager.temporaryDirectory.appendingPathComponent("apkg-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        workDirectory = work

        do {
            let format = try Self.detectFormat(archive)
            self.format = format
            mediaIsCompressed = format == .latest

            let collectionURL = work.appendingPathComponent("collection.sqlite")
            switch format {
            case .latest:
                let compressed = try Self.read(AnkiSchema.Entry.collectionAnki21b, from: archive)
                try Zstd.decompress(compressed).write(to: collectionURL)
            case .legacy2:
                try Self.read(AnkiSchema.Entry.collectionAnki21, from: archive).write(to: collectionURL)
            case .legacy1:
                try Self.read(AnkiSchema.Entry.collectionAnki2, from: archive).write(to: collectionURL)
            }
            self.collectionURL = collectionURL
            media = try Self.parseMediaManifest(archive, format: format)
        } catch {
            try? fileManager.removeItem(at: work)
            throw error
        }
    }

    deinit { close() }

    /// Deletes the scratch directory. Safe to call repeatedly.
    public func close() {
        try? FileManager.default.removeItem(at: workDirectory)
    }

    /// Raw bytes of a media file (decompressed for modern packages).
    public func data(for entry: ApkgMediaEntry) throws -> Data {
        let raw = try Self.read(entry.archiveName, from: archive)
        if mediaIsCompressed && Zstd.isCompressed(raw) {
            return try Zstd.decompress(raw)
        }
        return raw
    }

    /// Extracts every media file into `directory`, returning `filename → URL`.
    /// Filenames containing path separators are rejected (zip-slip protection).
    @discardableResult
    public func extractMedia(to directory: URL, fileManager: FileManager = .default) throws -> [String: URL] {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var result: [String: URL] = [:]
        for entry in media {
            guard Self.isSafeFilename(entry.filename) else { throw ApkgError.unsafeFilename(entry.filename) }
            let target = directory.appendingPathComponent(entry.filename)
            try data(for: entry).write(to: target, options: .atomic)
            result[entry.filename] = target
        }
        return result
    }

    // MARK: Detection

    static func detectFormat(_ archive: Archive) throws -> ApkgFormat {
        if let metaEntry = archive[AnkiSchema.Entry.meta] {
            let meta = try read(metaEntry, from: archive)
            let fields = try ProtobufReader.fields(of: meta)
            let version = Int(fields.first(1)?.uint64 ?? 0)
            switch version {
            case 1: return .legacy1
            case 2: return .legacy2
            case 3: return .latest
            default:
                // Unknown future versions: fall back to whatever collection is present.
                if archive[AnkiSchema.Entry.collectionAnki21b] != nil { return .latest }
                throw ApkgError.unsupportedMetadataVersion(version)
            }
        }
        if archive[AnkiSchema.Entry.collectionAnki21b] != nil { return .latest }
        if archive[AnkiSchema.Entry.collectionAnki21] != nil { return .legacy2 }
        if archive[AnkiSchema.Entry.collectionAnki2] != nil { return .legacy1 }
        throw ApkgError.missingCollection
    }

    // MARK: Media manifest

    static func parseMediaManifest(_ archive: Archive, format: ApkgFormat) throws -> [ApkgMediaEntry] {
        guard let entry = archive[AnkiSchema.Entry.media] else { return [] }
        let raw = try read(entry, from: archive)
        if raw.isEmpty { return [] }

        if format == .latest || Zstd.isCompressed(raw) {
            // MediaEntries { repeated MediaEntry entries = 1; }
            // MediaEntry  { string name = 1; uint32 size = 2; bytes sha1 = 3; optional uint32 legacy_zip_filename = 255; }
            let decoded = Zstd.isCompressed(raw) ? try Zstd.decompress(raw) : raw
            let top = try ProtobufReader.fields(of: decoded)
            return try top.all(1).enumerated().map { index, value in
                guard let bytes = value.data else { throw ApkgError.corruptMediaManifest("entry \(index) is not a message") }
                let f = try ProtobufReader.fields(of: bytes)
                guard let name = f.first(1)?.string, !name.isEmpty else {
                    throw ApkgError.corruptMediaManifest("entry \(index) has no name")
                }
                let zipName = f.first(255)?.uint64.map(String.init) ?? String(index)
                return ApkgMediaEntry(archiveName: zipName, filename: name, sha1: f.first(3)?.data)
            }
        }

        // Legacy: {"0": "image.png", "1": "audio.mp3"}
        guard let json = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            throw ApkgError.corruptMediaManifest("legacy manifest is not a JSON object")
        }
        return json.compactMap { key, value in
            guard let name = value as? String else { return nil }
            return ApkgMediaEntry(archiveName: key, filename: name, sha1: nil)
        }
        .sorted { (Int($0.archiveName) ?? .max, $0.archiveName) < (Int($1.archiveName) ?? .max, $1.archiveName) }
    }

    // MARK: Helpers

    static func read(_ name: String, from archive: Archive) throws -> Data {
        guard let entry = archive[name] else {
            if name.hasPrefix("collection") { throw ApkgError.missingCollection }
            throw ApkgError.corruptMediaManifest("missing archive entry \(name)")
        }
        return try read(entry, from: archive)
    }

    static func read(_ entry: Entry, from archive: Archive) throws -> Data {
        var data = Data()
        _ = try archive.extract(entry, skipCRC32: false) { data.append($0) }
        return data
    }

    static func isSafeFilename(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }
}
