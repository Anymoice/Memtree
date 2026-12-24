import Foundation
import GRDB
import Testing
import MindAnkiModels
@testable import MindAnkiDatabase

@Suite("Schema v1")
struct SchemaTests {
    let db: AppDatabase

    init() throws {
        db = try AppDatabase.inMemory()
    }

    /// Inserts folder → document → root node and returns their ids.
    private func seed(_ d: Database) throws -> (doc: RowID, node: RowID) {
        var folder = Folder(name: "考研")
        try folder.insert(d)
        var doc = Document(folderID: folder.id, title: "数据结构")
        try doc.insert(d)
        var node = OutlineNode(documentID: doc.id!, sortOrder: 1, content: "红黑树 #重点", note: "五条性质")
        try node.insert(d)
        return (doc.id!, node.id!)
    }

    @Test("Creates every table, index and trigger")
    func tablesExist() throws {
        try db.reader.read { d in
            for table in ["folders", "documents", "outline_nodes", "flashcards", "review_logs",
                          "node_tags", "media_assets", "anki_note_links", "app_settings", "outline_nodes_fts"] {
                #expect(try d.tableExists(table), "\(table) missing")
            }
            let triggers = try String.fetchAll(d, sql: "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name NOT LIKE 'trg_sync_%'")
            #expect(triggers.count == 9)
            let syncTriggers = try String.fetchAll(d, sql: "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'trg_sync_%'")
            #expect(syncTriggers.count == 22)
            for table in ["sync_outbox", "sync_flags", "sync_aliases"] {
                #expect(try d.tableExists(table), "\(table) missing")
            }
            #expect(try d.foreignKeyViolations().isEmpty)
        }
    }

    @Test("Records round-trip through snake_case columns and unix dates")
    func roundTrip() throws {
        let created = Date(timeIntervalSince1970: 1_700_000_000.25)
        try db.writer.write { d in
            let (docID, nodeID) = try seed(d)
            var card = Flashcard(documentID: docID, nodeID: nodeID, cardType: .qaNote, clozeIndex: 0,
                                 state: .review, dueAt: created, stability: 12.5, difficulty: 4.2,
                                 lastReviewAt: created, createdAt: created)
            try card.insert(d)
            let fetched = try #require(try Flashcard.fetchOne(d, key: card.id))
            #expect(fetched == card)
            let rawDue = try Double.fetchOne(d, sql: "SELECT due_at FROM flashcards")
            #expect(rawDue == 1_700_000_000.25)
            let node = try #require(try OutlineNode.fetchOne(d, key: nodeID))
            #expect(node.qaCardMode == .none && node.note == "五条性质")
        }
    }

    @Test("Slot uniqueness and type/index CHECK")
    func cardConstraints() throws {
        try db.writer.write { d in
            let (docID, nodeID) = try seed(d)
            var c1 = Flashcard(documentID: docID, nodeID: nodeID, cardType: .cloze, clozeIndex: 1)
            try c1.insert(d)
            var dup = Flashcard(documentID: docID, nodeID: nodeID, cardType: .cloze, clozeIndex: 1)
            #expect(throws: DatabaseError.self) { try dup.insert(d) }
            var badQA = Flashcard(documentID: docID, nodeID: nodeID, cardType: .qaNote, clozeIndex: 2)
            #expect(throws: DatabaseError.self) { try badQA.insert(d) }
            var badDoc = Flashcard(documentID: docID + 999, nodeID: nodeID, cardType: .qaNote, clozeIndex: 0)
            #expect(throws: DatabaseError.self) { try badDoc.insert(d) }
        }
    }

    @Test("Deleting a parent cascades to subtree and cards; logs survive with NULL card_id")
    func cascade() throws {
        try db.writer.write { d in
            let (docID, rootID) = try seed(d)
            var child = OutlineNode(documentID: docID, parentID: rootID, sortOrder: 1, content: "{{c1::黑}}")
            try child.insert(d)
            var card = Flashcard(documentID: docID, nodeID: child.id!, cardType: .cloze, clozeIndex: 1)
            try card.insert(d)
            var log = ReviewLog(cardID: card.id, rating: .good, stateBefore: .new, stabilityBefore: 0,
                                difficultyBefore: 0, elapsedDays: 0, scheduledDays: 1, reviewDurationMs: 1200)
            try log.insert(d)

            _ = try OutlineNode.deleteOne(d, key: rootID)
            #expect(try OutlineNode.fetchCount(d) == 0)
            #expect(try Flashcard.fetchCount(d) == 0)
            let orphan = try #require(try ReviewLog.fetchOne(d, key: log.id))
            #expect(orphan.cardID == nil)
        }
    }

    @Test("Children must stay in the parent's document; moving nodes moves cards")
    func documentConsistency() throws {
        try db.writer.write { d in
            let (docID, rootID) = try seed(d)
            var other = Document(title: "其他")
            try other.insert(d)
            var stray = OutlineNode(documentID: other.id!, parentID: rootID, sortOrder: 1)
            #expect(throws: DatabaseError.self) { try stray.insert(d) }

            var card = Flashcard(documentID: docID, nodeID: rootID, cardType: .qaNote, clozeIndex: 0)
            try card.insert(d)
            try d.execute(sql: "UPDATE outline_nodes SET document_id = ? WHERE id = ?", arguments: [other.id, rootID])
            #expect(try Flashcard.fetchOne(d, key: card.id)?.documentID == other.id)
        }
    }

    @Test("FTS5 trigram index follows inserts, updates and deletes (CJK substring)")
    func fullTextSearch() throws {
        try db.writer.write { d in
            let (_, nodeID) = try seed(d)
            func hits(_ q: String) throws -> [RowID] {
                try RowID.fetchAll(d, sql: "SELECT rowid FROM outline_nodes_fts WHERE outline_nodes_fts MATCH ?", arguments: [q])
            }
            #expect(try hits("红黑树") == [nodeID])
            #expect(try hits("条性质") == [nodeID], "note column is indexed")

            try d.execute(sql: "UPDATE outline_nodes SET content = '二叉搜索树' WHERE id = ?", arguments: [nodeID])
            #expect(try hits("红黑树").isEmpty)
            #expect(try hits("搜索树") == [nodeID])

            _ = try OutlineNode.deleteOne(d, key: nodeID)
            #expect(try hits("搜索树").isEmpty)
            try d.execute(sql: "INSERT INTO outline_nodes_fts(outline_nodes_fts) VALUES ('integrity-check')")
        }
    }

    @Test("Node writes bump document.updated_at")
    func touchDocument() throws {
        try db.writer.write { d in
            let (docID, nodeID) = try seed(d)
            try d.execute(sql: "UPDATE outline_nodes SET content = 'x', updated_at = 2000000000 WHERE id = ?", arguments: [nodeID])
            #expect(try Document.fetchOne(d, key: docID)?.updatedAt == Date(timeIntervalSince1970: 2_000_000_000))
        }
    }

    @Test("Tags are case-insensitive per node")
    func tags() throws {
        try db.writer.write { d in
            let (_, nodeID) = try seed(d)
            try NodeTag(nodeID: nodeID, tag: "重点").insert(d)
            #expect(throws: DatabaseError.self) { try NodeTag(nodeID: nodeID, tag: "重点").insert(d) }
            try NodeTag(nodeID: nodeID, tag: "Exam").insert(d)
            #expect(throws: DatabaseError.self) { try NodeTag(nodeID: nodeID, tag: "exam").insert(d) }
        }
    }

    @Test("On-disk pool migrates and reopens idempotently")
    func onDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mindanki-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try AppDatabase.open(at: url)
        let reopened = try AppDatabase.open(at: url)
        let applied = try reopened.reader.read { try AppDatabase.migrator.appliedMigrations($0) }
        #expect(applied == [
            "v1_initial_schema",
            "v2_sync",
            "v3_mindmap_styles",
            "v4_card_organization",
            "v5_xmind_annotations",
            "v6_folder_color_and_writing_stats",
            "v7_card_decks_and_rich_html",
            "v8_map_templates_and_layout_options",
            "v9_structures_palettes_and_card_templates",
            "v10_mindmap_cascade_and_layout_engine",
            "v11_trash_and_occlusion",
            "v12_lock_todo_table_link",
        ])
        let mode = try reopened.reader.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }
        #expect(mode == "wal")
    }
}

@Suite("Column naming")
struct ColumnNamingTests {
    @Test("snake_case columns map to Swift acronym-style properties", arguments: [
        ("id", "id"), ("document_id", "documentID"), ("parent_id", "parentID"),
        ("review_duration_ms", "reviewDurationMs"), ("sha1", "sha1"), ("is_collapsed", "isCollapsed"),
    ])
    func mapping(column: String, property: String) {
        #expect(ColumnNaming.propertyName(forColumn: column) == property)
    }
}
