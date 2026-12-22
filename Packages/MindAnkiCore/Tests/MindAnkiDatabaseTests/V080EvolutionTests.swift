import Foundation
@testable import MindAnkiDatabase
import MindAnkiFSRS
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("v0.8.0 Four-Pillar Evolution")
struct V080EvolutionTests {
    @Test("MathAndMediaFormatter extracts safe media filenames, renders Unicode math, and diffs recall")
    func mathMediaAndRecallDiff() {
        let raw = "质能方程 $E = mc^2$ 与二次根式 $\\frac{-b \\pm \\sqrt{b^2-4ac}}{2a}$ ![](img-a1.png) ![示意图](diagram_2.jpg) ![](../evil.png) ![](https://example.com/a.png)"
        let imgs = MathAndMediaFormatter.extractImageFilenames(raw)
        #expect(imgs == ["img-a1.png", "diagram_2.jpg"])

        let stripped = MathAndMediaFormatter.stripImageMarkdown("前缀 ![](img-a1.png) 后缀")
        #expect(stripped == "前缀 后缀")

        let math = MathAndMediaFormatter.formatInlineMath("极限 $\\alpha_1 + x^{10} \\to \\infty$ 成立")
        #expect(math.contains("α₁"))
        #expect(math.contains("x¹⁰"))
        #expect(math.contains("→"))
        #expect(math.contains("∞"))

        let exact = MathAndMediaFormatter.diffRecall(typed: "红黑树性质", expected: "红黑树性质")
        #expect(exact.accuracy == 1.0)
        #expect(exact.segments == [RecallDiffSegment(kind: .matched, text: "红黑树性质")])

        let partial = MathAndMediaFormatter.diffRecall(typed: "红白树", expected: "红黑树性质")
        #expect(partial.accuracy > 0.2 && partial.accuracy < 0.9)
        #expect(partial.segments.contains { $0.kind == .missing })
        #expect(partial.segments.contains { $0.kind == .extra })
    }

    @Test("MindMapGroup.Kind decodes legacy JSON as .boundary and round-trips .summary")
    func summaryBraceBackwardCompatibleCodable() throws {
        let legacyJSON = """
        {"id":"00000000-0000-0000-0000-000000000001","nodeIDs":[1,2],"includeSubtrees":true,"title":"重点","color":"blue"}
        """
        let decodedLegacy = try JSONDecoder().decode(MindMapGroup.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.kind == .boundary)
        #expect(decodedLegacy.title == "重点")

        let summary = MindMapGroup(nodeIDs: [3, 4], includeSubtrees: true, title: "三大定律概要", color: .purple, kind: .summary)
        let data = try JSONEncoder().encode(summary)
        let roundTrip = try JSONDecoder().decode(MindMapGroup.self, from: data)
        #expect(roundTrip.kind == .summary)
        #expect(roundTrip.color == .purple)
    }

    @Test("Undo snapshot atomically restores deleted branch topology AND flashcard FSRS scheduling history")
    func undoSnapshotRestoresNodesAndFSRSState() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)
        let scheduler = FSRSScheduler()

        let doc = try outline.createDocument(title: "撤销恢复测试")
        let docID = doc.id!
        let parent = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "操作系统内核")
        let child1 = try outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "进程调度")
        let child2 = try outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "虚拟内存")
        try outline.setQAMode(parent.id!, .children)
        try outline.upsertGroup(docID, MindMapGroup(nodeIDs: [child1.id!, child2.id!], title: "核心模块", kind: .summary))

        let cardsBefore = try review.queue(.document(docID))
        #expect(cardsBefore.count == 1)
        let cardID = cardsBefore[0].id!
        _ = try review.toggleStarred(cardID)
        try review.setFlag([cardID], .purple)
        let graded = try review.grade(cardID: cardID, rating: .good, scheduler: scheduler, durationMs: 2500)
        #expect(graded.card.stability > 0)
        #expect(graded.card.reps == 1)

        // Capture checkpoint, then destructively delete the entire parent branch!
        let checkpoint = try outline.captureUndoSnapshot(docID)
        let nodeIDsBeforeDelete = Set(checkpoint.nodes.compactMap(\.id))
        try outline.deleteNode(parent.id!)
        #expect(!Set(try outline.nodes(in: docID).compactMap(\.id)).contains(parent.id!))
        #expect(try review.queue(.document(docID)).isEmpty)

        // Restore undo checkpoint and verify node IDs + FSRS scheduling + star/flag + summary brace!
        try outline.restoreUndoSnapshot(checkpoint)
        let restoredNodes = try outline.nodes(in: docID)
        #expect(Set(restoredNodes.compactMap(\.id)) == nodeIDsBeforeDelete)
        #expect(Set(restoredNodes.compactMap(\.id)).isSuperset(of: [parent.id!, child1.id!, child2.id!]))
        let restoredDoc = try #require(try outline.document(docID))
        #expect(restoredDoc.mapGroups.first?.kind == .summary)

        let restoredCards = try review.queue(.document(docID))
        #expect(restoredCards.count == 1)
        let rc = restoredCards[0]
        #expect(rc.nodeID == parent.id!)
        #expect(rc.reps == 1)
        #expect(abs(rc.stability - graded.card.stability) < 0.0001)
        #expect(rc.isStarred == true)
        #expect(rc.flag == .purple)
    }

    @Test("Batch card creation, Markdown/OPML export, custom selection review, and snapshot rollback work")
    func batchCardsExportsCustomScopeAndSnapshotRollback() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)
        let sync = SyncRepository(db)

        let doc = try outline.createDocument(title: "计网导图")
        let docID = doc.id!
        let chapter = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "传输层协议")
        let tcp = try outline.insertNode(documentID: docID, .lastChild(of: chapter.id), content: "TCP 三次握手")
        try outline.updateNode(tcp.id!, note: .some("SYN -> SYN+ACK -> ACK"))
        _ = try outline.insertNode(documentID: docID, .lastChild(of: chapter.id), content: "UDP 无连接")

        let created = try outline.batchMakeCards(documentID: docID)
        #expect(created == 2) // `chapter` -> .children card; `tcp` -> .note card; `UDP` has neither children nor note

        // Calling batchMakeCards a second time is idempotent
        #expect(try outline.batchMakeCards(documentID: docID) == 0)

        let md = try outline.exportMarkdown(documentID: docID)
        #expect(md.contains("# 计网导图"))
        #expect(md.contains("传输层协议"))
        #expect(md.contains("SYN -> SYN+ACK -> ACK"))

        let opml = try outline.exportOPML(documentID: docID)
        #expect(opml.contains("<opml version=\"2.0\">"))
        #expect(opml.contains("text=\"TCP 三次握手\""))
        #expect(opml.contains("_note=\"SYN -&gt; SYN+ACK -&gt; ACK\""))

        let allCards = try review.queue(.document(docID))
        #expect(allCards.count == 2)
        let reversedIDs = Array(allCards.compactMap(\.id).reversed())
        let customQueue = try review.queue(.custom(reversedIDs))
        #expect(customQueue.compactMap(\.id) == reversedIDs)

        // Take a full-library sync snapshot, add an unwanted document, then roll back atomically!
        let snap = try sync.exportSnapshot()
        _ = try outline.createDocument(title: "误操作新增文档")
        #expect(try outline.documents().count == 2)

        _ = try sync.restoreSnapshot(snap)
        let docsAfterRollback = try outline.documents()
        #expect(docsAfterRollback.count == 1)
        #expect(docsAfterRollback.first?.title == "计网导图")
    }

    @Test("Statistics leaderboard, FSRS stability tiers, 24-hour study buckets, and leech summary compute accurately")
    func statisticsV080Queries() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)
        let statsRepo = StatisticsRepository(db)
        let scheduler = FSRSScheduler()

        let doc = try outline.createDocument(title: "高数核心")
        let docID = doc.id!
        _ = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "泰勒公式 {{c1::余项}}")
        let n2 = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "拉格朗日中值定理")
        try outline.updateNode(n2.id!, note: .some("存在一点导数等于割线斜率"))
        try outline.setQAMode(n2.id!, .note)

        let cards = try review.queue(.document(docID))
        #expect(cards.count == 2)
        let c1 = cards[0].id!

        // Graduate c1 to .review (.easy), then trigger 2 lapses (.again from .review state) to make it a stubborn leech
        var t = Date(timeIntervalSince1970: 1_760_000_000)
        _ = try review.grade(cardID: c1, rating: .easy, scheduler: scheduler, durationMs: 1000, now: t)
        t.addTimeInterval(86_400 * 6)
        _ = try review.grade(cardID: c1, rating: .again, scheduler: scheduler, durationMs: 1000, now: t)
        t.addTimeInterval(86_400 * 1)
        _ = try review.grade(cardID: c1, rating: .easy, scheduler: scheduler, durationMs: 1000, now: t)
        t.addTimeInterval(86_400 * 5)
        let finalGraded = try review.grade(cardID: c1, rating: .again, scheduler: scheduler, durationMs: 1000, now: t)
        #expect(finalGraded.card.lapses >= 2)

        let summary = try db.reader.read { try BrowserRepository.summary($0, documentID: docID, now: t) }
        #expect(summary.leeches == 1)

        let board = try statsRepo.documentMasteryLeaderboard(now: t)
        #expect(board.count == 1)
        #expect(board[0].documentID == docID)
        #expect(board[0].weakCards == 1)
        #expect(board[0].newCards == 1)

        let buckets = try statsRepo.stabilityDistribution(documentID: docID)
        #expect(buckets.count == 6)
        #expect(buckets.reduce(0) { $0 + $1.count } == 2)

        let hourly = try statsRepo.hourlyDistribution(days: 90, documentID: docID, now: t)
        #expect(hourly.count == 24)
        #expect(hourly.reduce(0) { $0 + $1.count } == 4)

        let overview = try statsRepo.overview(documentID: docID, now: t, scheduler: scheduler)
        #expect(overview.activeStudyDays >= 3)
        #expect(overview.longestStreakDays >= 1)
    }
}
