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

    public init(row: Row) throws {
        let rawHeading: Int
        if row.hasColumn("heading_level"), let ext: Int = row["heading_level"] {
            rawHeading = ext
        } else {
            rawHeading = (row["heading"] as Int?) ?? 0
        }
        self.init(
            id: row["id"],
            documentID: row["document_id"],
            parentID: row["parent_id"],
            sortOrder: row["sort_order"],
            content: row["content"] ?? "",
            note: row["note"],
            isCollapsed: (row["is_collapsed"] as Bool?) ?? false,
            qaCardMode: QACardMode(rawValue: (row["qa_card_mode"] as String?) ?? "none") ?? .none,
            createdAt: Date(timeIntervalSince1970: (row["created_at"] as Double?) ?? 0),
            updatedAt: Date(timeIntervalSince1970: (row["updated_at"] as Double?) ?? 0),
            heading: rawHeading,
            textStyle: NodeTextStyle(rawValue: (row["text_style"] as Int?) ?? 0),
            textColor: (row["text_color"] as String?).flatMap(NodeColor.init(rawValue:)),
            highlight: (row["highlight"] as String?).flatMap(NodeColor.init(rawValue:)),
            isDone: (row["is_done"] as Bool?) ?? false,
            customWidth: row["custom_width"] as Int?,
            numbering: (row["numbering"] as String?).flatMap(NodeNumbering.init(rawValue:)) ?? .none,
            markers: (row["markers"] as String?) ?? "",
            richFrontHTML: row.hasColumn("rich_front_html") ? (row["rich_front_html"] as String?) : nil,
            richBackHTML: row.hasColumn("rich_back_html") ? (row["rich_back_html"] as String?) : nil,
            richCSS: row.hasColumn("rich_css") ? (row["rich_css"] as String?) : nil,
            cardTemplateJson: row.hasColumn("card_template_json") ? (row["card_template_json"] as String?) : nil,
            isTodo: row.hasColumn("is_todo") ? ((row["is_todo"] as Bool?) ?? false) : false,
            linkURL: row.hasColumn("link_url") ? (row["link_url"] as String?) : nil,
            linkTitle: row.hasColumn("link_title") ? (row["link_title"] as String?) : nil,
            tableJson: row.hasColumn("table_json") ? (row["table_json"] as String?) : nil
        )
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["document_id"] = documentID
        container["parent_id"] = parentID
        container["sort_order"] = sortOrder
        container["content"] = content
        container["note"] = note
        container["is_collapsed"] = isCollapsed
        container["qa_card_mode"] = qaCardMode.rawValue
        container["created_at"] = createdAt.timeIntervalSince1970
        container["updated_at"] = updatedAt.timeIntervalSince1970
        let clampedHeading = NodeHeading.clamp(heading)
        container["heading"] = min(clampedHeading, 3)
        container["heading_level"] = clampedHeading
        container["text_style"] = textStyle.rawValue
        container["text_color"] = textColor?.rawValue
        container["highlight"] = highlight?.rawValue
        container["is_done"] = isDone
        container["custom_width"] = customWidth
        container["numbering"] = numbering.rawValue
        container["markers"] = markers
        container["rich_front_html"] = richFrontHTML
        container["rich_back_html"] = richBackHTML
        container["rich_css"] = richCSS
        container["card_template_json"] = cardTemplateJson
        container["is_todo"] = isTodo
        container["link_url"] = linkURL
        container["link_title"] = linkTitle
        container["table_json"] = tableJson
    }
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
