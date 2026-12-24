import Foundation
import GRDB

/// Owner of the SQLite connection(s) and the schema migrator.
///
/// - Production: a `DatabasePool` (WAL mode → concurrent reads during writes,
///   so the review UI never blocks while the outline autosaves).
/// - Tests / previews: an in-memory `DatabaseQueue`.
public final class AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    public var reader: any DatabaseReader { writer }

    /// Wraps an existing connection and migrates it to the latest schema.
    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    // MARK: Factories

    /// Opens (creating if needed) the on-disk database in Application Support.
    public static func openShared(fileManager: FileManager = .default) throws -> AppDatabase {
        let directory = try AppPaths.databaseDirectory(fileManager: fileManager)
        let url = directory.appendingPathComponent("MindAnki.sqlite")
        let pool = try DatabasePool(path: url.path, configuration: makeConfiguration())
        return try AppDatabase(pool)
    }

    /// Opens a database at an explicit path (used by tooling and integration tests).
    public static func open(at url: URL) throws -> AppDatabase {
        try AppDatabase(DatabasePool(path: url.path, configuration: makeConfiguration()))
    }

    /// Empty in-memory database with the full schema.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue(configuration: makeConfiguration()))
    }

    public static func makeConfiguration() -> Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.label = "MindAnki"
        config.prepareDatabase { db in
            // WAL is set automatically by DatabasePool; NORMAL is durable enough under WAL.
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
        }
        return config
    }

    // MARK: Migrations

    /// Ordered list of schema migrations. Never edit a shipped migration — append new ones.
    public static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_initial_schema") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV1"))
        }
        // iCloud sync: stable sync ids, LWW clocks, trigger-maintained outbox.
        migrator.registerMigration("v2_sync") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV2"))
        }
        // Mind-map-first: node formatting + per-document map presentation.
        migrator.registerMigration("v3_mindmap_styles") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV3"))
        }
        // Card organisation & 3-tier grading: star, category flags, familiar, last_grade.
        migrator.registerMigration("v4_card_organization") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV4"))
        }
        // XMind-style annotations: custom node width, numbering, markers, relations, groups.
        migrator.registerMigration("v5_xmind_annotations") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV5"))
        }
        // Folder colour customisation & paste-filtered daily writing character statistics.
        migrator.registerMigration("v6_folder_color_and_writing_stats") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV6"))
        }
        // External card-only decks, rich Anki HTML/CSS templates, and H4 headings.
        migrator.registerMigration("v7_card_decks_and_rich_html") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV7"))
        }
        // Uniform sibling width & compact mind-map layout options.
        migrator.registerMigration("v8_map_templates_and_layout_options") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV8"))
        }
        // Expanded 54 structure styles, light/dark themes + custom background, note visibility, standalone card templates.
        migrator.registerMigration("v9_structures_palettes_and_card_templates") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV9"))
        }
        // 5-layer mind-map style cascade, 7-colour rainbow branch schemes, dual tidy/boundingBox layout modes, and connector finishes.
        migrator.registerMigration("v10_mindmap_cascade_and_layout_engine") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV10"))
        }
        // 30-day Trash soft-delete timestamps on folders and documents.
        migrator.registerMigration("v11_trash_and_occlusion") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV11"))
        }
        // Read-only document lock & node todo/link/table attachments.
        migrator.registerMigration("v12_lock_todo_table_link") { db in
            try db.execute(sql: try SchemaResource.sql(named: "SchemaV12"))
        }
        return migrator
    }
}

/// Loads bundled `.sql` resources.
enum SchemaResource {
    struct MissingResource: Error, CustomStringConvertible {
        let name: String
        var description: String { "Missing bundled SQL resource \(name).sql" }
    }

    static func sql(named name: String) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "sql") else {
            throw MissingResource(name: name)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

/// Sandbox locations used by the app.
public enum AppPaths {
    public static func applicationSupport(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("MindAnki", isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func databaseDirectory(fileManager: FileManager = .default) throws -> URL {
        let dir = try applicationSupport(fileManager: fileManager).appendingPathComponent("Database", isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Media files imported from `.apkg` packages or attached to outline nodes.
    public static func mediaDirectory(fileManager: FileManager = .default) throws -> URL {
        let dir = try applicationSupport(fileManager: fileManager).appendingPathComponent("Media", isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Automatic rolling local snapshots directory (`Application Support/MindAnki/Snapshots`).
    public static func snapshotsDirectory(fileManager: FileManager = .default) throws -> URL {
        let dir = try applicationSupport(fileManager: fileManager).appendingPathComponent("Snapshots", isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
