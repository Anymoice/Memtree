import Foundation
import GRDB
import Testing
@testable import MindAnkiDatabase
import MindAnkiFSRS
import MindAnkiModels
import MindAnkiSync

@Suite("Outline repository")
struct OutlineRepositoryTests {
    let db: AppDatabase
    let repo: OutlineRepository
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        db = try AppDatabase.inMemory()
        repo = OutlineRepository(db)
    }

    func cards(_ nodeID: RowID) throws -> [Flashcard] {
        try db.reader.read { try Flashcard.filter(Column("node_id") == nodeID).order(Column("cloze_index")).fetchAll($0) }
    }

    @Test func createDocumentHasEmptyFirstNode() throws {
        let doc = try repo.createDocument(title: "  ")
        #expect(doc.title == "未命名文档")
        let nodes = try repo.nodes(in: doc.id!)
        #expect(nodes.count == 1 && nodes[0].content.isEmpty)
    }

    @Test func clozeEditsCreateKeepAndDeleteCards() throws {
        let doc = try repo.createDocument(title: "D")
        let n = try repo.nodes(in: doc.id!)[0]
        try repo.updateNode(n.id!, content: "{{c1::A}} and {{c2::B}}")
        var cs = try cards(n.id!)
        #expect(cs.map(\.clozeIndex) == [1, 2])
        let c1 = cs[0].id

        // Progress on c1 must survive edits that keep c1.
        try ReviewRepository(db).grade(cardID: c1!, rating: .good, scheduler: FSRSScheduler(), now: t0)
        let plan = try repo.updateNode(n.id!, content: "{{c1::A changed}} only")
        #expect(plan.deletes.count == 1)
        cs = try cards(n.id!)
        #expect(cs.count == 1 && cs[0].id == c1 && cs[0].reps == 1)
    }

    @Test func qaToggleKeepsProgressAcrossFlavours() throws {
        let doc = try repo.createDocument(title: "D")
        let n = try repo.nodes(in: doc.id!)[0]
        try repo.updateNode(n.id!, content: "Q", note: .some("A"))
        #expect(try repo.toggleQACard(n.id!) == .note)
        let id = try cards(n.id!)[0].id
        try repo.setQAMode(n.id!, .children)
        let after = try cards(n.id!)
        #expect(after.count == 1 && after[0].id == id && after[0].cardType == .qaChildren)
        #expect(try repo.toggleQACard(n.id!) == .none)
        #expect(try cards(n.id!).isEmpty)
    }

    @Test func toggleChoosesChildrenWhenNoNote() throws {
        let doc = try repo.createDocument(title: "D")
        let n = try repo.nodes(in: doc.id!)[0]
        try repo.insertNode(documentID: doc.id!, .lastChild(of: n.id))
        #expect(try repo.toggleQACard(n.id!) == .children)
    }

    @Test func insertIndentOutdentMove() throws {
        let doc = try repo.createDocument(title: "D")
        let a = try repo.nodes(in: doc.id!)[0]
        let b = try repo.insertNode(documentID: doc.id!, .after(a.id!), content: "b")
        let c = try repo.insertNode(documentID: doc.id!, .after(b.id!), content: "c")
        let between = try repo.insertNode(documentID: doc.id!, .before(c.id!), content: "bc")
        var tree = try repo.tree(for: doc.id!)
        #expect(tree.roots == [a.id!, b.id!, between.id!, c.id!])

        #expect(try repo.indent(b.id!))
        tree = try repo.tree(for: doc.id!)
        #expect(tree.parent(of: b.id!) == a.id)
        #expect(try repo.indent(a.id!) == false)

        #expect(try repo.outdent(b.id!))
        tree = try repo.tree(for: doc.id!)
        #expect(tree.roots == [a.id!, b.id!, between.id!, c.id!])

        #expect(try repo.move(c.id!, .up))
        tree = try repo.tree(for: doc.id!)
        #expect(tree.roots == [a.id!, b.id!, c.id!, between.id!])
        #expect(try repo.move(a.id!, .up) == false)
    }

    @Test func dragMoveRejectsCycles() throws {
        let doc = try repo.createDocument(title: "D")
        let a = try repo.nodes(in: doc.id!)[0]
        let child = try repo.insertNode(documentID: doc.id!, .lastChild(of: a.id), content: "child")
        #expect(throws: OutlineError.invalidMove) {
            try repo.move(a.id!, to: .lastChild(of: child.id))
        }
    }

    @Test func moveAcrossDocumentsCarriesCards() throws {
        let d1 = try repo.createDocument(title: "1")
        let d2 = try repo.createDocument(title: "2")
        let a = try repo.nodes(in: d1.id!)[0]
        try repo.updateNode(a.id!, content: "{{c1::x}}")
        let kid = try repo.insertNode(documentID: d1.id!, .lastChild(of: a.id), content: "{{c1::y}}")
        try repo.move(a.id!, to: .lastChild(of: nil), inDocument: d2.id!)
        #expect(try cards(a.id!)[0].documentID == d2.id)
        #expect(try cards(kid.id!)[0].documentID == d2.id)
        #expect(try repo.node(kid.id!)?.documentID == d2.id)
    }

    @Test func renormalisesWhenGapsCollapse() throws {
        let doc = try repo.createDocument(title: "D")
        let a = try repo.nodes(in: doc.id!)[0]
        let z = try repo.insertNode(documentID: doc.id!, .after(a.id!))
        var last = a.id!
        for _ in 0..<80 { last = try repo.insertNode(documentID: doc.id!, .after(last)).id! }
        let tree = try repo.tree(for: doc.id!)
        #expect(tree.roots.first == a.id && tree.roots.last == z.id)
        #expect(tree.roots.count == 82)
    }

    @Test func splitAndTags() throws {
        let doc = try repo.createDocument(title: "D")
        let a = try repo.nodes(in: doc.id!)[0]
        let tail = try repo.split(a.id!, headContent: "head #t1", tailContent: "tail #t2")
        let tags = try db.reader.read { try String.fetchAll($0, sql: "SELECT tag FROM node_tags ORDER BY tag") }
        #expect(tags == ["t1", "t2"])
        #expect(try repo.tree(for: doc.id!).roots == [a.id!, tail.id!])
    }

    @Test func duplicateCopiesSubtree() throws {
        let doc = try repo.createDocument(title: "D")
        let a = try repo.nodes(in: doc.id!)[0]
        try repo.insertNode(documentID: doc.id!, .lastChild(of: a.id), content: "{{c1::k}}")
        let copy = try repo.duplicate(a.id!)
        let tree = try repo.tree(for: doc.id!)
        #expect(tree.children(of: copy.id!).count == 1)
        #expect(try db.reader.read { try Flashcard.fetchCount($0) } == 2)
    }

    @Test func recursiveQueries() throws {
        let doc = try repo.createDocument(title: "D")
        let a = try repo.nodes(in: doc.id!)[0]
        let b = try repo.insertNode(documentID: doc.id!, .lastChild(of: a.id))
        let c = try repo.insertNode(documentID: doc.id!, .lastChild(of: b.id))
        let sub = try db.reader.read { try OutlineRepository.subtreeIDs($0, rootID: a.id!) }
        let ups = try db.reader.read { try OutlineRepository.ancestors($0, of: c.id!) }
        #expect(Set(sub) == [a.id!, b.id!, c.id!])
        #expect(ups.map(\.id) == [a.id, b.id])
    }

    @Test func folderCycleRejected() throws {
        let f1 = try repo.createFolder(name: "a")
        let f2 = try repo.createFolder(name: "b", parentID: f1.id)
        #expect(throws: OutlineError.invalidMove) { try repo.moveFolder(f1.id!, toParent: f2.id) }
    }
}

@Suite("Review repository")
struct ReviewRepositoryTests {
    let db: AppDatabase
    let outline: OutlineRepository
    let review: ReviewRepository
    let scheduler = FSRSScheduler(parameters: try! FSRSParameters(enableFuzz: false))
    let now = Date()

    init() throws {
        db = try AppDatabase.inMemory()
        outline = OutlineRepository(db)
        review = ReviewRepository(db)
    }

    func makeDoc(clozes: Int, limit: Int = 20) throws -> (Document, OutlineNode) {
        let doc = try outline.createDocument(title: "D")
        try outline.setDailyNewLimit(doc.id!, limit)
        let n = try outline.nodes(in: doc.id!)[0]
        let text = (1...clozes).map { "{{c\($0)::w\($0)}}" }.joined(separator: " ")
        try outline.updateNode(n.id!, content: text)
        return (doc, n)
    }

    @Test func dailyQueueRespectsNewLimit() throws {
        let (doc, _) = try makeDoc(clozes: 5, limit: 3)
        #expect(try review.queue(.daily(documentID: nil), now: now).count == 3)
        let first = try review.queue(.daily(documentID: doc.id), now: now)[0]
        try review.grade(cardID: first.id!, rating: .easy, scheduler: scheduler, now: now)
        // One introduced today → 2 more new cards available.
        let counts = try review.deckCounts(now: now)[doc.id!]!
        #expect(counts.newAvailable == 2)
        #expect(try review.queue(.daily(documentID: doc.id), now: now).count == 2)
    }

    @Test func learningCardsComeFirst() throws {
        let (doc, _) = try makeDoc(clozes: 2)
        let q = try review.queue(.daily(documentID: doc.id), now: now)
        try review.grade(cardID: q[1].id!, rating: .again, scheduler: scheduler, now: now)
        let q2 = try review.queue(.daily(documentID: doc.id), now: now.addingTimeInterval(120))
        #expect(q2.first?.id == q[1].id)
        #expect(q2.first?.state == .learning)
    }

    @Test func gradeWritesLogAndUndoRestores() throws {
        let (_, n) = try makeDoc(clozes: 1)
        let card = try db.reader.read { try Flashcard.filter(Column("node_id") == n.id!).fetchOne($0)! }
        let (updated, undo) = try review.grade(cardID: card.id!, rating: .good, scheduler: scheduler, durationMs: 1500, now: now)
        #expect(updated.reps == 1 && updated.state == .learning)
        let logs = try db.reader.read { try ReviewLog.fetchAll($0) }
        #expect(logs.count == 1 && logs[0].reviewDurationMs == 1500 && logs[0].stateBefore == .new)
        try review.undo(undo)
        let restored = try db.reader.read { try Flashcard.fetchOne($0, key: card.id!)! }
        #expect(restored.reps == 0 && restored.state == .new)
        #expect(try db.reader.read { try ReviewLog.fetchCount($0) } == 0)
    }

    @Test func logsSurviveCardDeletion() throws {
        let (_, n) = try makeDoc(clozes: 1)
        let card = try db.reader.read { try Flashcard.fetchOne($0)! }
        try review.grade(cardID: card.id!, rating: .good, scheduler: scheduler, now: now)
        try outline.updateNode(n.id!, content: "no cloze")
        let log = try db.reader.read { try ReviewLog.fetchOne($0)! }
        #expect(log.cardID == nil)
    }

    @Test func scopes() throws {
        let doc = try outline.createDocument(title: "D")
        let root = try outline.nodes(in: doc.id!)[0]
        try outline.updateNode(root.id!, content: "root {{c1::r}} #alpha")
        let kid = try outline.insertNode(documentID: doc.id!, .lastChild(of: root.id), content: "{{c1::k}} #alpha/beta")
        let other = try outline.insertNode(documentID: doc.id!, .after(root.id!), content: "{{c1::o}}")
        #expect(try review.queue(.subtree(root.id!), now: now).map(\.nodeID) == [root.id!, kid.id!])
        #expect(try review.queue(.document(doc.id!), now: now).count == 3)
        #expect(try review.queue(.tag("#alpha"), now: now).count == 2)
        #expect(try review.queue(.tag("alpha/beta"), now: now).count == 1)
        _ = other
        try db.writer.write { try $0.execute(sql: "UPDATE flashcards SET lapses = 3 WHERE node_id = ?", arguments: [kid.id!]) }
        #expect(try review.queue(.mistakes, now: now).map(\.nodeID) == [kid.id!])
    }

    @Test func suspendedExcluded() throws {
        let (doc, _) = try makeDoc(clozes: 2)
        let ids = try review.queue(.document(doc.id!), now: now).compactMap(\.id)
        try review.setSuspended([ids[0]], true)
        #expect(try review.queue(.daily(documentID: doc.id), now: now).count == 1)
    }

    @Test func masteryLevels() {
        let base = Flashcard(documentID: 1, nodeID: 1, cardType: .cloze, clozeIndex: 1)
        var overdue = base; overdue.state = .review; overdue.dueAt = now.addingTimeInterval(-3 * 86_400); overdue.nodeID = 2
        var stable = base; stable.state = .review; stable.dueAt = now.addingTimeInterval(30 * 86_400); stable.nodeID = 3
        let m = ReviewRepository.mastery(cards: [base, overdue, stable], now: now)
        #expect(m[1] == .fresh && m[2] == .weak && m[3] == .mastered)
    }

    @Test func studyDayRollover() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let day = StudyDay(rolloverHour: 4, calendar: cal)
        let midnight: TimeInterval = 1_699_920_000 // 2023-11-14 00:00 UTC
        let lateNight = Date(timeIntervalSince1970: midnight + 7200) // 02:00 UTC
        #expect(day.start(of: lateNight) < lateNight)
        #expect(lateNight.timeIntervalSince(day.start(of: lateNight)) == 22 * 3600)
    }
}

@Suite("Search, stats, sample")
struct MiscRepositoryTests {
    let db: AppDatabase
    init() throws { db = try AppDatabase.inMemory() }

    @Test func sampleInstallsOnce() throws {
        #expect(try SampleLibrary.installIfNeeded(db))
        #expect(try SampleLibrary.installIfNeeded(db) == false)
        let docs = try OutlineRepository(db).documents()
        #expect(docs.count == 2)
        let cards = try db.reader.read { try Flashcard.fetchCount($0) }
        #expect(cards > 10)
    }

    @Test func searchFTSAndTags() throws {
        try SampleLibrary.installIfNeeded(db)
        let s = SearchRepository(db)
        #expect(try s.search("红黑树").isEmpty == false)
        #expect(try s.search("堆").isEmpty == false)      // < 3 chars → LIKE fallback
        #expect(try s.search("#面试").count >= 1)
        #expect(try s.allTags().contains { $0.tag == "数据结构" })
    }

    @Test func browserFilters() throws {
        try SampleLibrary.installIfNeeded(db)
        let b = BrowserRepository(db)
        let all = try b.rows(BrowserFilter())
        #expect(all.count > 0)
        #expect(try b.rows(BrowserFilter(state: .review)).isEmpty)
        #expect(try b.rows(BrowserFilter(text: "红黑树")).count >= 1)
    }

    @Test func statistics() throws {
        try SampleLibrary.installIfNeeded(db)
        let card = try db.reader.read { try Flashcard.fetchOne($0)! }
        try ReviewRepository(db).grade(cardID: card.id!, rating: .again, scheduler: FSRSScheduler())
        let stats = StatisticsRepository(db)
        let o = try stats.overview()
        #expect(o.todayReviews == 1 && o.streakDays == 1 && o.todayRetention == 0)
        let daily = try stats.daily(days: 7)
        #expect(daily.count == 7 && daily.last?.count == 1)
        #expect(try stats.forecast(days: 7).reduce(0) { $0 + $1.count } == 1)
    }

    @Test func settingsRoundTrip() throws {
        let s = SettingsRepository(db)
        #expect(s.fsrsParameters() == .default)
        var p = FSRSParameters.default
        p.desiredRetention = 0.85
        try s.set(p, for: .fsrsParameters)
        #expect(s.fsrsParameters().desiredRetention == 0.85)
    }

    @Test func treeAndProjection() throws {
        try SampleLibrary.installIfNeeded(db)
        let docs = try OutlineRepository(db).documents()
        let ds = docs.first { $0.title.contains("数据结构") }!
        let tree = try OutlineRepository(db).tree(for: ds.id!)
        let cards = try db.reader.read { try Flashcard.filter(Column("document_id") == ds.id!).fetchAll($0) }
        let children = cards.first { $0.cardType == .qaChildren }!
        let p = CardProjection(card: children, tree: tree)!
        #expect(p.childItems.count >= 4)
        #expect(p.breadcrumb.count == 1)
        let cloze = cards.first { $0.cardType == .cloze }!
        let cp = CardProjection(card: cloze, tree: tree)!
        #expect(cp.frontText.contains("["))
        // Collapsed node hides its children from visible rows.
        let rows = tree.visibleRows()
        let heap = tree.roots.last!
        #expect(!rows.contains { tree.parent(of: $0.id) == heap })
    }
}
