import Foundation
import MindAnkiDatabase
import MindAnkiModels
import Testing

@Suite("v0.21.0 Floating Topics, #Tag Filter, Cram Study, Inline Recall Grade & Answer Diff")
struct V0210FeatureTests {

    @Test("InlineRichText.extractHashtags parses CJK, alphanumeric tags and deduplicates")
    func hashtagExtraction() {
        let text = "重点掌握 #高频考点 与 #易错，还有 #Physics_101 以及重复的 #高频考点 和无效的 # 空格"
        let tags = InlineRichText.extractHashtags(text)
        #expect(tags == ["高频考点", "易错", "Physics_101"])
        #expect(InlineRichText.extractHashtags("没有任何标签的普通节点").isEmpty)
    }

    @Test("MindMapFloatingTopic encodes and decodes cleanly")
    func floatingTopicCodableRoundTrip() throws {
        let topic = MindMapFloatingTopic(
            id: "ft-1",
            documentID: 42,
            title: "考前临时灵感",
            note: "补充参考定理",
            stageX: 128.5,
            stageY: -64.25,
            colorHex: 0x0EA5E9
        )
        let data = try JSONEncoder().encode([topic])
        let decoded = try JSONDecoder().decode([MindMapFloatingTopic].self, from: data)
        #expect(decoded.count == 1)
        #expect(decoded[0].id == "ft-1")
        #expect(decoded[0].documentID == 42)
        #expect(decoded[0].title == "考前临时灵感")
        #expect(decoded[0].stageX == 128.5)
        #expect(decoded[0].stageY == -64.25)
        #expect(decoded[0].colorHex == 0x0EA5E9)
    }

    @Test("AnswerDiffEngine computes exact, case-insensitive, and character-level LCS diffs")
    func answerDiffEngineAccuracy() {
        let exact = AnswerDiffEngine.compare(typed: "  ATP Synthase ", expected: "atp synthase")
        #expect(exact.isExactMatch == true)
        #expect(exact.accuracy == 1.0)
        #expect(exact.segments.count == 1)
        #expect(exact.segments[0].kind == .matched)

        let partial = AnswerDiffEngine.compare(typed: "牛顿第定律X", expected: "牛顿第二定律")
        #expect(partial.isExactMatch == false)
        #expect(partial.accuracy > 0.65 && partial.accuracy < 0.95)
        #expect(partial.segments.contains(where: { $0.kind == .matched && $0.text.contains("牛顿第") }))
        #expect(partial.segments.contains(where: { $0.kind == .missing && $0.text == "二" }))
        #expect(partial.segments.contains(where: { $0.kind == .extra && $0.text == "X" }))
    }

    @Test("ReviewAnalyticsSupport.filteredCramCards filters leeches, stars, flags, tags & primaryCardID")
    func filteredCramAndPrimaryCardLookup() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)

        let doc = try outline.createDocument(title: "细胞生物学")
        let docID = try #require(doc.id)
        let n1 = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "线粒体功能 #高频考点", note: "有氧呼吸主要场所", qaMode: .note)
        let n2 = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "核糖体结构 #基础", note: "合成蛋白质", qaMode: .note)
        let n1ID = try #require(n1.id)
        let n2ID = try #require(n2.id)

        let card1Opt = try ReviewAnalyticsSupport.primaryCardID(database: db, forNodeID: n1ID)
        let card2Opt = try ReviewAnalyticsSupport.primaryCardID(database: db, forNodeID: n2ID)
        let card1ID = try #require(card1Opt)
        let card2ID = try #require(card2Opt)
        #expect(card1ID != card2ID)

        // Star card1 and flag it red, and simulate 3 lapses
        try review.setStarred([card1ID], true)
        try review.setFlag([card1ID], .red)
        try db.writer.write { rawDB in
            try rawDB.execute(sql: "UPDATE flashcards SET lapses = 3, stability = 1.2 WHERE id = ?", arguments: [card1ID])
            try rawDB.execute(sql: "UPDATE flashcards SET lapses = 0, stability = 12.0 WHERE id = ?", arguments: [card2ID])
        }

        // Leech + Star + Red Flag + #高频考点 should return only card1
        let leeches = try ReviewAnalyticsSupport.filteredCramCards(
            database: db,
            query: .init(leechesOnly: true, starredOnly: true, flagFilter: .red, weakOnly: true, tagKeyword: "#高频考点")
        )
        #expect(leeches.count == 1)
        #expect(leeches[0].cardID == card1ID)
        #expect(leeches[0].lapses == 3)
        #expect(leeches[0].isStarred == true)
        #expect(leeches[0].flag == .red)

        // Broad query returns both cards ordered by lapses DESC
        let all = try ReviewAnalyticsSupport.filteredCramCards(
            database: db,
            query: .init()
        )
        #expect(all.count == 2)
        #expect(all[0].cardID == card1ID)
    }
}
