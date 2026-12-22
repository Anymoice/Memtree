import Foundation
import GRDB
import Testing
@testable import MindAnkiDatabase
import MindAnkiFSRS
import MindAnkiModels

@Suite("iCloud sync repository")
struct SyncRepositoryTests {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: Helpers

    struct Library {
        let folderID: RowID
        let subFolderID: RowID
        let documentID: RowID
        let rootID: RowID
        let childID: RowID
        let grandchildID: RowID
    }

    /// Folder › Sub › Doc with a cloze root, a Q&A child and a grandchild; two cards graded.
    @discardableResult
    func seedLibrary(_ db: AppDatabase) throws -> Library {
        let repo = OutlineRepository(db)
        let folder = try repo.createFolder(name: "Folder", now: t0)
        let sub = try repo.createFolder(name: "Sub", parentID: folder.id, now: t0)
        let doc = try repo.createDocument(title: "Doc", folderID: sub.id, now: t0)
        let root = try repo.nodes(in: doc.id!)[0]
        try repo.updateNode(root.id!, content: "{{c1::Alpha}} and {{c2::Beta}} #tag", now: t0)
        let child = try repo.insertNode(documentID: doc.id!, .lastChild(of: root.id), content: "Question", now: t0)
        try repo.updateNode(child.id!, note: .some("Answer"), now: t0)
        try repo.setQAMode(child.id!, .note, now: t0)
        let grand = try repo.insertNode(documentID: doc.id!, .lastChild(of: child.id), content: "deep #x/y", now: t0)
        let cards = try db.reader.read { try Flashcard.order(Column("id")).fetchAll($0) }
        let review = ReviewRepository(db)
        try review.grade(cardID: cards[0].id!, rating: .good, scheduler: FSRSScheduler(), now: t0)
        try review.grade(cardID: cards[1].id!, rating: .again, scheduler: FSRSScheduler(), durationMs: 1500, now: t0.addingTimeInterval(60))
        return Library(folderID: folder.id!, subFolderID: sub.id!, documentID: doc.id!,
                       rootID: root.id!, childID: child.id!, grandchildID: grand.id!)
    }

    func outbox(_ db: AppDatabase) throws -> [String: String] {
        try db.reader.read { d in
            var map: [String: String] = [:]
            for row in try Row.fetchAll(d, sql: "SELECT entity, sync_id, op FROM sync_outbox") {
                map["\(row["entity"] as String):\(row["sync_id"] as String)"] = row["op"]
            }
            return map
        }
    }

    func syncID(_ db: AppDatabase, _ entity: SyncEntity, _ id: RowID) throws -> String {
        try #require(try SyncRepository(db).syncID(for: entity, rowID: id))
    }

    /// Every record of a database (what a full upload would send).
    func exportAll(_ db: AppDatabase) throws -> [SyncRecord] {
        let sync = SyncRepository(db)
        try sync.resetOutboxForFullUpload()
        let changes = try sync.pendingChanges(limit: 100_000)
        return try sync.records(for: changes)
    }

    /// Records keyed by sync id (cards by slot so independent ids still compare).
    func snapshot(_ db: AppDatabase) throws -> [String: SyncRecord] {
        var map: [String: SyncRecord] = [:]
        for var record in try exportAll(db) {
            var key = "\(record.entity.rawValue):\(record.syncID)"
            if record.entity == .card {
                key = "card:\(record["node_sync_id"].textValue ?? "")#\(record["cloze_index"].intValue ?? -1)"
            }
            record.fields["updated_at"] = record.entity == .document ? nil : record.fields["updated_at"]
            map[key] = record
        }
        return map
    }

    func approximatelyEqual(_ a: SyncRecord, _ b: SyncRecord) -> Bool {
        guard a.entity == b.entity, Set(a.fields.keys) == Set(b.fields.keys) else { return false }
        for (key, lhs) in a.fields {
            let rhs = b.fields[key] ?? .null
            switch (lhs, rhs) {
            case (.date(let x), .date(let y)):
                if abs(x.timeIntervalSince1970 - y.timeIntervalSince1970) > 1e-6 { return false }
            case (.double(let x), .double(let y)):
                if abs(x - y) > 1e-9 { return false }
            default:
                if lhs != rhs { return false }
            }
        }
        return true
    }

    // MARK: Outbox

    @Test("Migration backfills sync ids and clocks for pre-existing rows")
    func migrationBackfill() throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.makeConfiguration())
        var v1 = DatabaseMigrator()
        v1.registerMigration("v1_initial_schema") { db in try db.execute(sql: try SchemaResource.sql(named: "SchemaV1")) }
        try v1.migrate(queue)
        try queue.write { d in
            try d.execute(sql: "INSERT INTO folders (name, created_at) VALUES ('F', 10)")
            try d.execute(sql: "INSERT INTO documents (title, created_at, updated_at) VALUES ('D', 10, 20)")
            try d.execute(sql: "INSERT INTO outline_nodes (document_id, sort_order, created_at, updated_at) VALUES (1, 1, 10, 20)")
            try d.execute(sql: """
                INSERT INTO flashcards (document_id, node_id, card_type, cloze_index, due_at, created_at, last_review_at)
                VALUES (1, 1, 'qa_note', 0, 0, 10, 30)
                """)
            try d.execute(sql: """
                INSERT INTO review_logs (card_id, rating, state_before, stability_before, difficulty_before,
                                         elapsed_days, scheduled_days, reviewed_at) VALUES (1, 3, 'new', 0, 0, 0, 0, 30)
                """)
        }
        let db = try AppDatabase(queue)
        try db.reader.read { d in
            for table in ["folders", "documents", "outline_nodes", "flashcards", "review_logs"] {
                let ids = try String.fetchAll(d, sql: "SELECT sync_id FROM \(table)")
                #expect(ids.count == 1 && ids[0].count == 32, "\(table)")
            }
            #expect(try Double.fetchOne(d, sql: "SELECT updated_at FROM folders") == 10)
            #expect(try Double.fetchOne(d, sql: "SELECT updated_at FROM flashcards") == 30)
            #expect(try Int.fetchOne(d, sql: "SELECT COUNT(*) FROM sync_outbox") == 0)
        }
        // Existing records still decode.
        #expect(try db.reader.read { try Flashcard.fetchAll($0) }.count == 1)
    }

    @Test("Inserts, updates and deletes are queued in the outbox")
    func outboxPopulation() throws {
        let db = try AppDatabase.inMemory()
        let sync = SyncRepository(db)
        let repo = OutlineRepository(db)
        let lib = try seedLibrary(db)

        let folderSID = try syncID(db, .folder, lib.folderID)
        let docSID = try syncID(db, .document, lib.documentID)
        let rootSID = try syncID(db, .node, lib.rootID)
        var box = try outbox(db)
        #expect(box["folder:\(folderSID)"] == "upsert")
        #expect(box["document:\(docSID)"] == "upsert")
        #expect(box["node:\(rootSID)"] == "upsert")
        #expect(box.keys.filter { $0.hasPrefix("card:") }.count == 3)
        #expect(box.keys.filter { $0.hasPrefix("reviewLog:") }.count == 2)

        // Ordering: parents first.
        let pending = try sync.pendingChanges(limit: 1000)
        let ranks = pending.map(\.entity.dependencyOrder)
        #expect(ranks == ranks.sorted())

        try sync.markSent(pending)
        #expect(try sync.pendingCount() == 0)

        // Update: only the node (document touch of updated_at is not a document change).
        try repo.updateNode(lib.grandchildID, content: "changed", now: t0.addingTimeInterval(100))
        box = try outbox(db)
        let grandchildSID = try syncID(db, .node, lib.grandchildID)
        #expect(box == ["node:\(grandchildSID)": "upsert"])

        // Folder rename bumps its clock.
        let before = try #require(try sync.record(for: .folder, syncID: folderSID)?.updatedAt)
        try repo.renameFolder(lib.folderID, to: "Renamed")
        let after = try #require(try sync.record(for: .folder, syncID: folderSID)?.updatedAt)
        #expect(after > before)
        #expect(try outbox(db)["folder:\(folderSID)"] == "upsert")

        // Card review bumps the card clock past the review time.
        try sync.markSent(try sync.pendingChanges())
        let card = try db.reader.read { try Flashcard.filter(Column("node_id") == lib.childID).fetchOne($0) }!
        let cardSID = try syncID(db, .card, card.id!)
        let clock0 = try #require(try sync.record(for: .card, syncID: cardSID)?.updatedAt)
        try ReviewRepository(db).grade(cardID: card.id!, rating: .easy, scheduler: FSRSScheduler(), now: t0)
        let clock1 = try #require(try sync.record(for: .card, syncID: cardSID)?.updatedAt)
        #expect(clock1 > clock0)
        box = try outbox(db)
        #expect(box["card:\(cardSID)"] == "upsert")
        #expect(box.keys.filter { $0.hasPrefix("reviewLog:") }.count == 1)

        // Delete cascades: document, nodes and cards are queued as deletions.
        try sync.markSent(try sync.pendingChanges())
        let nodeSIDs = try db.reader.read { try String.fetchAll($0, sql: "SELECT sync_id FROM outline_nodes") }
        try repo.deleteDocument(lib.documentID)
        box = try outbox(db)
        #expect(box["document:\(docSID)"] == "delete")
        for sid in nodeSIDs { #expect(box["node:\(sid)"] == "delete") }
        #expect(box["card:\(cardSID)"] == "delete")
        // Review logs survive (card_id → NULL) and are re-uploaded unlinked.
        #expect(box.keys.filter { $0.hasPrefix("reviewLog:") }.count == 3)
        let deletes = try sync.pendingChanges().filter { $0.op == .delete }.map(\.entity.dependencyOrder)
        #expect(deletes == deletes.sorted(by: >))
    }

    @Test("markSent keeps a change that was modified after it was read")
    func markSentIsSequenceAware() throws {
        let db = try AppDatabase.inMemory()
        let sync = SyncRepository(db)
        let repo = OutlineRepository(db)
        let doc = try repo.createDocument(title: "D", now: t0)
        let stale = try sync.pendingChanges()
        try repo.renameDocument(doc.id!, to: "D2", now: t0.addingTimeInterval(1))
        try sync.markSent(stale)
        let left = try sync.pendingChanges()
        #expect(left.map(\.entity) == [.document])
        try sync.markSent(left)
        #expect(try sync.pendingCount() == 0)
    }

    @Test("Outbox triggers are suppressed while applying remote changes")
    func suppressionWhileApplying() throws {
        let source = try AppDatabase.inMemory()
        try seedLibrary(source)
        let records = try exportAll(source)

        let target = try AppDatabase.inMemory()
        let result = try SyncRepository(target).apply(records)
        #expect(result.failed.isEmpty && result.deferred.isEmpty)
        #expect(try SyncRepository(target).pendingCount() == 0)
        let flag = try target.reader.read { try Int.fetchOne($0, sql: "SELECT applying_remote FROM sync_flags") }
        #expect(flag == 0)

        // Local edits after the apply are captured again.
        try OutlineRepository(target).createFolder(name: "Local")
        #expect(try SyncRepository(target).pendingCount() == 1)
    }

    // MARK: Apply

    @Test("Full export → import into an empty database reproduces tree, cards and logs")
    func roundTrip() throws {
        let a = try AppDatabase.inMemory()
        let lib = try seedLibrary(a)
        let records = try exportAll(a)
        #expect(records.count == 2 + 1 + 3 + 3 + 2)

        let b = try AppDatabase.inMemory()
        // Children first to exercise dependency sorting.
        let result = try SyncRepository(b).apply(records.reversed())
        #expect(result.failed.isEmpty)
        #expect(result.deferred.isEmpty)
        #expect(result.applied.count == records.count)
        // Applying remote records never queues uploads.
        #expect(try SyncRepository(b).pendingCount() == 0)

        let snapA = try snapshot(a)
        let snapB = try snapshot(b)
        #expect(Set(snapA.keys) == Set(snapB.keys))
        for (key, recA) in snapA {
            let recB = try #require(snapB[key], "\(key) missing")
            #expect(approximatelyEqual(recA, recB), "\(key): \(recA.fields) vs \(recB.fields)")
        }

        // Same card sync ids (the projection generated during apply adopted the remote ids).
        let cardsA = try a.reader.read { try String.fetchAll($0, sql: "SELECT sync_id FROM flashcards ORDER BY sync_id") }
        let cardsB = try b.reader.read { try String.fetchAll($0, sql: "SELECT sync_id FROM flashcards ORDER BY sync_id") }
        #expect(cardsA == cardsB)

        // Tree shape and derived data.
        let docB = try #require(try SyncRepository(b).rowID(for: .document, syncID: try syncID(a, .document, lib.documentID)))
        let treeA = try OutlineRepository(a).nodes(in: lib.documentID).map { [$0.content, $0.note ?? ""] }
        let treeB = try OutlineRepository(b).nodes(in: docB).map { [$0.content, $0.note ?? ""] }
        #expect(treeA == treeB)
        let tags = try b.reader.read { try String.fetchAll($0, sql: "SELECT tag FROM node_tags ORDER BY tag") }
        #expect(tags == ["tag", "x/y"])
        let fts = try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM outline_nodes_fts WHERE outline_nodes_fts MATCH 'Alpha'") }
        #expect(fts == 1)
        let reviewedB = try b.reader.read { try Int.fetchOne($0, sql: "SELECT SUM(reps) FROM flashcards") }
        #expect(reviewedB == 2)
        let linkedLogs = try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM review_logs WHERE card_id IS NOT NULL") }
        #expect(linkedLogs == 2)

        // Re-applying is idempotent.
        let again = try SyncRepository(b).apply(records)
        #expect(again.failed.isEmpty && again.deferred.isEmpty)
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM flashcards") } == 3)
    }

    @Test("Last writer wins on updated_at")
    func lastWriterWins() throws {
        let a = try AppDatabase.inMemory()
        let lib = try seedLibrary(a)
        let b = try AppDatabase.inMemory()
        try SyncRepository(b).apply(try exportAll(a))
        let sync = SyncRepository(b)

        let nodeSID = try syncID(a, .node, lib.grandchildID)
        let localB = try #require(try sync.rowID(for: .node, syncID: nodeSID))
        try OutlineRepository(b).updateNode(localB, content: "local edit", now: t0.addingTimeInterval(1000))
        try sync.markSent(try sync.pendingChanges())

        // Older remote → skipped, local kept and re-queued.
        var remote = try #require(try SyncRepository(a).record(for: .node, syncID: nodeSID))
        remote["content"] = .text("stale remote")
        remote["updated_at"] = .date(t0.addingTimeInterval(500))
        var result = try sync.apply([remote])
        #expect(result.skipped == [remote.id])
        #expect(try OutlineRepository(b).node(localB)?.content == "local edit")
        #expect(try outbox(b)["node:\(nodeSID)"] == "upsert")

        // Newer remote → applied, card projection follows the new text.
        remote["content"] = .text("{{c1::fresh}}")
        remote["updated_at"] = .date(t0.addingTimeInterval(2000))
        result = try sync.apply([remote])
        #expect(result.applied == [remote.id])
        #expect(try OutlineRepository(b).node(localB)?.content == "{{c1::fresh}}")
        let cards = try b.reader.read { try Flashcard.filter(Column("node_id") == localB).fetchAll($0) }
        #expect(cards.map(\.clozeIndex) == [1])

        // Folders: equal clocks → remote wins (idempotent), older → skipped.
        let folderSID = try syncID(a, .folder, lib.folderID)
        var folder = try #require(try SyncRepository(a).record(for: .folder, syncID: folderSID))
        folder["name"] = .text("Old name")
        folder["updated_at"] = .date(t0.addingTimeInterval(-10))
        try OutlineRepository(b).renameFolder(try #require(try sync.rowID(for: .folder, syncID: folderSID)), to: "Local name")
        result = try sync.apply([folder])
        #expect(result.skipped == [folder.id])
        #expect(try sync.record(for: .folder, syncID: folderSID)?["name"] == .text("Local name"))

        // Cards: newer remote FSRS state replaces the local one.
        let cardSID = try a.reader.read { try String.fetchOne($0, sql: "SELECT sync_id FROM flashcards WHERE node_id = ?", arguments: [lib.childID]) }!
        var card = try #require(try SyncRepository(a).record(for: .card, syncID: cardSID))
        card["reps"] = .int(9)
        card["state"] = .text("review")
        card["updated_at"] = .date(Date().addingTimeInterval(3600))
        result = try sync.apply([card])
        #expect(result.applied == [card.id])
        #expect(try sync.record(for: .card, syncID: cardSID)?["reps"] == .int(9))
    }

    @Test("Records whose parent is missing are deferred and land on retry")
    func deferredParents() throws {
        let a = try AppDatabase.inMemory()
        try seedLibrary(a)
        let records = try exportAll(a)
        let b = try AppDatabase.inMemory()
        let sync = SyncRepository(b)

        // Without folders/documents nothing below can land.
        let withoutContainers = records.filter { $0.entity != .folder && $0.entity != .document }
        var result = try sync.apply(withoutContainers)
        #expect(result.applied.isEmpty)
        #expect(Set(result.deferred.map(\.id)) == Set(withoutContainers.map(\.id)))

        // Only the sub-folder: its parent folder is missing.
        let folders = records.filter { $0.entity == .folder }
        let sub = try #require(folders.first { $0["parent_sync_id"].textValue != nil })
        result = try sync.apply([sub])
        #expect(result.deferred.map(\.id) == [sub.id])

        // Retry with everything that was deferred plus the containers.
        let containers = records.filter { $0.entity == .folder || $0.entity == .document }
        result = try sync.apply(result.deferred + withoutContainers + containers)
        #expect(result.deferred.isEmpty && result.failed.isEmpty)
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM outline_nodes") } == 3)
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM flashcards") } == 3)
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM review_logs WHERE card_id IS NOT NULL") } == 2)
    }

    @Test("Remote deletions propagate and cascade")
    func deletionPropagation() throws {
        let a = try AppDatabase.inMemory()
        let lib = try seedLibrary(a)
        let b = try AppDatabase.inMemory()
        try SyncRepository(b).apply(try exportAll(a))
        try SyncRepository(a).markSent(try SyncRepository(a).pendingChanges(limit: 1000))

        let grandSID = try syncID(a, .node, lib.grandchildID)
        let childSID = try syncID(a, .node, lib.childID)

        // Delete the Q&A child (and its grandchild + card) on A.
        try OutlineRepository(a).deleteNode(lib.childID)
        let deletions = try SyncRepository(a).pendingChanges().filter { $0.op == .delete }
        #expect(Set(deletions.map(\.entity)) == [.node, .card])
        #expect(deletions.count == 3)

        // A pending local edit on B of a node that is being deleted must not resurrect it.
        let grandB = try #require(try SyncRepository(b).rowID(for: .node, syncID: grandSID))
        try OutlineRepository(b).updateNode(grandB, content: "edited on B")

        let result = try SyncRepository(b).apply([], deletions: deletions.map { ($0.entity, $0.syncID) })
        // Cascades may remove some named rows first; the explicitly deleted parent is always reported.
        #expect(result.deleted.contains(SyncRecordID(entity: .node, syncID: childSID)))
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM outline_nodes") } == 1)
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM flashcards") } == 2)
        #expect(try SyncRepository(b).pendingCount() == 0)

        // Deleting a folder remotely cascades to its documents.
        let folderSID = try syncID(a, .folder, lib.folderID)
        try SyncRepository(b).apply([], deletions: [(.folder, folderSID)])
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM documents") } == 0)
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM review_logs WHERE card_id IS NULL") } == 2)
        // Unknown ids are ignored.
        #expect(try SyncRepository(b).apply([], deletions: [(.node, "nope")]).deleted.isEmpty)
    }

    @Test("Independently generated cards for the same slot merge onto one canonical id")
    func cardSlotMerge() throws {
        let a = try AppDatabase.inMemory()
        let lib = try seedLibrary(a)
        let records = try exportAll(a)
        let b = try AppDatabase.inMemory()
        let sync = SyncRepository(b)

        // Batch 1: structure only → B projects its own (new) cards.
        try sync.apply(records.filter { $0.entity != .card && $0.entity != .reviewLog })
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM flashcards") } == 3)

        // Batch 2: A's reviewed cards + logs arrive.
        let result = try sync.apply(records.filter { $0.entity == .card || $0.entity == .reviewLog })
        #expect(result.failed.isEmpty && result.deferred.isEmpty)
        let cardsB = try b.reader.read { try Flashcard.fetchAll($0) }
        #expect(cardsB.count == 3)
        #expect(cardsB.map(\.reps).reduce(0, +) == 2)
        #expect(try b.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM review_logs WHERE card_id IS NOT NULL") } == 2)

        // Each slot converges on min(syncA, syncB); the loser id is deleted or A adopts ours.
        let pendingB = try sync.pendingChanges(limit: 100)
        #expect(pendingB.allSatisfy { $0.entity == .card })
        #expect(pendingB.count >= 3)
        let rootSID = try syncID(a, .node, lib.rootID)
        let snapA = try snapshot(a)
        let snapB = try snapshot(b)
        for c in 1...2 {
            let key = "card:\(rootSID)#\(c)"
            #expect(snapA[key]?["reps"] == snapB[key]?["reps"])
        }

        // Feed B's card uploads back to A: A converges on the same ids without losing history.
        let upserts = try sync.records(for: pendingB)
        let deletes = pendingB.filter { $0.op == .delete }.map { ($0.entity, $0.syncID) }
        let back = try SyncRepository(a).apply(upserts, deletions: deletes)
        #expect(back.failed.isEmpty && back.deferred.isEmpty)
        let idsA = try a.reader.read { try String.fetchAll($0, sql: "SELECT sync_id FROM flashcards ORDER BY sync_id") }
        let idsB = try b.reader.read { try String.fetchAll($0, sql: "SELECT sync_id FROM flashcards ORDER BY sync_id") }
        #expect(idsA == idsB)
        #expect(try a.reader.read { try Int.fetchOne($0, sql: "SELECT SUM(reps) FROM flashcards") } == 2)
        #expect(try a.reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM review_logs WHERE card_id IS NOT NULL") } == 2)
    }

    @Test("Malformed records are reported as failures without aborting the batch")
    func malformedRecords() throws {
        let db = try AppDatabase.inMemory()
        let good = SyncRecord(entity: .folder, syncID: "f1", fields: [
            "name": .text("Ok"), "sort_order": .double(1), "created_at": .date(t0), "updated_at": .date(t0),
        ])
        let bad = SyncRecord(entity: .folder, syncID: "f2", fields: ["sort_order": .double(1)])
        let result = try SyncRepository(db).apply([bad, good])
        #expect(result.applied == [good.id])
        #expect(result.failed.keys.contains(bad.id))
        #expect(SyncEntity(recordType: "OutlineNode") == .node)
    }

    @Test("Portable SyncSnapshot merges concurrent multi-device edits and deletions")
    func snapshotMergeRoundTrip() throws {
        let deviceA = try AppDatabase.inMemory()
        let libA = try seedLibrary(deviceA)
        let initialData = try JSONEncoder().encode(SyncRepository(deviceA).exportSnapshot(now: t0))

        // Device B downloads initial snapshot from cloud storage (e.g. Baidu Netdisk)
        let deviceB = try AppDatabase.inMemory()
        let decodedInitial = try JSONDecoder().decode(SyncSnapshot.self, from: initialData)
        _ = try SyncRepository(deviceB).mergeSnapshot(decodedInitial, now: t0)

        // Device A adds a new document and deletes grandchild node
        let t1 = t0.addingTimeInterval(120)
        let docA2 = try OutlineRepository(deviceA).createDocument(title: "From Device A", now: t1)
        try OutlineRepository(deviceA).deleteNode(libA.grandchildID)

        // Device B concurrently renames existing document at t0 + 180
        let t2 = t0.addingTimeInterval(180)
        let docBID = try #require(OutlineRepository(deviceB).documents().first?.id)
        try OutlineRepository(deviceB).renameDocument(docBID, to: "Renamed on B", now: t2)
        let snapB = try SyncRepository(deviceB).exportSnapshot(now: t2)

        // Device A syncs against B's uploaded snapshot -> gets B's newer title AND keeps docA2 + deletion tombstone
        let mergedOnA = try SyncRepository(deviceA).mergeSnapshot(snapB, now: t2.addingTimeInterval(10))
        #expect(mergedOnA.applied.failed.isEmpty)

        // Device B syncs against A's merged snapshot -> both devices converge identically
        _ = try SyncRepository(deviceB).mergeSnapshot(mergedOnA.snapshot, now: t2.addingTimeInterval(20))

        let titlesA = try OutlineRepository(deviceA).documents().map(\.title).sorted()
        let titlesB = try OutlineRepository(deviceB).documents().map(\.title).sorted()
        #expect(titlesA == ["From Device A", "Renamed on B"])
        #expect(titlesA == titlesB)
        #expect(docA2.title == "From Device A")

        let nodesB = try OutlineRepository(deviceB).nodes(in: docBID)
        #expect(!nodesB.contains { $0.content.contains("deep #x/y") })
    }
}
