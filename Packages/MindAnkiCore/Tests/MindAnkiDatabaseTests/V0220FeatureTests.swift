import Foundation
import MindAnkiDatabase
import MindAnkiFSRS
import MindAnkiModels
import Testing

@Suite("v0.22.0 Find & Replace, Inline Formula, Study Heatmap & Mastery Breakdown")
struct V0220FeatureTests {

    @Test("InlineRichText.applyStyle(.formula) wraps and toggles $...$ cleanly")
    func inlineFormulaToggle() {
        let base = "质能方程 E=mc^2 非常重要"
        let ns = base as NSString
        let range = ns.range(of: "E=mc^2")
        let wrapped = InlineRichText.applyStyle(.formula, to: base, utf16Range: range)
        #expect(wrapped.newText == "质能方程 $E=mc^2$ 非常重要")

        let ns2 = wrapped.newText as NSString
        let range2 = ns2.range(of: "$E=mc^2$")
        let unwrapped = InlineRichText.applyStyle(.formula, to: wrapped.newText, utf16Range: range2)
        #expect(unwrapped.newText == base)
    }

    @Test("InlineRichText.replaceAll replaces case-insensitively and reports exact counts")
    func findAndReplaceAll() {
        let sample = "DNA 复制与 dna 修复，以及 RNA 转录"
        let res = InlineRichText.replaceAll(in: sample, find: "dna", replaceWith: "脱氧核糖核酸")
        #expect(res.replacements == 2)
        #expect(res.result == "脱氧核糖核酸 复制与 脱氧核糖核酸 修复，以及 RNA 转录")

        let noop = InlineRichText.replaceAll(in: sample, find: "", replaceWith: "X")
        #expect(noop.replacements == 0)
        #expect(noop.result == sample)
    }

    @Test("ReviewAnalyticsSupport.studyHeatmap and masteryBreakdown aggregate live DB data accurately")
    func studyHeatmapAndMastery() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)

        let doc = try outline.createDocument(title: "分子生物学")
        let docID = try #require(doc.id)
        let n1 = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "题1", note: "答1", qaMode: .note)
        let n2 = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "题2", note: "答2", qaMode: .note)
        let n3 = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "题3", note: "答3", qaMode: .note)

        let n1ID = try #require(n1.id)
        let n2ID = try #require(n2.id)
        let n3ID = try #require(n3.id)
        let c1Opt = try ReviewAnalyticsSupport.primaryCardID(database: db, forNodeID: n1ID)
        let c2Opt = try ReviewAnalyticsSupport.primaryCardID(database: db, forNodeID: n2ID)
        let c3Opt = try ReviewAnalyticsSupport.primaryCardID(database: db, forNodeID: n3ID)
        let c1 = try #require(c1Opt)
        let c2 = try #require(c2Opt)
        let c3 = try #require(c3Opt)

        // Grade c1 today so review_logs records 1 review on today's bucket
        let scheduler = FSRSScheduler()
        _ = try review.grade(cardID: c1, rating: .good, scheduler: scheduler, now: .now)

        // Mark c2 as leech, c3 as mastered (familiar)
        try db.writer.write { rawDB in
            try rawDB.execute(sql: "UPDATE flashcards SET lapses = 3, state = 'review', stability = 1.5 WHERE id = ?", arguments: [c2])
            try rawDB.execute(sql: "UPDATE flashcards SET is_familiar = 1 WHERE id = ?", arguments: [c3])
        }

        let heatmap = try ReviewAnalyticsSupport.studyHeatmap(database: db, days: 14, endDate: .now)
        #expect(heatmap.count == 14)
        #expect(heatmap.last?.count == 1)
        #expect(heatmap.reduce(0) { $0 + $1.count } == 1)

        let breakdown = try ReviewAnalyticsSupport.masteryBreakdown(database: db)
        #expect(breakdown.total == 3)
        #expect(breakdown.leeches == 1)
        #expect(breakdown.mastered == 1)
    }
}
