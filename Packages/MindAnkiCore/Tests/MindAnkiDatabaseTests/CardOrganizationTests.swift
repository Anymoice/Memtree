import Foundation
import GRDB
import Testing
@testable import MindAnkiDatabase
import MindAnkiFSRS
import MindAnkiModels

@Suite("Card organisation & 3-tier grading (schema v4)")
struct CardOrganizationTests {
    let db: AppDatabase
    let outline: OutlineRepository
    let review: ReviewRepository
    let browser: BrowserRepository
    let stats: StatisticsRepository
    let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    init() throws {
        db = try AppDatabase.inMemory()
        outline = OutlineRepository(db)
        review = ReviewRepository(db)
        browser = BrowserRepository(db)
        stats = StatisticsRepository(db)
    }

    @Test("Familiar cards exit future scheduling, due counts, and forecast; undo restores them")
    func familiarExcludesFromScheduling() throws {
        let doc = try outline.createDocument(title: "Deck", now: t0)
        let n1 = try outline.nodes(in: doc.id!)[0].id!
        try outline.updateNode(n1, content: "{{c1::One}} and {{c2::Two}}", now: t0)
        let cards = try db.reader.read { try Flashcard.order(Column("cloze_index")).fetchAll($0) }
        #expect(cards.count == 2)
        let c1 = cards[0].id!, c2 = cards[1].id!

        // Grade c1 so it has a future due date in forecast.
        _ = try review.grade(cardID: c1, rating: .easy, scheduler: FSRSScheduler(), now: t0)
        let beforeForecast = try stats.forecast(days: 30, now: t0).reduce(0) { $0 + $1.count }
        #expect(beforeForecast == 1)

        // Mark c1 and c2 familiar: daily queue, due counts, and forecast all drop to 0.
        let undo1 = try review.markFamiliar(c1)
        try review.setFamiliar([c2], true)

        let counts = try review.deckCounts(now: t0)[doc.id!]!
        #expect(counts.dueTotal == 0)
        #expect(counts.familiar == 2)
        #expect(try review.queue(.daily(documentID: nil), now: t0).isEmpty)
        #expect(try stats.forecast(days: 30, now: t0).allSatisfy { $0.count == 0 })

        // Heat map treats familiar cards as mastered.
        let mastery = try review.mastery(documentID: doc.id!, now: t0)
        #expect(mastery[n1] == .mastered)

        // Overview counts familiar cards separately.
        let overview = try stats.overview(now: t0)
        #expect(overview.familiarCards == 2 && overview.newCards == 0 && overview.reviewCards == 0)

        // Browser filter finds familiar cards.
        let famRows = try browser.rows(BrowserFilter(state: .familiar), now: t0)
        #expect(famRows.count == 2)

        // Undo restores c1's scheduling.
        try review.undo(undo1)
        let restored = try #require(try db.reader.read { try Flashcard.fetchOne($0, key: c1) })
        #expect(!restored.isFamiliar)
        #expect(try stats.forecast(days: 30, now: t0).reduce(0) { $0 + $1.count } == 1)
    }

    @Test("Three-tier grades (困难 / 一般 / 简单), stars and category flags partition and filter cleanly")
    func gradesStarsAndFlags() throws {
        let doc = try outline.createDocument(title: "Deck", now: t0)
        let n1 = try outline.nodes(in: doc.id!)[0].id!
        try outline.updateNode(n1, content: "{{c1::A}} {{c2::B}} {{c3::C}}", now: t0)
        let cards = try db.reader.read { try Flashcard.order(Column("cloze_index")).fetchAll($0) }
        let c1 = cards[0].id!, c2 = cards[1].id!, c3 = cards[2].id!

        // 3-button choices map to FSRS ratings and record lastGrade.
        let scheduler = FSRSScheduler()
        _ = try review.grade(cardID: c1, rating: CardGrade.hard.fsrsRating(), scheduler: scheduler, now: t0)
        _ = try review.grade(cardID: c2, rating: CardGrade.normal.fsrsRating(), scheduler: scheduler, now: t0)
        _ = try review.grade(cardID: c3, rating: CardGrade.easy.fsrsRating(), scheduler: scheduler, now: t0)

        #expect(try browser.rows(BrowserFilter(grade: .hard), now: t0).map(\.id) == [c1])
        #expect(try browser.rows(BrowserFilter(grade: .normal), now: t0).map(\.id) == [c2])
        #expect(try browser.rows(BrowserFilter(grade: .easy), now: t0).map(\.id) == [c3])

        // Star & category flags.
        #expect(try review.toggleStarred(c1) == true)
        try review.setFlag([c1], .red)
        try review.setFlag([c2], .blue)

        #expect(try browser.rows(BrowserFilter(state: .starred), now: t0).map(\.id) == [c1])
        #expect(try browser.rows(BrowserFilter(state: .flagged), now: t0).count == 2)
        #expect(try browser.rows(BrowserFilter(flag: .blue), now: t0).map(\.id) == [c2])

        #expect(try review.queue(.starred, now: t0).map(\.id) == [c1])
        #expect(try review.queue(.flagged(.red), now: t0).map(\.id) == [c1])
        #expect(try review.queue(.grade(.hard), now: t0).map(\.id) == [c1])

        let summary = try db.reader.read { try BrowserRepository.summary($0, now: t0) }
        #expect(summary.total == 3)
        #expect(summary.hard == 1 && summary.normal == 1 && summary.easy == 1)
        #expect(summary.starred == 1 && summary.flagged == 2)
        #expect(summary.byFlag[.red] == 1 && summary.byFlag[.blue] == 1)

        // Sync round-trip preserves v4 card attributes.
        let sync = SyncRepository(db)
        try sync.resetOutboxForFullUpload()
        let records = try sync.records(for: try sync.pendingChanges(limit: 1000))
        let target = try AppDatabase.inMemory()
        let applied = try SyncRepository(target).apply(records)
        #expect(applied.failed.isEmpty && applied.deferred.isEmpty)
        let targetSummary = try target.reader.read { try BrowserRepository.summary($0, now: t0) }
        #expect(targetSummary == summary)
    }
}
