import Foundation
import GRDB
import MindAnkiDatabase
import MindAnkiModels
import Testing
import ZIPFoundation
@testable import MindAnkiApkg

@Suite("Native .apkg import / export")
struct ApkgImportExportTests {
    static let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    @Test("Branch-card answers parse into nested items plus the trailing note")
    func parseNestedChildrenList() throws {
        typealias L = ImportSession.ListItem
        let html = "<ul class=\"ma-children\"><li>A<ul><li>A1</li><li>A2 <b>x</b><ul><li>A2a</li></ul></li></ul></li><li>B</li></ul><br>note"
        let parsed = try #require(ImportSession.parseChildrenList(html))
        #expect(parsed.items == [
            L(html: "A", children: [L(html: "A1"), L(html: "A2 <b>x</b>", children: [L(html: "A2a")])]),
            L(html: "B"),
        ])
        #expect(parsed.remainder == "<br>note")
        // Unclosed <li> tags (hand-edited in Anki) still parse.
        let loose = try #require(ImportSession.parseChildrenList("<ul class=\"ma-children\"><li>one<li>two</ul>"))
        #expect(loose.items == [L(html: "one"), L(html: "two")])
        #expect(ImportSession.parseChildrenList("<ul><li>x</li></ul>") == nil)
    }

    // MARK: Helpers

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("apkg-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Path of contents from the document root down to the node (inclusive), prefixed by folder/document.
    static func pathKeys(_ db: Database) throws -> [String: OutlineNode] {
        var result: [String: OutlineNode] = [:]
        for doc in try Document.fetchAll(db) {
            var prefix: [String] = []
            var folderID = doc.folderID
            while let id = folderID, let folder = try Folder.fetchOne(db, key: id) {
                prefix.insert(folder.name, at: 0)
                folderID = folder.parentID
            }
            prefix.append(doc.title)
            let nodes = try OutlineNode.filter(Column("document_id") == doc.id!).fetchAll(db)
            let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id!, $0) })
            for node in nodes {
                var chain = [node.content]
                var cursor = node.parentID
                while let p = cursor, let parent = byID[p] {
                    chain.insert(parent.content, at: 0)
                    cursor = parent.parentID
                }
                result[(prefix + chain).joined(separator: " / ")] = node
            }
        }
        return result
    }

    static func cards(_ db: Database, nodeID: RowID) throws -> [Flashcard] {
        try Flashcard.filter(Column("node_id") == nodeID).order(Column("cloze_index")).fetchAll(db)
    }

    static func node(_ db: Database, content: String) throws -> OutlineNode {
        try #require(try OutlineNode.filter(Column("content") == content).fetchOne(db))
    }

    // MARK: Fixtures from other Anki clients

    @Test("Imports legacy and modern Anki packages", arguments: ["legacy21", "legacy20", "modern"])
    func importFixture(kind: String) throws {
        let url: URL
        switch kind {
        case "legacy21": url = try AnkiFixtures.legacyPackage()
        case "legacy20": url = try AnkiFixtures.legacyPackage(entryName: AnkiSchema.Entry.collectionAnki2)
        default: url = try AnkiFixtures.modernPackage()
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let media = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: media) }
        let database = try AppDatabase.inMemory()
        let now = Date(timeIntervalSince1970: Double(AnkiFixtures.crt) + 20 * 86_400)

        let report = try ApkgImporter(database: database, mediaDirectory: media).importPackage(at: url, now: now)
        #expect(report.notesImported == 2)
        #expect(report.documentsCreated == 1)
        #expect(report.foldersCreated == 1)
        #expect(report.cardsCreated == 3)
        #expect(report.cardsWithProgress == 2)
        #expect(report.mediaFilesCopied == 0, "the fixture's media file is not referenced by any note")

        try database.reader.read { (db: Database) throws in
            let paths = try Self.pathKeys(db)
            let crt = Date(timeIntervalSince1970: Double(AnkiFixtures.crt))

            // Deck 考研政治::马原::唯物论 → folder / document / chapter node.
            let chapter = try #require(paths["考研政治 / 马原 / 唯物论"])
            #expect(chapter.qaCardMode == .none)

            let basic = try #require(paths["考研政治 / 马原 / 唯物论 / 物质的唯一特性？ #马原 #重点/哲学"])
            #expect(basic.parentID == chapter.id)
            #expect(basic.note == "客观实在性\n是物质的唯一特性")
            #expect(basic.qaCardMode == .note)
            let basicCards = try Self.cards(db, nodeID: basic.id!)
            #expect(basicCards.count == 1)
            let review = basicCards[0]
            #expect(review.state == .review)
            #expect(review.stability == 12.5, "FSRS memory state from cards.data is used verbatim")
            #expect(review.difficulty == 4.75)
            #expect(review.dueAt == crt.addingTimeInterval(30 * 86_400))
            #expect(review.scheduledDays == 12)
            #expect(review.reps == 5 && review.lapses == 1)
            #expect(!review.isSuspended)

            let clozeText = "物质是{{c1::不依赖于意识}}并能为{{c2::意识::认识}}所反映的客观实在"
            let cloze = try #require(paths["考研政治 / 马原 / 唯物论 / \(clozeText)"])
            #expect(cloze.note == "Extra 备注")
            #expect(cloze.qaCardMode == .none)
            let clozeCards = try Self.cards(db, nodeID: cloze.id!)
            #expect(clozeCards.map(\.clozeIndex) == [1, 2])
            #expect(clozeCards[0].state == .new)
            #expect(!clozeCards[0].isSuspended)
            // c2 sits in a filtered deck, suspended, without memory state → derived from ivl / ease.
            let c2 = clozeCards[1]
            #expect(c2.isSuspended)
            #expect(c2.state == .review)
            #expect(c2.stability == 4)
            #expect(abs(c2.difficulty - AnkiSchedulingMap.difficulty(fromEase: 2300)) < 1e-9)
            #expect(c2.dueAt == crt.addingTimeInterval(45 * 86_400), "home-deck due (odue) is used")
            #expect(c2.reps == 9 && c2.lapses == 3)

            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM anki_note_links") == 2)
            #expect(try String.fetchAll(db, sql: "SELECT anki_guid FROM anki_note_links ORDER BY anki_guid") == ["guidBasic", "guidCloze"])
            #expect(try Set(String.fetchAll(db, sql: "SELECT tag FROM node_tags")) == ["马原", "重点/哲学"])
        }
    }

    @Test("Re-importing the same package is idempotent and keeps local progress")
    func idempotentReimport() throws {
        let url = try AnkiFixtures.legacyPackage()
        defer { try? FileManager.default.removeItem(at: url) }
        let media = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: media) }
        let database = try AppDatabase.inMemory()
        let importer = ApkgImporter(database: database, mediaDirectory: media)
        try importer.importPackage(at: url, now: Self.t0)

        let counts = { try database.reader.read { (db: Database) throws in
            [try OutlineNode.fetchCount(db), try Flashcard.fetchCount(db), try Document.fetchCount(db), try Folder.fetchCount(db)]
        } }
        let before = try counts()

        // Local edits: text changed, review progress advanced on a card that was new.
        let clozeID = try database.reader.read { (db: Database) throws in
            try RowID.fetchOne(db, sql: "SELECT node_id FROM anki_note_links WHERE anki_guid = 'guidCloze'")!
        }
        try database.writer.write { db in
            try db.execute(sql: "UPDATE outline_nodes SET content = 'edited {{c1::x}} {{c2::y}}' WHERE id = ?", arguments: [clozeID])
            try db.execute(sql: "UPDATE flashcards SET state = 'review', stability = 99, reps = 1 WHERE node_id = ? AND cloze_index = 1", arguments: [clozeID])
        }

        let second = try importer.importPackage(at: url, now: Self.t0)
        #expect(second.notesImported == 0)
        #expect(second.notesUpdated == 2)
        #expect(second.documentsCreated == 0 && second.foldersCreated == 0 && second.nodesCreated == 0)
        #expect(try counts() == before)
        try database.reader.read { (db: Database) throws in
            let node = try #require(try OutlineNode.fetchOne(db, key: clozeID))
            #expect(node.content == "物质是{{c1::不依赖于意识}}并能为{{c2::意识::认识}}所反映的客观实在", "text is refreshed from Anki")
            let c1 = try #require(try Self.cards(db, nodeID: clozeID).first { $0.clozeIndex == 1 })
            #expect(c1.stability == 99 && c1.state == .review, "local review progress is never overwritten")
        }

        // Skip policy leaves nodes untouched.
        try database.writer.write { db in
            try db.execute(sql: "UPDATE outline_nodes SET content = 'mine {{c1::x}}' WHERE id = ?", arguments: [clozeID])
        }
        let third = try importer.importPackage(at: url, options: ApkgImportOptions(duplicatePolicy: .skip), now: Self.t0)
        #expect(third.notesSkipped == 2 && third.notesUpdated == 0 && third.notesImported == 0)
        try database.reader.read { (db: Database) throws in
            #expect(try OutlineNode.fetchOne(db, key: clozeID)?.content == "mine {{c1::x}}")
        }
    }

    @Test("resetScheduling imports every card as new")
    func resetScheduling() throws {
        let url = try AnkiFixtures.modernPackage()
        defer { try? FileManager.default.removeItem(at: url) }
        let database = try AppDatabase.inMemory()
        let report = try ApkgImporter(database: database, mediaDirectory: try Self.temporaryDirectory())
            .importPackage(at: url, options: ApkgImportOptions(resetScheduling: true, groupSubdecksAsChapters: false), now: Self.t0)
        #expect(report.cardsWithProgress == 0)
        try database.reader.read { (db: Database) throws in
            #expect(try Flashcard.filter(Column("state") != "new" || Column("is_suspended") == true).fetchCount(db) == 0)
            // groupSubdecksAsChapters = false → nested folders 考研政治 / 马原, document 唯物论.
            #expect(try Folder.fetchCount(db) == 2)
            #expect(try Document.fetchAll(db).map(\.title) == ["唯物论"])
        }
    }

    // MARK: Export

    /// Sample library + a document exercising Q&A+cloze nodes and nested clozes, with progress.
    static func makeLibrary() throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try database.writer.write { db in
            try SampleLibrary.install(db, now: t0)
            try SampleLibrary.insertDocument(db, title: "混合", folderID: nil, order: 3, items: [
                .init("问答与挖空 {{c1::同时}} 存在", note: "答案 **加粗**", qa: .note),
                .init("父节点 #章节", [
                    .init("子 {{c1::甲}} 与 {{c2::乙::提示}}", note: "附注"),
                    .init("问：列举？", qa: .children, [.init("条目一", [.init("细节 1a")]), .init("条目 *二*")]),
                ]),
            ], now: t0)

            let qa = try RowID.fetchOne(db, sql: "SELECT id FROM outline_nodes WHERE content = '二叉树第 i 层最多有多少个结点？'")!
            try db.execute(sql: """
                UPDATE flashcards SET state = 'review', stability = 12.34, difficulty = 6.2, due_at = ?,
                scheduled_days = 7, reps = 4, lapses = 1, last_review_at = ? WHERE node_id = ? AND cloze_index = 0
                """, arguments: [t0.addingTimeInterval(5 * 86_400 + 3 * 3_600).timeIntervalSince1970, t0.addingTimeInterval(-2 * 86_400).timeIntervalSince1970, qa])
            let bst = try RowID.fetchOne(db, sql: "SELECT id FROM outline_nodes WHERE content LIKE 'BST 查找%'")!
            try db.execute(sql: """
                UPDATE flashcards SET state = 'learning', stability = 0.5, difficulty = 7, due_at = ?, reps = 1,
                is_suspended = 1, last_review_at = ? WHERE node_id = ? AND cloze_index = 2
                """, arguments: [t0.addingTimeInterval(600).timeIntervalSince1970, t0.timeIntervalSince1970, bst])
        }
        return database
    }

    static func allDocumentIDs(_ database: AppDatabase) throws -> [RowID] {
        try database.reader.read { db in try RowID.fetchAll(db, sql: "SELECT id FROM documents ORDER BY sort_order, id") }
    }

    @Test("Exported package is a valid schema-11 collection readable by AnkiCollectionReader")
    func exportIsReadable() throws {
        let database = try Self.makeLibrary()
        let dir = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("out.apkg")
        let report = try ApkgExporter(database: database).export(documentIDs: try Self.allDocumentIDs(database), to: url, now: Self.t0)

        let expectedCards = try database.reader.read { db in try Flashcard.fetchCount(db) }
        #expect(report.cards == expectedCards)
        #expect(report.decks == ["示例::Memtree 使用指南", "示例::数据结构 · 树与二叉树", "混合"])
        #expect(report.warnings.isEmpty)

        let archive = try Archive(url: url, accessMode: .read)
        #expect(archive[AnkiSchema.Entry.collectionAnki21] != nil)
        #expect(archive[AnkiSchema.Entry.collectionAnki2] != nil)
        #expect(archive[AnkiSchema.Entry.media] != nil)

        let package = try ApkgPackage(contentsOf: url)
        defer { package.close() }
        #expect(package.format == .legacy2)
        let collection = try AnkiCollectionReader.read(at: package.collectionURL)
        #expect(collection.schemaVersion == 11)
        #expect(collection.notes.count == report.notes)
        #expect(collection.cards.count == report.cards)
        let types = Dictionary(uniqueKeysWithValues: collection.notetypes.values.map { ($0.name, $0) })
        #expect(types["MindAnki Basic"]?.kind == .standard)
        #expect(types["MindAnki Basic"]?.fieldNames == ["Front", "Back", "Breadcrumb"])
        #expect(types["MindAnki Cloze"]?.kind == .cloze)
        #expect(types["MindAnki Cloze"]?.fieldNames == ["Text", "Extra", "Breadcrumb"])
        #expect(types["MindAnki Cloze"]?.templates.first?.questionFormat.contains("{{cloze:Text}}") == true)
        let deckNames = Set(collection.decks.values.map(\.name))
        #expect(deckNames.isSuperset(of: ["Default", "示例", "示例::Memtree 使用指南", "示例::数据结构 · 树与二叉树", "混合"]))
        #expect(Set(collection.notes.map(\.guid)).count == collection.notes.count, "GUIDs are unique")

        // The Q&A + cloze node exports two notes with related GUIDs.
        let mixed = collection.notes.filter { $0.fields.first?.contains("问答与挖空") == true }
        #expect(mixed.count == 2)
        let mixedGuids = Set(mixed.map(\.guid))
        #expect(mixedGuids.contains { $0.hasSuffix(ApkgGUID.clozeSuffix) })
        let basicMixed = try #require(mixed.first { !$0.guid.hasSuffix(ApkgGUID.clozeSuffix) })
        #expect(basicMixed.fields == ["问答与挖空 同时 存在", "答案 <b>加粗</b>", ""])

        // Tags move to notes.tags; breadcrumbs keep the outline path.
        let child = try #require(collection.notes.first { $0.fields.first?.hasPrefix("子 {{c1::甲}}") == true })
        #expect(child.fields == ["子 {{c1::甲}} 与 {{c2::乙::提示}}", "附注", "父节点 #章节"])
        #expect(child.tags.isEmpty)
        let list = try #require(collection.notes.first { $0.fields.first == "问：列举？" })
        #expect(list.fields[1] == "<ul class=\"ma-children\"><li>条目一<ul><li>细节 1a</li></ul></li><li>条目 <i>二</i></li></ul>")

        // Scheduling: review card (days since crt) + suspended learning card (epoch seconds) + FSRS data.
        let crt = collection.createdAt
        let reviewNote = try #require(collection.notes.first { $0.fields.first == "二叉树第 i 层最多有多少个结点？" })
        let review = try #require(collection.cards.first { $0.noteID == reviewNote.id })
        #expect(review.type == .review && review.queue == .review)
        #expect(review.interval == 7 && review.reps == 4 && review.lapses == 1)
        #expect(review.memoryState == AnkiCard.MemoryState(stability: 12.34, difficulty: 6.2))
        let reviewDue = try #require(review.dueDate(collectionCreated: crt))
        #expect(abs(reviewDue.timeIntervalSince(Self.t0.addingTimeInterval(5 * 86_400 + 3 * 3_600))) < 86_400)
        #expect(review.easeFactor == AnkiSchedulingMap.ease(fromDifficulty: 6.2))

        let bstNote = try #require(collection.notes.first { $0.fields.first?.hasPrefix("BST 查找") == true })
        let learning = try #require(collection.cards.first { $0.noteID == bstNote.id && $0.ord == 1 })
        #expect(learning.type == .learning && learning.queue == .suspended)
        #expect(learning.due == Int64(Self.t0.timeIntervalSince1970) + 600)
        let firstCloze = try #require(collection.cards.first { $0.noteID == bstNote.id && $0.ord == 0 })
        #expect(firstCloze.type == .new && firstCloze.queue == .new && firstCloze.memoryState == nil)

        // csum / sfld follow Anki's definition; col JSON is well-formed.
        let queue = try DatabaseQueue(path: package.collectionURL.path)
        try queue.read { (db: Database) throws in
            for row in try Row.fetchAll(db, sql: "SELECT flds, sfld, csum FROM notes") {
                let flds: String = row["flds"]
                let first = String(flds.split(separator: AnkiSchema.fieldSeparator, omittingEmptySubsequences: false)[0])
                let sfld: String = row["sfld"]
                #expect(sfld == AnkiHTML.stripForSortField(first))
                #expect(row["csum"] as Int64 == AnkiChecksum.fieldChecksum(sfld))
            }
            let col = try #require(try Row.fetchOne(db, sql: "SELECT * FROM col"))
            #expect(col["ver"] as Int == 11)
            for column in ["conf", "models", "decks", "dconf", "tags"] {
                let text: String = col[column]
                #expect((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] != nil, "col.\(column)")
            }
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM cards c LEFT JOIN notes n ON n.id = c.nid WHERE n.id IS NULL") == 0)
        }
    }

    @Test("Export without scheduling writes only new cards")
    func exportWithoutScheduling() throws {
        let database = try Self.makeLibrary()
        let dir = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("plain.apkg")
        try ApkgExporter(database: database).export(
            documentIDs: try Self.allDocumentIDs(database), to: url,
            options: ApkgExportOptions(includeScheduling: false, includeMedia: false), now: Self.t0
        )
        let package = try ApkgPackage(contentsOf: url)
        let collection = try AnkiCollectionReader.read(at: package.collectionURL)
        #expect(collection.cards.allSatisfy { $0.type == .new && $0.queue == .new && $0.memoryState == nil })
        #expect(Set(collection.cards.map(\.due)).count == collection.cards.count, "new positions are unique")
    }

    @Test("Round trip: export → import into a fresh library preserves outline, cards and progress")
    func roundTrip() throws {
        let source = try Self.makeLibrary()
        let dir = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("roundtrip.apkg")
        let exported = try ApkgExporter(database: source).export(documentIDs: try Self.allDocumentIDs(source), to: url, now: Self.t0)

        let target = try AppDatabase.inMemory()
        let report = try ApkgImporter(database: target, mediaDirectory: dir.appendingPathComponent("media"))
            .importPackage(at: url, now: Self.t0.addingTimeInterval(60))
        #expect(report.notesImported + report.notesUpdated == exported.notes - 1, "the Q&A+cloze twin merges into one node")
        #expect(report.warnings.isEmpty)

        let sourcePaths = try source.reader.read { db in try Self.pathKeys(db) }
        let targetPaths = try target.reader.read { db in try Self.pathKeys(db) }
        let sourceCards = try source.reader.read { db in try Flashcard.fetchAll(db) }
        let targetCards = try target.reader.read { db in try Flashcard.fetchAll(db) }
        #expect(sourceCards.count == targetCards.count)

        let cardNodes = Set(sourceCards.map(\.nodeID))
        let sourceByID = Dictionary(uniqueKeysWithValues: sourcePaths.values.map { ($0.id!, $0) })
        for (path, node) in sourcePaths {
            // Card nodes and every descendant of a branch card (carried in its answer).
            var ancestor = node.parentID.flatMap { sourceByID[$0] }
            var inBranch = false
            while let a = ancestor {
                if a.qaCardMode == .children { inBranch = true; break }
                ancestor = a.parentID.flatMap { sourceByID[$0] }
            }
            let mustSurvive = cardNodes.contains(node.id!) || inBranch
            guard mustSurvive else { continue }
            let imported = try #require(targetPaths[path], "missing \(path)")
            #expect(imported.note == node.note, "\(path)")
            #expect(imported.qaCardMode == node.qaCardMode, "\(path)")
            let a = sourceCards.filter { $0.nodeID == node.id }.map { "\($0.cardType.rawValue)#\($0.clozeIndex)" }.sorted()
            let b = targetCards.filter { $0.nodeID == imported.id }.map { "\($0.cardType.rawValue)#\($0.clozeIndex)" }.sorted()
            #expect(a == b, "\(path)")
        }
        // Every imported node corresponds to a source node (no stray duplicates).
        for path in targetPaths.keys { #expect(sourcePaths[path] != nil, "unexpected \(path)") }

        try target.reader.read { (db: Database) throws in
            let qa = try Self.node(db, content: "二叉树第 i 层最多有多少个结点？")
            let card = try #require(try Self.cards(db, nodeID: qa.id!).first)
            #expect(card.state == .review)
            #expect(abs(card.stability - 12.34) < 1e-6)
            #expect(abs(card.difficulty - 6.2) < 1e-6)
            #expect(abs(card.dueAt.timeIntervalSince(Self.t0.addingTimeInterval(5 * 86_400 + 3 * 3_600))) < 86_400)
            #expect(card.scheduledDays == 7 && card.reps == 4 && card.lapses == 1)

            let bst = try Self.node(db, content: "BST 查找的平均时间复杂度为 {{c1::O(log n)}}，最坏为 {{c2::O(n)}}")
            let c2 = try #require(try Self.cards(db, nodeID: bst.id!).first { $0.clozeIndex == 2 })
            #expect(c2.isSuspended && c2.state == .learning)
            #expect(abs(c2.dueAt.timeIntervalSince(Self.t0.addingTimeInterval(600))) < 1)
            #expect(abs(c2.stability - 0.5) < 1e-6 && abs(c2.difficulty - 7) < 1e-6)

            let mixed = try Self.node(db, content: "问答与挖空 {{c1::同时}} 存在")
            #expect(mixed.qaCardMode == .note && mixed.note == "答案 **加粗**")
            #expect(try Self.cards(db, nodeID: mixed.id!).map(\.clozeIndex) == [0, 1])
        }

        // Importing the export again into the *source* library updates in place (derived GUIDs).
        let before = try source.reader.read { db in try OutlineNode.fetchCount(db) }
        let again = try ApkgImporter(database: source, mediaDirectory: dir.appendingPathComponent("media"))
            .importPackage(at: url, now: Self.t0)
        #expect(again.notesImported == 0 && again.nodesCreated == 0 && again.documentsCreated == 0)
        #expect(try source.reader.read { db in try OutlineNode.fetchCount(db) } == before)
    }

    // MARK: Media

    @Test("Media is exported, copied on import, renamed on collision and deduplicated by SHA-1")
    func media() throws {
        let dir = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sourceMedia = dir.appendingPathComponent("source-media", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceMedia, withIntermediateDirectories: true)
        let picture = Data("picture-bytes".utf8)
        let sound = Data("sound-bytes".utf8)
        try picture.write(to: sourceMedia.appendingPathComponent("pic 1.png"))
        try sound.write(to: sourceMedia.appendingPathComponent("a.mp3"))

        let source = try AppDatabase.inMemory()
        let docID = try source.writer.write { db in
            try SampleLibrary.insertDocument(db, title: "媒体", folderID: nil, order: 1, items: [
                .init("看图 ![](pic 1.png) 听 [sound:a.mp3]", note: "缺失 ![](missing.png)", qa: .note),
            ], now: Self.t0).id!
        }
        let url = dir.appendingPathComponent("media.apkg")
        let exported = try ApkgExporter(database: source, mediaDirectory: sourceMedia).export(documentIDs: [docID], to: url, now: Self.t0)
        #expect(exported.mediaFiles == 2)
        #expect(exported.missingMedia == ["missing.png"])

        let package = try ApkgPackage(contentsOf: url)
        #expect(Set(package.media.map(\.filename)) == ["pic 1.png", "a.mp3"])
        #expect(Set(package.media.map(\.archiveName)) == ["0", "1"])
        package.close()

        // Target library already owns a *different* "pic 1.png".
        let targetMedia = dir.appendingPathComponent("target-media", isDirectory: true)
        try FileManager.default.createDirectory(at: targetMedia, withIntermediateDirectories: true)
        try Data("other".utf8).write(to: targetMedia.appendingPathComponent("pic 1.png"))
        let target = try AppDatabase.inMemory()
        let importer = ApkgImporter(database: target, mediaDirectory: targetMedia)
        let report = try importer.importPackage(at: url, now: Self.t0)
        #expect(report.mediaFilesCopied == 2)
        #expect(try Data(contentsOf: targetMedia.appendingPathComponent("pic 1-1.png")) == picture)
        #expect(try Data(contentsOf: targetMedia.appendingPathComponent("a.mp3")) == sound)
        #expect(try Data(contentsOf: targetMedia.appendingPathComponent("pic 1.png")) == Data("other".utf8))
        try target.reader.read { (db: Database) throws in
            let node = try #require(try OutlineNode.fetchOne(db))
            #expect(node.content == "看图 ![](pic 1-1.png) 听 [sound:a.mp3]")
            let assets = try MediaAsset.order(Column("filename")).fetchAll(db)
            #expect(assets.map(\.filename) == ["a.mp3", "pic 1-1.png"])
            #expect(assets.first { $0.filename == "pic 1-1.png" }?.sha1 == SHA1.hexDigest(Array(picture)))
            #expect(assets.first { $0.filename == "a.mp3" }?.byteSize == sound.count)
        }

        // Importing into a fresh document of the same library reuses files by SHA-1.
        try target.writer.write { db in try db.execute(sql: "DELETE FROM documents") }
        let again = try importer.importPackage(at: url, now: Self.t0)
        #expect(again.mediaFilesCopied == 0 && again.mediaFilesReused == 2)
        try target.reader.read { (db: Database) throws in
            #expect(try OutlineNode.fetchOne(db)?.content == "看图 ![](pic 1-1.png) 听 [sound:a.mp3]")
            #expect(try MediaAsset.fetchCount(db) == 2)
        }
    }

    @Test("An invalid package fails without touching the library")
    func failedImportCleansUp() throws {
        let dir = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let garbage = dir.appendingPathComponent("broken.apkg")
        try Data("not a zip".utf8).write(to: garbage)
        let database = try AppDatabase.inMemory()
        #expect(throws: ApkgError.notAZipArchive) {
            try ApkgImporter(database: database, mediaDirectory: dir).importPackage(at: garbage)
        }
        let documents = try database.reader.read { db in try Document.fetchCount(db) }
        #expect(documents == 0)
    }
}
