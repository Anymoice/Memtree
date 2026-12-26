import Foundation
import GRDB
import MindAnkiFSRS
import MindAnkiModels
import MindAnkiSync

/// What a review session draws from.
public enum ReviewScope: Sendable, Hashable, Codable {
    /// Daily FSRS queue (due + daily new limit). `nil` = every document.
    case daily(documentID: RowID?)
    /// Daily FSRS queue restricted to all documents recursively inside a folder group.
    case dailyFolder(RowID)
    /// Every active card of a document (cram).
    case document(RowID)
    /// Every active card recursively inside a folder group (cram).
    case folder(RowID)
    /// Every active card under a node, the node included (mind-map branch review).
    case subtree(RowID)
    /// Every active card on nodes carrying `#tag`.
    case tag(String)
    /// Mistake book: `lapses >= 2`.
    case mistakes
    /// Starred / favourite cards.
    case starred
    /// Cards carrying a category flag (`nil` = any non-zero flag).
    case flagged(CardFlag?)
    /// Cards in one 3-tier difficulty bucket (`困难` / `一般` / `简单`).
    case grade(CardGrade)
    /// Explicit multi-selected card IDs from the card browser.
    case custom([RowID])
    /// Exam-day forgetting-risk priority queue sorted by lowest predicted FSRS retrievability on exam day.
    case examRisk(daysUntilExam: Int, maxRetrievability: Double, documentID: RowID?, folderID: RowID?)

    public var isDaily: Bool {
        switch self {
        case .daily, .dailyFolder: true
        default: false
        }
    }
}

/// Per-deck counters shown as badges.
public struct DeckCounts: Sendable, Hashable {
    public var newAvailable: Int
    public var learning: Int
    public var review: Int
    public var familiar: Int
    public var total: Int
    public var dueTotal: Int { newAvailable + learning + review }

    public init(newAvailable: Int = 0, learning: Int = 0, review: Int = 0, familiar: Int = 0, total: Int = 0) {
        self.newAvailable = newAvailable
        self.learning = learning
        self.review = review
        self.familiar = familiar
        self.total = total
    }
}

/// Heat-map classification of a node (worst card wins).
public enum MasteryLevel: Int, Sendable, Hashable, Comparable, CaseIterable {
    /// No cards on the node.
    case noCards = 0
    /// Stable, not due (or marked permanently familiar).
    case mastered = 1
    /// New, never studied.
    case fresh = 2
    /// Learning / relearning, or due today.
    case learning = 3
    /// Overdue, or a frequently forgotten card.
    case weak = 4

    public static func < (l: MasteryLevel, r: MasteryLevel) -> Bool { l.rawValue < r.rawValue }
}

/// Snapshot needed to undo one review, sibling bury, or familiar action.
public struct ReviewUndo: Sendable, Hashable {
    public var before: Flashcard
    public var logID: RowID?
    public var buriedSiblings: [Flashcard]

    public init(before: Flashcard, logID: RowID? = nil, buriedSiblings: [Flashcard] = []) {
        self.before = before
        self.logID = logID
        self.buriedSiblings = buriedSiblings
    }
}

/// Day boundary (Anki-style rollover hour, default 4 am local time).
public struct StudyDay: Sendable, Hashable {
    public var rolloverHour: Int
    public var calendar: Calendar

    public init(rolloverHour: Int = 4, calendar: Calendar = .current) {
        self.rolloverHour = rolloverHour
        self.calendar = calendar
    }

    public func start(of date: Date) -> Date {
        let shifted = date.addingTimeInterval(TimeInterval(-rolloverHour * 3600))
        return calendar.startOfDay(for: shifted).addingTimeInterval(TimeInterval(rolloverHour * 3600))
    }

    public func end(of date: Date) -> Date {
        calendar.date(byAdding: .day, value: 1, to: start(of: date)) ?? start(of: date).addingTimeInterval(86_400)
    }
}

/// Queue building, grading and scheduling statistics.
public struct ReviewRepository: Sendable {
    public let database: AppDatabase
    public var studyDay: StudyDay
    /// Learning cards due within this window are shown now (Anki "learn ahead").
    public var learnAhead: TimeInterval = 20 * 60

    public init(_ database: AppDatabase, studyDay: StudyDay = StudyDay()) {
        self.database = database
        self.studyDay = studyDay
    }

    /// SQL expression matching `Flashcard.effectiveGrade`.
    public static func gradePredicate(for grade: CardGrade, alias a: String = "c") -> String {
        let hardCond = "(\(a).lapses >= 2 OR \(a).difficulty >= 6.8)"
        let easyCond = "((\(a).state = 'review' AND \(a).scheduled_days >= 21 AND \(a).difficulty > 0 AND \(a).difficulty <= 4.5) OR \(a).is_familiar = 1)"
        switch grade {
        case .hard:
            return "(\(a).last_grade = 'hard' OR (\(a).last_grade IS NULL AND \(hardCond)))"
        case .easy:
            return "(\(a).last_grade = 'easy' OR (\(a).last_grade IS NULL AND NOT \(hardCond) AND \(easyCond)))"
        case .normal:
            return "(\(a).last_grade = 'normal' OR (\(a).last_grade IS NULL AND NOT \(hardCond) AND NOT \(easyCond)))"
        }
    }

    // MARK: Counts

    /// Counters for every document (missing documents have no cards).
    public func deckCounts(now: Date = .now) throws -> [RowID: DeckCounts] {
        try database.reader.read { db in try Self.deckCounts(db, now: now, studyDay: studyDay, learnAhead: learnAhead) }
    }

    public static func deckCounts(_ db: Database, now: Date, studyDay: StudyDay = StudyDay(), learnAhead: TimeInterval = 1200) throws -> [RowID: DeckCounts] {
        let dayStart = studyDay.start(of: now).timeIntervalSince1970
        let dayEnd = studyDay.end(of: now).timeIntervalSince1970
        let rows = try Row.fetchAll(db, sql: """
            SELECT d.id AS doc, d.daily_new_limit AS lim,
              (SELECT COUNT(*) FROM flashcards c WHERE c.document_id = d.id AND c.is_suspended = 0 AND c.is_familiar = 0 AND c.state = 'new') AS new_count,
              (SELECT COUNT(*) FROM flashcards c WHERE c.document_id = d.id AND c.is_suspended = 0 AND c.is_familiar = 0
                    AND c.state IN ('learning','relearning') AND c.due_at <= ?) AS lrn,
              (SELECT COUNT(*) FROM flashcards c WHERE c.document_id = d.id AND c.is_suspended = 0 AND c.is_familiar = 0
                    AND c.state = 'review' AND c.due_at < ?) AS rev,
              (SELECT COUNT(*) FROM flashcards c WHERE c.document_id = d.id AND c.is_familiar = 1) AS fam,
              (SELECT COUNT(*) FROM flashcards c WHERE c.document_id = d.id) AS total,
              (SELECT COUNT(DISTINCT l.card_id) FROM review_logs l JOIN flashcards c ON c.id = l.card_id
                    WHERE c.document_id = d.id AND l.state_before = 'new' AND l.reviewed_at >= ?) AS introduced
            FROM documents d
            WHERE d.deleted_at IS NULL
            """, arguments: [now.timeIntervalSince1970 + learnAhead, dayEnd, dayStart])
        var result: [RowID: DeckCounts] = [:]
        for row in rows {
            let limit: Int = row["lim"]
            let introduced: Int = row["introduced"]
            let newCount: Int = row["new_count"]
            result[row["doc"]] = DeckCounts(
                newAvailable: max(0, min(newCount, limit - introduced)),
                learning: row["lrn"],
                review: row["rev"],
                familiar: row["fam"],
                total: row["total"]
            )
        }
        return result
    }

    // MARK: Queue

    /// Ordered card IDs for a session.
    /// Cards marked `is_familiar = 1` are never scheduled for review.
    public func queue(_ scope: ReviewScope, now: Date = .now) throws -> [Flashcard] {
        if case .examRisk(let daysUntilExam, let maxRetrievability, let documentID, let folderID) = scope {
            let items = try ReviewAnalyticsSupport.examRiskCards(
                database: database,
                daysUntilExam: daysUntilExam,
                maxRetrievability: maxRetrievability,
                includeNewCards: true,
                documentID: documentID,
                folderID: folderID,
                limit: 160,
                now: now
            )
            return items.map(\.card)
        }
        return try database.reader.read { db in try queue(db, scope, now: now) }
    }

    func queue(_ db: Database, _ scope: ReviewScope, now: Date) throws -> [Flashcard] {
        switch scope {
        case .daily(let documentID):
            return try dailyQueue(db, documentIDs: documentID.map { [$0] }, now: now)
        case .dailyFolder(let folderID):
            let docIDs = try OutlineRepository.recursiveDocumentIDs(db, inFolder: folderID)
            guard !docIDs.isEmpty else { return [] }
            return try dailyQueue(db, documentIDs: docIDs, now: now)
        case .document(let id):
            return try Flashcard.fetchAll(db, sql: "SELECT * FROM flashcards WHERE document_id = ? AND is_suspended = 0 AND is_familiar = 0 ORDER BY due_at, id", arguments: [id])
        case .folder(let folderID):
            let docIDs = try OutlineRepository.recursiveDocumentIDs(db, inFolder: folderID)
            guard !docIDs.isEmpty else { return [] }
            let placeholders = Array(repeating: "?", count: docIDs.count).joined(separator: ",")
            return try Flashcard.fetchAll(
                db,
                sql: "SELECT * FROM flashcards WHERE document_id IN (\(placeholders)) AND is_suspended = 0 AND is_familiar = 0 ORDER BY due_at, id",
                arguments: StatementArguments(docIDs)
            )
        case .subtree(let root):
            let ids = try OutlineRepository.subtreeIDs(db, rootID: root)
            let all = try Flashcard
                .filter(ids.contains(Column("node_id")))
                .filter(Column("is_suspended") == false && Column("is_familiar") == false)
                .fetchAll(db)
            let rank = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
            let node = try OutlineNode.fetchOne(db, key: root)
            if let doc = node?.documentID {
                let tree = OutlineTree(nodes: try OutlineRepository.nodes(db, documentID: doc))
                let pre = Dictionary(uniqueKeysWithValues: tree.subtree(of: root).enumerated().map { ($1, $0) })
                return all.sorted { (pre[$0.nodeID] ?? 0, $0.clozeIndex) < (pre[$1.nodeID] ?? 0, $1.clozeIndex) }
            }
            return all.sorted { (rank[$0.nodeID] ?? 0, $0.clozeIndex) < (rank[$1.nodeID] ?? 0, $1.clozeIndex) }
        case .tag(let tag):
            let clean = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
            return try Flashcard.fetchAll(db, sql: """
                SELECT c.* FROM flashcards c JOIN node_tags t ON t.node_id = c.node_id
                JOIN documents d ON d.id = c.document_id
                WHERE d.deleted_at IS NULL AND (t.tag = ? OR t.tag LIKE ? ESCAPE '\\') AND c.is_suspended = 0 AND c.is_familiar = 0
                GROUP BY c.id ORDER BY c.due_at, c.id
                """, arguments: [clean, Self.likeEscape(clean) + "/%"])
        case .mistakes:
            return try Flashcard.fetchAll(db, sql: "SELECT c.* FROM flashcards c JOIN documents d ON d.id = c.document_id WHERE d.deleted_at IS NULL AND c.lapses >= 2 AND c.is_suspended = 0 AND c.is_familiar = 0 ORDER BY c.lapses DESC, c.due_at")
        case .starred:
            return try Flashcard.fetchAll(db, sql: "SELECT c.* FROM flashcards c JOIN documents d ON d.id = c.document_id WHERE d.deleted_at IS NULL AND c.is_starred = 1 AND c.is_suspended = 0 AND c.is_familiar = 0 ORDER BY c.due_at, c.id")
        case .flagged(let specific):
            if let specific, specific != .none {
                return try Flashcard.fetchAll(db, sql: "SELECT c.* FROM flashcards c JOIN documents d ON d.id = c.document_id WHERE d.deleted_at IS NULL AND c.flag = ? AND c.is_suspended = 0 AND c.is_familiar = 0 ORDER BY c.due_at, c.id", arguments: [specific.rawValue])
            }
            return try Flashcard.fetchAll(db, sql: "SELECT c.* FROM flashcards c JOIN documents d ON d.id = c.document_id WHERE d.deleted_at IS NULL AND c.flag > 0 AND c.is_suspended = 0 AND c.is_familiar = 0 ORDER BY c.flag, c.due_at, c.id")
        case .grade(let grade):
            return try Flashcard.fetchAll(db, sql: "SELECT c.* FROM flashcards c JOIN documents d ON d.id = c.document_id WHERE d.deleted_at IS NULL AND \(Self.gradePredicate(for: grade)) AND c.is_suspended = 0 AND c.is_familiar = 0 ORDER BY c.due_at, c.id")
        case .custom(let ids):
            guard !ids.isEmpty else { return [] }
            let fetched = try Flashcard.filter(ids.contains(Column("id"))).fetchAll(db)
            let byID = Dictionary(uniqueKeysWithValues: fetched.compactMap { c in c.id.map { ($0, c) } })
            return ids.compactMap { byID[$0] }
        case .examRisk:
            return []
        }
    }

    /// Defers sibling cards sharing the same `nodeID` (e.g. `c2`, `c3` cloze siblings of `c1`)
    /// until the start of the next study day so reviewing one card does not immediately spoil its siblings.
    /// Returns the original `Flashcard` records before deferral so `undo(_:)` can restore them cleanly.
    public func burySiblings(
        of cardID: RowID,
        nodeID: RowID,
        deferInDatabase: Bool = true,
        now: Date = .now
    ) throws -> [Flashcard] {
        let nextDayStart = studyDay.end(of: now)
        if !deferInDatabase {
            return try database.reader.read { db in
                try Flashcard.fetchAll(db, sql: """
                    SELECT * FROM flashcards
                    WHERE node_id = ? AND id != ? AND is_suspended = 0 AND is_familiar = 0
                    """, arguments: [nodeID, cardID])
            }
        }
        return try database.writer.write { db in
            let siblings = try Flashcard.fetchAll(db, sql: """
                SELECT * FROM flashcards
                WHERE node_id = ? AND id != ? AND is_suspended = 0 AND is_familiar = 0
                  AND due_at < ?
                """, arguments: [nodeID, cardID, nextDayStart.timeIntervalSince1970])
            guard !siblings.isEmpty else { return [] }
            for var sib in siblings {
                sib.dueAt = nextDayStart
                try sib.update(db)
            }
            return siblings
        }
    }

    /// Returns all active sibling card IDs sharing `nodeID` other than `cardID`.
    public func siblingCardIDs(of cardID: RowID, nodeID: RowID) throws -> [RowID] {
        try database.reader.read { db in
            try RowID.fetchAll(db, sql: """
                SELECT id FROM flashcards
                WHERE node_id = ? AND id != ? AND is_suspended = 0 AND is_familiar = 0
                """, arguments: [nodeID, cardID])
        }
    }

    private func dailyQueue(_ db: Database, documentIDs: [RowID]?, now: Date) throws -> [Flashcard] {
        let counts = try Self.deckCounts(db, now: now, studyDay: studyDay, learnAhead: learnAhead)
        let docFilter: String
        if let documentIDs {
            guard !documentIDs.isEmpty else { return [] }
            let list = documentIDs.map(String.init).joined(separator: ",")
            docFilter = "AND document_id IN (\(list))"
        } else {
            docFilter = "AND document_id IN (SELECT id FROM documents WHERE deleted_at IS NULL)"
        }
        let learning = try Flashcard.fetchAll(db, sql: """
            SELECT * FROM flashcards WHERE is_suspended = 0 AND is_familiar = 0 AND state IN ('learning','relearning')
            AND due_at <= ? \(docFilter) ORDER BY due_at
            """, arguments: [now.timeIntervalSince1970 + learnAhead])
        let reviews = try Flashcard.fetchAll(db, sql: """
            SELECT * FROM flashcards WHERE is_suspended = 0 AND is_familiar = 0 AND state = 'review'
            AND due_at < ? \(docFilter) ORDER BY due_at
            """, arguments: [studyDay.end(of: now).timeIntervalSince1970])
        var fresh: [Flashcard] = []
        let docs = documentIDs ?? Array(counts.keys).sorted()
        for doc in docs {
            let limit = counts[doc]?.newAvailable ?? 0
            guard limit > 0 else { continue }
            fresh += try Flashcard.fetchAll(db, sql: """
                SELECT c.* FROM flashcards c JOIN outline_nodes n ON n.id = c.node_id
                WHERE c.document_id = ? AND c.is_suspended = 0 AND c.is_familiar = 0 AND c.state = 'new'
                ORDER BY c.created_at, n.sort_order, c.cloze_index LIMIT ?
                """, arguments: [doc, limit])
        }
        return learning + reviews + fresh
    }

    // MARK: Grading

    /// Preview of all four outcomes (for button labels).
    public func preview(_ card: Flashcard, scheduler: FSRSScheduler, now: Date = .now) -> FSRSPreview {
        scheduler.preview(card.fsrsCard, now: now, seed: UInt64(bitPattern: card.id ?? 0))
    }

    /// Applies a rating: updates the card (including `lastGrade`) and appends a log in one transaction.
    @discardableResult
    public func grade(
        cardID: RowID,
        rating: Rating,
        scheduler: FSRSScheduler,
        durationMs: Int = 0,
        now: Date = .now
    ) throws -> (card: Flashcard, undo: ReviewUndo) {
        try database.writer.write { db in
            guard var card = try Flashcard.fetchOne(db, key: cardID) else { throw OutlineError.nodeNotFound(cardID) }
            let before = card
            let outcome = scheduler.review(card.fsrsCard, rating: rating, now: now, seed: UInt64(bitPattern: cardID))
            card.apply(outcome.card)
            card.lastGrade = CardGrade(rating: rating)
            try card.update(db)
            var log = ReviewLog(
                cardID: cardID, rating: rating,
                stateBefore: outcome.log.stateBefore,
                stabilityBefore: outcome.log.stabilityBefore,
                difficultyBefore: outcome.log.difficultyBefore,
                elapsedDays: outcome.log.elapsedDays,
                scheduledDays: outcome.log.scheduledDays,
                reviewDurationMs: max(0, durationMs),
                reviewedAt: now
            )
            try log.insert(db)
            return (card, ReviewUndo(before: before, logID: log.id))
        }
    }

    /// Reverts a `grade`, sibling bury, or `markFamiliar` call.
    public func undo(_ undo: ReviewUndo) throws {
        try database.writer.write { db in
            if try Flashcard.exists(db, key: undo.before.id ?? -1) {
                try undo.before.update(db)
            }
            for sibling in undo.buriedSiblings {
                if try Flashcard.exists(db, key: sibling.id ?? -1) {
                    try sibling.update(db)
                }
            }
            if let logID = undo.logID { _ = try ReviewLog.deleteOne(db, key: logID) }
        }
    }

    // MARK: Card organisation (star, flag, familiar, grade, suspend, reset)

    public func setSuspended(_ cardIDs: [RowID], _ suspended: Bool) throws {
        try database.writer.write { db in
            for id in cardIDs {
                try db.execute(sql: "UPDATE flashcards SET is_suspended = ? WHERE id = ?", arguments: [suspended, id])
            }
        }
    }

    public func setStarred(_ cardIDs: [RowID], _ starred: Bool) throws {
        try database.writer.write { db in
            for id in cardIDs {
                try db.execute(sql: "UPDATE flashcards SET is_starred = ? WHERE id = ?", arguments: [starred, id])
            }
        }
    }

    @discardableResult
    public func toggleStarred(_ cardID: RowID) throws -> Bool {
        try database.writer.write { db in
            let current = try Bool.fetchOne(db, sql: "SELECT is_starred FROM flashcards WHERE id = ?", arguments: [cardID]) ?? false
            let next = !current
            try db.execute(sql: "UPDATE flashcards SET is_starred = ? WHERE id = ?", arguments: [next, cardID])
            return next
        }
    }

    public func setFlag(_ cardIDs: [RowID], _ flag: CardFlag) throws {
        try database.writer.write { db in
            for id in cardIDs {
                try db.execute(sql: "UPDATE flashcards SET flag = ? WHERE id = ?", arguments: [flag.rawValue, id])
            }
        }
    }

    public func cardMetadata(forNode nodeID: RowID) throws -> (isStarred: Bool, flag: CardFlag) {
        try database.reader.read { db in
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT is_starred, flag FROM flashcards WHERE node_id = ? LIMIT 1",
                arguments: [nodeID]
            ) {
                let starred: Bool = row["is_starred"] ?? false
                let flagRaw: Int = row["flag"] ?? 0
                return (starred, CardFlag(rawValue: flagRaw) ?? .none)
            }
            return (false, .none)
        }
    }

    /// Marks or unmarks cards as permanently familiar (excluded from future scheduled reviews).
    public func setFamiliar(_ cardIDs: [RowID], _ familiar: Bool) throws {
        try database.writer.write { db in
            for id in cardIDs {
                try db.execute(sql: "UPDATE flashcards SET is_familiar = ? WHERE id = ?", arguments: [familiar, id])
            }
        }
    }

    /// Marks a single card familiar during a review session and returns an undo snapshot.
    @discardableResult
    public func markFamiliar(_ cardID: RowID) throws -> ReviewUndo {
        try database.writer.write { db in
            guard var card = try Flashcard.fetchOne(db, key: cardID) else { throw OutlineError.nodeNotFound(cardID) }
            let before = card
            card.isFamiliar = true
            try card.update(db)
            return ReviewUndo(before: before, logID: nil)
        }
    }

    public func setGrade(_ cardIDs: [RowID], _ grade: CardGrade?) throws {
        try database.writer.write { db in
            for id in cardIDs {
                try db.execute(sql: "UPDATE flashcards SET last_grade = ? WHERE id = ?", arguments: [grade?.rawValue, id])
            }
        }
    }

    /// Forgets progress: back to `new`, due now, clears `is_familiar` and `last_grade`.
    public func reset(_ cardIDs: [RowID], now: Date = .now) throws {
        try database.writer.write { db in
            for id in cardIDs {
                try db.execute(sql: """
                    UPDATE flashcards SET state = 'new', due_at = ?, stability = 0, difficulty = 0, elapsed_days = 0,
                    scheduled_days = 0, learning_steps = 0, reps = 0, lapses = 0, last_review_at = NULL,
                    is_familiar = 0, last_grade = NULL WHERE id = ?
                    """, arguments: [now.timeIntervalSince1970, id])
            }
        }
    }

    // MARK: Heat map

    /// Mastery level per node of a document (nodes without cards are omitted).
    public func mastery(documentID: RowID, now: Date = .now) throws -> [RowID: MasteryLevel] {
        try database.reader.read { db in
            let cards = try Flashcard.filter(Column("document_id") == documentID).fetchAll(db)
            return Self.mastery(cards: cards, now: now, studyDay: studyDay)
        }
    }

    public static func cards(_ db: Database, documentID: RowID) throws -> [Flashcard] {
        try Flashcard.filter(Column("document_id") == documentID).fetchAll(db)
    }

    public static func cards(_ db: Database, nodeID: RowID) throws -> [Flashcard] {
        try Flashcard.filter(Column("node_id") == nodeID).order(Column("cloze_index")).fetchAll(db)
    }

    public static func card(_ db: Database, id: RowID) throws -> Flashcard? {
        try Flashcard.fetchOne(db, key: id)
    }

    public static func mastery(cards: [Flashcard], now: Date, studyDay: StudyDay = StudyDay()) -> [RowID: MasteryLevel] {
        let dayStart = studyDay.start(of: now)
        let dayEnd = studyDay.end(of: now)
        var result: [RowID: MasteryLevel] = [:]
        for card in cards {
            let level: MasteryLevel
            if card.isFamiliar {
                level = .mastered
            } else {
                switch card.state {
                case .new: level = .fresh
                case .learning, .relearning: level = card.dueAt < dayStart ? .weak : .learning
                case .review:
                    if card.dueAt < dayStart || card.lapses >= 3 { level = .weak }
                    else if card.dueAt < dayEnd { level = .learning }
                    else { level = .mastered }
                }
            }
            result[card.nodeID] = max(result[card.nodeID] ?? .noCards, level)
        }
        return result
    }

    static func likeEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
    }
}

// MARK: - Flashcard ⇄ FSRSCard

extension Flashcard {
    public var fsrsCard: FSRSCard {
        FSRSCard(
            state: state, dueAt: dueAt, stability: stability, difficulty: difficulty,
            elapsedDays: elapsedDays, scheduledDays: scheduledDays, learningSteps: learningSteps,
            reps: reps, lapses: lapses, lastReviewAt: lastReviewAt
        )
    }

    public mutating func apply(_ s: FSRSCard) {
        state = s.state
        dueAt = s.dueAt
        stability = s.stability
        difficulty = s.difficulty
        elapsedDays = s.elapsedDays
        scheduledDays = s.scheduledDays
        learningSteps = s.learningSteps
        reps = s.reps
        lapses = s.lapses
        lastReviewAt = s.lastReviewAt
    }
}
