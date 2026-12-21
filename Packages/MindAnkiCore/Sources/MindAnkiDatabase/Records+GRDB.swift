import Foundation
import GRDB
import MindAnkiModels

/// Shared GRDB coding conventions: snake_case columns, REAL unix-second dates.
public protocol MindAnkiRecord: Codable, FetchableRecord, MutablePersistableRecord {}

extension MindAnkiRecord {
    /// `document_id` → `documentID` (Swift acronym style; GRDB's built-in
    /// `.convertFromSnakeCase` would yield `documentId`).
    public static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy {
        .custom { column in ColumnKey(stringValue: ColumnNaming.propertyName(forColumn: column)) }
    }

    /// `documentID` → `document_id`, `reviewDurationMs` → `review_duration_ms`.
    public static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }

    public static func databaseDateDecodingStrategy(for column: String) -> DatabaseDateDecodingStrategy {
        .timeIntervalSince1970
    }

    public static func databaseDateEncodingStrategy(for column: String) -> DatabaseDateEncodingStrategy {
        .timeIntervalSince1970
    }
}

/// Column ⇄ property name mapping shared by all records.
public enum ColumnNaming {
    /// Acronyms spelled in upper case in Swift property names.
    static let acronyms: Set<String> = ["id"]

    public static func propertyName(forColumn column: String) -> String {
        let parts = column.split(separator: "_", omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first else { return column }
        return parts.dropFirst().reduce(first) { result, part in
            result + (acronyms.contains(part) ? part.uppercased() : part.prefix(1).uppercased() + part.dropFirst())
        }
    }
}

struct ColumnKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension Folder: MindAnkiRecord {
    public static let databaseTableName = "folders"
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension Document: MindAnkiRecord {
    public static let databaseTableName = "documents"
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension OutlineNode: MindAnkiRecord {
    public static let databaseTableName = "outline_nodes"
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension Flashcard: MindAnkiRecord {
    public static let databaseTableName = "flashcards"
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension ReviewLog: MindAnkiRecord {
    public static let databaseTableName = "review_logs"
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension NodeTag: MindAnkiRecord, PersistableRecord {
    public static let databaseTableName = "node_tags"
}

extension MediaAsset: MindAnkiRecord {
    public static let databaseTableName = "media_assets"
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
