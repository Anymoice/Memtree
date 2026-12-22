import Foundation
import GRDB
import Testing
@testable import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync

@Suite("Node formatting, map presentation and level expansion (schema v3)")
struct MindMapStyleTests {
    let db: AppDatabase
    let repo: OutlineRepository
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        db = try AppDatabase.inMemory()
        repo = OutlineRepository(db)
    }

    func node(_ id: RowID) throws -> OutlineNode {
        try #require(try db.reader.read { try OutlineNode.fetchOne($0, key: id) })
    }

    @Test func newColumnsHaveDefaults() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        #expect(doc.mapStructure == .balanced && doc.mapTheme == .mistSlate && doc.mapEdge == .elbow)
        let n = try repo.nodes(in: doc.id!)[0]
        #expect(n.heading == 0 && n.textStyle.isEmpty && n.textColor == nil && n.highlight == nil && !n.isDone)
        try db.reader.read { d in
            let row = try #require(try Row.fetchOne(d, sql: "SELECT map_structure, map_theme, map_edge FROM documents"))
            #expect(row["map_structure"] as String == "balanced")
            #expect(row["map_theme"] as String == "mistSlate")
            #expect(row["map_edge"] as String == "elbow")
        }
        // CHECK constraints guard raw values.
        #expect(throws: (any Error).self) {
            try db.writer.write { try $0.execute(sql: "UPDATE outline_nodes SET heading = 7") }
        }
        #expect(throws: (any Error).self) {
            try db.writer.write { try $0.execute(sql: "UPDATE outline_nodes SET text_style = 16") }
        }
    }

    @Test func formattingToggles() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        let a = try repo.nodes(in: doc.id!)[0].id!
        let b = try repo.insertNode(documentID: doc.id!, .after(a), content: "b", now: t0).id!

        try repo.toggleTextStyle([a], .bold, now: t0)
        #expect(try node(a).textStyle == .bold)
        // Mixed selection → add to all.
        try repo.toggleTextStyle([a, b], .bold, now: t0)
        #expect(try node(a).textStyle == .bold && node(b).textStyle == .bold)
        // Uniform selection → remove from all.
        try repo.toggleTextStyle([a, b], .bold, now: t0)
        #expect(try node(a).textStyle.isEmpty && node(b).textStyle.isEmpty)

        try repo.toggleTextStyle([a], [.italic, .underline], now: t0)
        #expect(try node(a).textStyle == [.italic, .underline])

        try repo.setHeading([a], 9, now: t0)
        #expect(try node(a).heading == 4)
        try repo.setTextColor([a], .red, now: t0)
        try repo.setHighlight([a], .yellow, now: t0)
        let later = t0.addingTimeInterval(50)
        try repo.toggleDone([a, b], now: later)
        var n = try node(a)
        #expect(n.textColor == .red && n.highlight == .yellow && n.isDone && n.updatedAt == later)
        #expect(try node(b).isDone)
        try repo.toggleDone([a, b], now: later)
        #expect(try !node(a).isDone && !node(b).isDone)

        try repo.clearFormatting([a], now: later)
        n = try node(a)
        #expect(n.heading == 0 && n.textStyle.isEmpty && n.textColor == nil && n.highlight == nil)

        // Duplicate keeps formatting.
        try repo.setHeading([b], 2, now: t0)
        try repo.toggleTextStyle([b], .strikethrough, now: t0)
        let copy = try repo.duplicate(b, now: t0)
        let c = try node(copy.id!)
        #expect(c.heading == 2 && c.textStyle == .strikethrough)
    }

    @Test func unchangedFormatDoesNotTouchClock() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        let a = try repo.nodes(in: doc.id!)[0].id!
        try repo.setHeading([a], 0, now: t0.addingTimeInterval(999))
        #expect(try node(a).updatedAt == t0)
    }

    @Test func mapPresentationPersists() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        try repo.setMapPresentation(doc.id!, structure: .down, now: t0.addingTimeInterval(5))
        try repo.setMapPresentation(doc.id!, theme: .inkDraft, edge: .orthogonal, now: t0.addingTimeInterval(6))
        let d = try #require(try db.reader.read { try Document.fetchOne($0, key: doc.id!) })
        #expect(d.mapStructure == .down && d.mapTheme == .inkDraft && d.mapEdge == .orthogonal)
        #expect(d.updatedAt == t0.addingTimeInterval(6))
        #expect(throws: OutlineError.self) { try repo.setMapPresentation(9999, theme: .pulseCoral) }
    }

    @Test func mapPresentationIsQueuedForSync() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        let sync = SyncRepository(db)
        try sync.markSent(try sync.pendingChanges())
        try repo.setMapPresentation(doc.id!, structure: .tree, now: t0.addingTimeInterval(1))
        let pending = try sync.pendingChanges()
        #expect(pending.map(\.entity) == [.document])
        let record = try #require(try sync.records(for: pending).first)
        #expect(record["map_structure"].textValue == "tree")
        #expect(record["map_theme"].textValue == "mistSlate")
    }

    @Test func styleFieldsRoundTripThroughSync() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        let a = try repo.nodes(in: doc.id!)[0].id!
        try repo.updateNode(a, content: "styled", now: t0)
        try repo.setHeading([a], 1, now: t0)
        try repo.toggleTextStyle([a], [.bold, .italic], now: t0)
        try repo.setTextColor([a], .teal, now: t0)
        try repo.setHighlight([a], .purple, now: t0)
        try repo.toggleDone([a], now: t0)
        try repo.setMapPresentation(doc.id!, structure: .left, theme: .deepDive, edge: .curve, now: t0)

        let sync = SyncRepository(db)
        try sync.resetOutboxForFullUpload()
        let records = try sync.records(for: try sync.pendingChanges(limit: 10_000))

        let target = try AppDatabase.inMemory()
        let result = try SyncRepository(target).apply(records)
        #expect(result.failed.isEmpty && result.deferred.isEmpty)
        let node = try #require(try target.reader.read { try OutlineNode.filter(Column("content") == "styled").fetchOne($0) })
        #expect(node.heading == 1 && node.textStyle == [.bold, .italic])
        #expect(node.textColor == .teal && node.highlight == .purple && node.isDone)
        let d = try #require(try target.reader.read { try Document.fetchOne($0, key: node.documentID) })
        #expect(d.mapStructure == .left && d.mapTheme == .deepDive && d.mapEdge == .curve)
    }

    @Test func recordsFromOlderPeersUseDefaults() throws {
        let source = try AppDatabase.inMemory()
        let srepo = OutlineRepository(source)
        let doc = try srepo.createDocument(title: "Old", now: t0)
        let n = try srepo.nodes(in: doc.id!)[0].id!
        try srepo.updateNode(n, content: "old node", now: t0)
        let sync = SyncRepository(source)
        try sync.resetOutboxForFullUpload()
        let v3Keys: Set<String> = ["map_structure", "map_theme", "map_edge", "heading", "text_style", "text_color", "highlight", "is_done"]
        let records = try sync.records(for: try sync.pendingChanges(limit: 1000)).map { r -> SyncRecord in
            var r = r
            for k in v3Keys { r.fields[k] = nil }
            return r
        }
        let target = try AppDatabase.inMemory()
        let result = try SyncRepository(target).apply(records)
        #expect(result.failed.isEmpty)
        let node = try #require(try target.reader.read { try OutlineNode.filter(Column("content") == "old node").fetchOne($0) })
        #expect(node.heading == 0 && node.textStyle.isEmpty && !node.isDone)
        let d = try #require(try target.reader.read { try Document.fetchOne($0, key: node.documentID) })
        #expect(d.mapStructure == .balanced && d.mapTheme == .mistSlate && d.mapEdge == .elbow)
    }

    /// root ─ a ─ a1 ─ a11
    ///      └ b ─ b1
    @Test func expandToLevel() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        let a = try repo.nodes(in: doc.id!)[0].id!
        let a1 = try repo.insertNode(documentID: doc.id!, .lastChild(of: a), content: "a1").id!
        let a11 = try repo.insertNode(documentID: doc.id!, .lastChild(of: a1), content: "a11").id!
        _ = try repo.insertNode(documentID: doc.id!, .lastChild(of: a11), content: "a111")
        let b = try repo.insertNode(documentID: doc.id!, .after(a), content: "b").id!
        _ = try repo.insertNode(documentID: doc.id!, .lastChild(of: b), content: "b1")

        try repo.expand(documentID: doc.id!, toLevel: 1)
        #expect(try node(a).isCollapsed && node(b).isCollapsed)

        try repo.expand(documentID: doc.id!, toLevel: 2)
        #expect(try !node(a).isCollapsed && !node(b).isCollapsed && node(a1).isCollapsed)
        var rows = try repo.tree(for: doc.id!).visibleRows().map(\.depth)
        #expect(rows.max() == 1)

        try repo.expand(documentID: doc.id!, toLevel: 3)
        #expect(try !node(a1).isCollapsed && node(a11).isCollapsed)
        rows = try repo.tree(for: doc.id!).visibleRows().map(\.depth)
        #expect(rows.max() == 2)

        try repo.expand(documentID: doc.id!, toLevel: 99)
        rows = try repo.tree(for: doc.id!).visibleRows().map(\.depth)
        #expect(rows.max() == 3)

        // Relative to a subtree.
        try repo.expand(documentID: doc.id!, under: a, toLevel: 1)
        #expect(try node(a1).isCollapsed && !node(b).isCollapsed)
    }

    @Test func branchCardToggleAndProjection() throws {
        let doc = try repo.createDocument(title: "D", now: t0)
        let a = try repo.nodes(in: doc.id!)[0].id!
        try repo.updateNode(a, content: "Topic", note: .some("hint"))
        let k1 = try repo.insertNode(documentID: doc.id!, .lastChild(of: a), content: "k1").id!
        _ = try repo.insertNode(documentID: doc.id!, .lastChild(of: k1), content: "k1a")
        _ = try repo.insertNode(documentID: doc.id!, .lastChild(of: a), content: "k2")
        // Collapsing must not hide anything from the card.
        try repo.setCollapsed(k1, true)

        #expect(try repo.toggleQACard(a) == .children)
        let card = try #require(try db.reader.read { try Flashcard.filter(Column("node_id") == a).fetchOne($0) })
        #expect(card.cardType == .qaChildren)
        let p = try #require(CardProjection(card: card, tree: try repo.tree(for: doc.id!)))
        #expect(p.branch.map(\.text) == ["k1", "k1a", "k2"])
        #expect(p.backText.contains("  • k1a"))
        #expect(try repo.toggleQACard(a) == .none)
    }

    @Test func folderColorAndWritingStatsPersistAndSync() throws {
        let folder = try repo.createFolder(name: "计算机", color: .teal, now: t0)
        #expect(folder.color == .teal)
        try repo.setFolderColor(folder.id!, .purple)
        let updatedFolder = try #require(try db.reader.read { try Folder.fetchOne($0, key: folder.id!) })
        #expect(updatedFolder.color == .purple)

        let doc = try repo.createDocument(title: "计网", folderID: folder.id, mapTheme: .voyageBlue, now: t0)
        let stats = StatisticsRepository(db)
        try stats.recordTypedCharacters(42, documentID: doc.id!, now: t0)
        try stats.recordTypedCharacters(18, documentID: doc.id!, now: t0)
        let overview = try stats.overview(now: t0)
        #expect(overview.todayTypedChars == 60)
        #expect(overview.totalTypedChars == 60)
        let daily = try stats.dailyWriting(days: 7, documentID: doc.id!, now: t0)
        #expect(daily.last?.typedChars == 60)

        // Verify folder color round-trips through SyncRepository
        let sync = SyncRepository(db)
        try sync.resetOutboxForFullUpload()
        let records = try sync.records(for: try sync.pendingChanges(limit: 1000))
        let target = try AppDatabase.inMemory()
        let res = try SyncRepository(target).apply(records)
        #expect(res.failed.isEmpty && res.deferred.isEmpty)
        let syncedFolder = try #require(try target.reader.read { try Folder.filter(Column("name") == "计算机").fetchOne($0) })
        #expect(syncedFolder.color == .purple)
        let syncedDoc = try #require(try target.reader.read { try Document.filter(Column("title") == "计网").fetchOne($0) })
        #expect(syncedDoc.mapTheme == .voyageBlue)
    }
}
