import Foundation
import MindAnkiDatabase
import MindAnkiModels
import Testing

@Suite("v0.18.0 Rich Text, Wiki-Links, Batch Ops, Exam Quota & Ecosystem")
struct V0180FeatureTests {

    @Test("InlineRichText parses partial bold, highlight, custom hex color, wiki-links, and clozes")
    func inlineRichTextParsingAndFormatting() {
        let sample = "学习 **牛顿第二定律** ==核心考点== <c:#E53935>F=ma</c> [[力学总览|108]] {{c1::加速度}}"
        #expect(InlineRichText.containsInlineMarkup(sample) == true)
        #expect(InlineRichText.containsInlineMarkup("纯文本节点无标记") == false)

        let spans = InlineRichText.parse(sample)
        #expect(spans.contains(where: { $0.text == "牛顿第二定律" && $0.isBold }))
        #expect(spans.contains(where: { $0.text == "核心考点" && $0.isHighlight && $0.clozeOrdinal == nil }))
        #expect(spans.contains(where: { $0.text == "F=ma" && $0.hexColor == 0xE53935 }))
        #expect(spans.contains(where: { $0.text == "力学总览" && $0.wikiLinkTargetNodeID == 108 }))
        #expect(spans.contains(where: { $0.text == "加速度" && $0.clozeOrdinal == 1 }))

        let plain = InlineRichText.plainDisplayText(sample)
        #expect(plain == "学习 牛顿第二定律 核心考点 F=ma 力学总览 加速度")

        let links = InlineRichText.extractWikiLinks(sample)
        #expect(links.count == 1)
        #expect(links.first?.title == "力学总览")
        #expect(links.first?.targetNodeID == 108)

        // Apply inline cloze on selected substring increments ordinal automatically
        let base = "已有 {{c1::动能}} 与 势能"
        let ns = base as NSString
        let range = ns.range(of: "势能")
        let styled = InlineRichText.applyStyle(.cloze, to: base, utf16Range: range)
        #expect(styled.newText == "已有 {{c1::动能}} 与 {{c2::势能}}")
    }

    @Test("Cross-document bidirectional wiki-link search and backlink lookup work accurately")
    func crossDocumentWikiLinksAndBacklinks() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)

        let docPhysics = try outline.createDocument(title: "大学物理")
        let docMath = try outline.createDocument(title: "高等数学")
        let targetNode = try outline.insertNode(
            documentID: try #require(docMath.id),
            .lastChild(of: nil),
            content: "微积分基本定理"
        )
        let targetID = try #require(targetNode.id)

        let candidates = try outline.searchNodesForWikiLink(query: "微积分")
        #expect(candidates.contains(where: { $0.nodeID == targetID && $0.documentTitle == "高等数学" }))

        let linkToken = InlineRichText.makeWikiLink(title: targetNode.content, targetNodeID: targetID)
        let sourceNode = try outline.insertNode(
            documentID: try #require(docPhysics.id),
            .lastChild(of: nil),
            content: "变力做功需要用到 \(linkToken)"
        )
        let sourceID = try #require(sourceNode.id)

        let backlinks = try outline.backlinks(toNodeID: targetID)
        #expect(backlinks.count == 1)
        #expect(backlinks.first?.sourceNodeID == sourceID)
        #expect(backlinks.first?.sourceDocumentTitle == "大学物理")

        let loc = try #require(try outline.nodeLocation(nodeID: targetID))
        #expect(loc.documentID == docMath.id)
        #expect(loc.documentTitle == "高等数学")
    }

    @Test("Box-select batch style and batch move safely update multiple nodes without ancestor cycles")
    func boxSelectBatchOperations() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let doc = try outline.createDocument(title: "Batch Map")
        let docID = try #require(doc.id)

        let dest = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "Target Branch")
        let a = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "Node A")
        let aChild = try outline.insertNode(documentID: docID, .lastChild(of: a.id), content: "Node A Child")
        let b = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "Node B")

        let destID = try #require(dest.id)
        let aID = try #require(a.id)
        let aChildID = try #require(aChild.id)
        let bID = try #require(b.id)

        try outline.batchSetStyle(nodeIDs: [aID, bID], textColor: .red, highlightColor: .yellow)
        try outline.batchMoveNodes(nodeIDs: [aID, aChildID, bID], toParentID: destID)

        let all = try db.reader.read { try OutlineRepository.nodes($0, documentID: docID) }
        let reloadedA = try #require(all.first(where: { $0.id == aID }))
        let reloadedAChild = try #require(all.first(where: { $0.id == aChildID }))
        let reloadedB = try #require(all.first(where: { $0.id == bID }))

        #expect(reloadedA.textColor == .red)
        #expect(reloadedA.highlight == .yellow)
        #expect(reloadedB.textColor == .red)
        #expect(reloadedA.parentID == destID)
        #expect(reloadedB.parentID == destID)
        // aChild stayed under a instead of being flattened directly into dest
        #expect(reloadedAChild.parentID == aID)
    }

    @Test("ExamStudyQuotaPlan computes daily new card quota and pacing accurately")
    func examStudyQuotaComputation() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let in10Days = now.addingTimeInterval(10 * 86_400)
        let plan = ExamStudyQuotaPlan.compute(
            goalTitle: "考研初试",
            targetDate: in10Days,
            remainingNewCards: 200,
            dueReviewCards: 35,
            currentDailyNewLimit: 20,
            now: now
        )
        #expect(plan.daysLeft == 10)
        #expect(plan.recommendedDailyNew >= 20)
        #expect(plan.pace == .accelerate)

        let relaxed = ExamStudyQuotaPlan.compute(
            goalTitle: "期末考",
            targetDate: now.addingTimeInterval(30 * 86_400),
            remainingNewCards: 40,
            dueReviewCards: 10,
            currentDailyNewLimit: 20,
            now: now
        )
        #expect(relaxed.pace == .relaxed)
        #expect(relaxed.recommendedDailyNew <= 5)
    }

    @Test("SharedWidgetSnapshot and SharedInboxItem round-trip cleanly through JSON")
    func sharedEcosystemModelsCodable() throws {
        let snap = SharedWidgetSnapshot(
            dueCardCount: 14,
            newCardCount: 10,
            streakDays: 9,
            totalCheckInDays: 42,
            levelNumber: 4,
            levelTitle: "南大紫",
            levelHexColor: 0x6A006F,
            countdownTitle: "英语六级",
            countdownDaysLeft: 18,
            todos: [SharedWidgetTodo(id: UUID(), title: "背 30 个高频词", isCompleted: false)]
        )
        let snapData = try JSONEncoder().encode(snap)
        let decodedSnap = try JSONDecoder().decode(SharedWidgetSnapshot.self, from: snapData)
        #expect(decodedSnap == snap)

        let inbox = SharedInboxItem(
            title: "费曼学习法要点",
            body: "以教促学，用简单语言复述核心概念。",
            sourceURL: "https://example.org/feynman",
            destination: .standaloneCard
        )
        let inboxData = try JSONEncoder().encode(inbox)
        let decodedInbox = try JSONDecoder().decode(SharedInboxItem.self, from: inboxData)
        #expect(decodedInbox == inbox)
    }
}
