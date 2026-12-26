import Foundation
import GRDB
import MindAnkiDatabase
import MindAnkiFSRS
import MindAnkiModels
import Testing

@Suite("v0.29.0 Exam-Day Forgetting-Risk, Sibling Burying & Audio Listening Tests")
struct V0290ExamMemoryRegressionTests {

    @Test("Exam-day forgetting-risk query ranks lowest predicted FSRS-5 retrievability first and respects threshold")
    func examRiskOrderingAndThreshold() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        let doc = try outline.createDocument(title: "考研核心复习")
        let docID = try #require(doc.id)
        let root = try #require(try outline.nodes(in: docID).first)
        let rootID = try #require(root.id)

        let fragileNode = try outline.insertNode(documentID: docID, .lastChild(of: rootID), content: "易忘考点A", note: "答案A", qaMode: .note)
        let mediumNode = try outline.insertNode(documentID: docID, .lastChild(of: rootID), content: "中等考点B", note: "答案B", qaMode: .note)
        let rockSolidNode = try outline.insertNode(documentID: docID, .lastChild(of: rootID), content: "稳固考点C", note: "答案C", qaMode: .note)

        let fragileNodeID = try #require(fragileNode.id)
        let mediumNodeID = try #require(mediumNode.id)
        let rockSolidNodeID = try #require(rockSolidNode.id)

        let fragileCard = try #require(try db.reader.read { try ReviewRepository.cards($0, nodeID: fragileNodeID).first })
        let mediumCard = try #require(try db.reader.read { try ReviewRepository.cards($0, nodeID: mediumNodeID).first })
        let rockSolidCard = try #require(try db.reader.read { try ReviewRepository.cards($0, nodeID: rockSolidNodeID).first })

        // Configure different FSRS-5 stabilities so 14-day exam retrievability separates cleanly
        try db.writer.write { db in
            // Fragile: reviewed 3 days ago, stability = 2.0 days -> very low R in 14 days
            var c1 = fragileCard
            c1.state = .review
            c1.stability = 2.0
            c1.difficulty = 6.5
            c1.lastReviewAt = now.addingTimeInterval(-3 * 86_400)
            c1.dueAt = now.addingTimeInterval(1 * 86_400)
            try c1.update(db)

            // Medium: reviewed 1 day ago, stability = 12.0 days -> medium R in 14 days (~70-80%)
            var c2 = mediumCard
            c2.state = .review
            c2.stability = 12.0
            c2.difficulty = 5.0
            c2.lastReviewAt = now.addingTimeInterval(-1 * 86_400)
            c2.dueAt = now.addingTimeInterval(10 * 86_400)
            try c2.update(db)

            // Rock-solid: reviewed today, stability = 200.0 days -> high R in 14 days (> 97%)
            var c3 = rockSolidCard
            c3.state = .review
            c3.stability = 200.0
            c3.difficulty = 3.0
            c3.lastReviewAt = now
            c3.dueAt = now.addingTimeInterval(180 * 86_400)
            try c3.update(db)
        }

        let items = try ReviewAnalyticsSupport.examRiskCards(
            database: db,
            daysUntilExam: 14,
            maxRetrievability: 0.90,
            includeNewCards: false,
            documentID: docID,
            now: now
        )

        #expect(items.count == 2)
        #expect(items[0].card.nodeID == fragileNodeID)
        #expect(items[1].card.nodeID == mediumNodeID)
        #expect(items[0].examRetrievability < items[1].examRetrievability)
        #expect(items.allSatisfy { $0.examRetrievability <= 0.90 })

        // Verify ReviewRepository.queue(.examRisk) routes through the same ranking without lock issues
        let queued = try review.queue(
            .examRisk(daysUntilExam: 14, maxRetrievability: 0.90, documentID: docID, folderID: nil),
            now: now
        )
        #expect(queued.map(\.id) == [fragileCard.id, mediumCard.id])
    }

    @Test("Sibling burying defers same-node cloze siblings to next study day and undo restores exact original dueAt")
    func siblingBuryingAndUndoRestoration() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        let doc = try outline.createDocument(title: "法条填空测试")
        let docID = try #require(doc.id)
        let root = try #require(try outline.nodes(in: docID).first)
        let rootID = try #require(root.id)

        // Multi-cloze node generates 3 sibling cards on the same nodeID
        let clozeNode = try outline.insertNode(
            documentID: docID,
            .lastChild(of: rootID),
            content: "{{c1::善意取得}}需满足{{c2::合理价格}}且完成{{c3::公示交付}}",
            qaMode: .none
        )
        let unrelatedNode = try outline.insertNode(
            documentID: docID,
            .lastChild(of: rootID),
            content: "独立知识点",
            note: "独立解析",
            qaMode: .note
        )

        let clozeNodeID = try #require(clozeNode.id)
        let unrelatedNodeID = try #require(unrelatedNode.id)

        let siblings = try db.reader.read { try ReviewRepository.cards($0, nodeID: clozeNodeID) }
        #expect(siblings.count == 3)
        let c1 = siblings[0]
        let c2 = siblings[1]
        let c3 = siblings[2]
        let unrelatedCard = try #require(try db.reader.read { try ReviewRepository.cards($0, nodeID: unrelatedNodeID).first })

        let c1ID = try #require(c1.id)
        let c2ID = try #require(c2.id)
        let c3ID = try #require(c3.id)
        let unrelatedCardID = try #require(unrelatedCard.id)

        // Force all due right now
        try db.writer.write { db in
            for var card in [c1, c2, c3, unrelatedCard] {
                card.dueAt = now.addingTimeInterval(-60)
                try card.update(db)
            }
        }

        let originalC2Due = try #require(try db.reader.read { try ReviewRepository.card($0, id: c2ID) }).dueAt
        let originalC3Due = try #require(try db.reader.read { try ReviewRepository.card($0, id: c3ID) }).dueAt
        let originalUnrelatedDue = try #require(try db.reader.read { try ReviewRepository.card($0, id: unrelatedCardID) }).dueAt

        // Grade c1 and bury its remaining siblings
        var undo = try review.grade(
            cardID: c1ID,
            rating: .good,
            scheduler: FSRSScheduler(parameters: .default),
            now: now
        ).undo
        let buried = try review.burySiblings(of: c1ID, nodeID: clozeNodeID, deferInDatabase: true, now: now)
        undo.buriedSiblings = buried

        #expect(buried.count == 2)
        let expectedNextDay = review.studyDay.end(of: now)

        let updatedC2 = try #require(try db.reader.read { try ReviewRepository.card($0, id: c2ID) })
        let updatedC3 = try #require(try db.reader.read { try ReviewRepository.card($0, id: c3ID) })
        let updatedUnrelated = try #require(try db.reader.read { try ReviewRepository.card($0, id: unrelatedCardID) })

        #expect(updatedC2.dueAt >= expectedNextDay)
        #expect(updatedC3.dueAt >= expectedNextDay)
        #expect(abs(updatedUnrelated.dueAt.timeIntervalSince(originalUnrelatedDue)) < 1.0)

        // Undo must restore c1 AND both buried siblings back to their exact original dueAt
        try review.undo(undo)
        let restoredC2 = try #require(try db.reader.read { try ReviewRepository.card($0, id: c2ID) })
        let restoredC3 = try #require(try db.reader.read { try ReviewRepository.card($0, id: c3ID) })
        #expect(abs(restoredC2.dueAt.timeIntervalSince(originalC2Due)) < 1.0)
        #expect(abs(restoredC3.dueAt.timeIntervalSince(originalC3Due)) < 1.0)
    }

    @Test("Audio review items extract prompt, standalone mnemonic, and full branch children with notes")
    func audioReviewItemExtraction() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)

        let doc = try outline.createDocument(title: "医学记忆卡片")
        let docID = try #require(doc.id)
        let root = try #require(try outline.nodes(in: docID).first)
        let rootID = try #require(root.id)

        let branchNode = try outline.insertNode(
            documentID: docID,
            .lastChild(of: rootID),
            content: "心衰四大基石药物",
            note: "【助记】沙贝螺达\n用于慢性射血分数降低型心衰",
            qaMode: .children
        )
        let branchID = try #require(branchNode.id)
        _ = try outline.insertNode(documentID: docID, .lastChild(of: branchID), content: "ARNI / ACEI", note: "改善重构")
        _ = try outline.insertNode(documentID: docID, .lastChild(of: branchID), content: "β受体阻滞剂")
        _ = try outline.insertNode(documentID: docID, .lastChild(of: branchID), content: "MRA 醛固酮拮抗剂")

        let items = try ReviewAnalyticsSupport.audioReviewItems(database: db, filter: .dueFirst, limit: 20)
        let matched = try #require(items.first(where: { $0.nodeID == branchID }))

        #expect(matched.prompt == "心衰四大基石药物")
        #expect(matched.mnemonic == "沙贝螺达")
        #expect(matched.documentTitle == "医学记忆卡片")
        #expect(matched.answer.contains("ARNI / ACEI"))
        #expect(matched.answer.contains("β受体阻滞剂"))
        #expect(matched.answer.contains("MRA 醛固酮拮抗剂"))
        #expect(matched.answer.contains("改善重构"))
    }
}
