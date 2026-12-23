import Foundation
import GRDB
import MindAnkiFSRS
import MindAnkiModels
import MindAnkiSync

// MARK: - Settings

/// Typed access to the `app_settings` key/value table (JSON values).
public struct SettingsRepository: Sendable {
    public let database: AppDatabase
    public init(_ database: AppDatabase) { self.database = database }

    public enum Key: String, Sendable, CaseIterable {
        case fsrsParameters = "fsrs.parameters"
        case rolloverHour = "study.rolloverHour"
        case sampleInstalled = "library.sampleInstalled"
        case homeTodoItems = "home.todoItems"
        case homeCountdownGoal = "home.countdownGoal"
        case userProfile = "user.profile"
        case userCheckIn = "user.checkin"
        case syncedPreferences = "app.syncedPreferences"
    }

    public func value<T: Decodable & Sendable>(_ type: T.Type, for key: Key) throws -> T? {
        try database.reader.read { db in try Self.value(db, type, for: key) }
    }

    public static func value<T: Decodable>(_ db: Database, _ type: T.Type, for key: Key) throws -> T? {
        guard let json = try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = ?", arguments: [key.rawValue]) else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    public func set<T: Encodable & Sendable>(_ value: T, for key: Key) throws {
        try database.writer.write { db in try Self.set(db, value, for: key) }
    }

    public static func set<T: Encodable>(_ db: Database, _ value: T, for key: Key) throws {
        let data = try JSONEncoder().encode(value)
        try db.execute(sql: "INSERT INTO app_settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                       arguments: [key.rawValue, String(decoding: data, as: UTF8.self)])
    }

    public func fsrsParameters() -> FSRSParameters {
        (try? value(FSRSParameters.self, for: .fsrsParameters)) ?? .default
    }

    public func rolloverHour() -> Int {
        min(max((try? value(Int.self, for: .rolloverHour)) ?? 4, 0), 23)
    }

    public func homeTodos() -> [HomeTodoItem] {
        (try? value([HomeTodoItem].self, for: .homeTodoItems)) ?? []
    }

    public func setHomeTodos(_ items: [HomeTodoItem]) throws {
        try set(items, for: .homeTodoItems)
    }

    public func countdownGoal() -> HomeCountdownGoal? {
        try? value(HomeCountdownGoal.self, for: .homeCountdownGoal)
    }

    public func setCountdownGoal(_ goal: HomeCountdownGoal?) throws {
        if let goal {
            try set(goal, for: .homeCountdownGoal)
        } else {
            try database.writer.write { db in
                try db.execute(sql: "DELETE FROM app_settings WHERE key = ?", arguments: [Key.homeCountdownGoal.rawValue])
            }
        }
    }

    public func userProfile() -> UserProfile {
        (try? value(UserProfile.self, for: .userProfile)) ?? UserProfile()
    }

    public func setUserProfile(_ profile: UserProfile) throws {
        try set(profile, for: .userProfile)
    }

    public func checkInState() -> CheckInState {
        (try? value(CheckInState.self, for: .userCheckIn)) ?? CheckInState()
    }

    public func setCheckInState(_ state: CheckInState) throws {
        try set(state, for: .userCheckIn)
    }
}

// MARK: - Search

public struct SearchHit: Sendable, Hashable, Identifiable {
    public var id: RowID { nodeID }
    public var nodeID: RowID
    public var documentID: RowID
    public var documentTitle: String
    public var content: String
    public var note: String?
}

public struct TagCount: Sendable, Hashable, Identifiable {
    public var id: String { tag }
    public var tag: String
    public var count: Int
}

/// Unified cross-document search result for the global command palette (`⌘K`).
public struct GlobalSearchResult: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case document
        case node
        case card
    }

    public var id: String { "\(kind.rawValue)-\(documentID)-\(nodeID ?? 0)-\(cardID ?? 0)" }
    public var kind: Kind
    public var documentID: RowID
    public var nodeID: RowID?
    public var cardID: RowID?
    public var title: String
    public var subtitle: String
    public var isCardDeck: Bool

    public init(
        kind: Kind,
        documentID: RowID,
        nodeID: RowID? = nil,
        cardID: RowID? = nil,
        title: String,
        subtitle: String = "",
        isCardDeck: Bool = false
    ) {
        self.kind = kind
        self.documentID = documentID
        self.nodeID = nodeID
        self.cardID = cardID
        self.title = title
        self.subtitle = subtitle
        self.isCardDeck = isCardDeck
    }
}

/// Full-text search over node content/notes (FTS5 trigram, CJK friendly) and `#tags`.
public struct SearchRepository: Sendable {
    public let database: AppDatabase
    public init(_ database: AppDatabase) { self.database = database }

    public func search(_ query: String, limit: Int = 100) throws -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return try database.reader.read { db in
            let rows: [Row]
            if q.hasPrefix("#") {
                let tag = String(q.dropFirst())
                rows = try Row.fetchAll(db, sql: """
                    SELECT n.id, n.document_id, d.title, n.content, n.note FROM node_tags t
                    JOIN outline_nodes n ON n.id = t.node_id JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL AND t.tag LIKE ? ESCAPE '\\' GROUP BY n.id ORDER BY d.title, n.sort_order LIMIT ?
                    """, arguments: [ReviewRepository.likeEscape(tag) + "%", limit])
            } else if q.count >= 3 {
                let phrase = "\"" + q.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                rows = try Row.fetchAll(db, sql: """
                    SELECT n.id, n.document_id, d.title, n.content, n.note FROM outline_nodes_fts f
                    JOIN outline_nodes n ON n.id = f.rowid JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL AND outline_nodes_fts MATCH ? ORDER BY rank LIMIT ?
                    """, arguments: [phrase, limit])
            } else {
                let like = "%" + ReviewRepository.likeEscape(q) + "%"
                rows = try Row.fetchAll(db, sql: """
                    SELECT n.id, n.document_id, d.title, n.content, n.note FROM outline_nodes n
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL AND (n.content LIKE ? ESCAPE '\\' OR n.note LIKE ? ESCAPE '\\')
                    ORDER BY d.title, n.sort_order LIMIT ?
                    """, arguments: [like, like, limit])
            }
            return rows.map {
                SearchHit(nodeID: $0[0], documentID: $0[1], documentTitle: $0[2], content: $0[3], note: $0[4])
            }
        }
    }

    /// Global cross-document search returning matching active documents, outline/mind-map nodes, and flashcards.
    public func globalSearch(_ query: String, limit: Int = 60) throws -> [GlobalSearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let like = "%" + ReviewRepository.likeEscape(q) + "%"
        return try database.reader.read { db in
            var results: [GlobalSearchResult] = []
            // 1. Matching active document / deck titles
            let docRows = try Row.fetchAll(db, sql: """
                SELECT id, title, is_card_deck FROM documents
                WHERE deleted_at IS NULL AND title LIKE ? ESCAPE '\\'
                ORDER BY updated_at DESC, id DESC LIMIT ?
                """, arguments: [like, max(5, limit / 3)])
            for r in docRows {
                let isDeck = (r["is_card_deck"] as Int64? ?? 0) != 0
                results.append(GlobalSearchResult(
                    kind: .document,
                    documentID: r["id"],
                    title: r["title"] ?? "未命名文档",
                    subtitle: isDeck ? "卡片牌组" : "思维导图文档",
                    isCardDeck: isDeck
                ))
            }

            // 2. Matching outline nodes (uses FTS5 when >= 3 chars)
            let nodeLimit = max(10, limit / 2)
            let nodeRows: [Row]
            if q.hasPrefix("#") {
                let tag = String(q.dropFirst())
                nodeRows = try Row.fetchAll(db, sql: """
                    SELECT n.id, n.document_id, d.title, d.is_card_deck, n.content, n.note,
                           (SELECT c.id FROM flashcards c WHERE c.node_id = n.id LIMIT 1) AS card_id
                    FROM node_tags t
                    JOIN outline_nodes n ON n.id = t.node_id
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL AND t.tag LIKE ? ESCAPE '\\'
                    GROUP BY n.id ORDER BY d.updated_at DESC, n.sort_order LIMIT ?
                    """, arguments: [ReviewRepository.likeEscape(tag) + "%", nodeLimit])
            } else if q.count >= 3 {
                let phrase = "\"" + q.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                nodeRows = try Row.fetchAll(db, sql: """
                    SELECT n.id, n.document_id, d.title, d.is_card_deck, n.content, n.note,
                           (SELECT c.id FROM flashcards c WHERE c.node_id = n.id LIMIT 1) AS card_id
                    FROM outline_nodes_fts f
                    JOIN outline_nodes n ON n.id = f.rowid
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL AND outline_nodes_fts MATCH ?
                    ORDER BY rank LIMIT ?
                    """, arguments: [phrase, nodeLimit])
            } else {
                nodeRows = try Row.fetchAll(db, sql: """
                    SELECT n.id, n.document_id, d.title, d.is_card_deck, n.content, n.note,
                           (SELECT c.id FROM flashcards c WHERE c.node_id = n.id LIMIT 1) AS card_id
                    FROM outline_nodes n
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL AND (n.content LIKE ? ESCAPE '\\' OR n.note LIKE ? ESCAPE '\\')
                    ORDER BY d.updated_at DESC, n.sort_order LIMIT ?
                    """, arguments: [like, like, nodeLimit])
            }

            for r in nodeRows {
                let docID: RowID = r["document_id"]
                let nodeID: RowID = r["id"]
                let docTitle: String = r["title"] ?? ""
                let isDeck = (r["is_card_deck"] as Int64? ?? 0) != 0
                let content: String = r["content"] ?? ""
                let note: String? = r["note"]
                let cardID: RowID? = r["card_id"]
                let cleaned = String(ClozeRenderer.plainText(MathAndMediaFormatter.stripImageMarkdown(content)).prefix(110))
                let noteCleaned = String(ClozeRenderer.plainText(MathAndMediaFormatter.stripImageMarkdown(note ?? "")).prefix(110))
                let title = cleaned.isEmpty ? noteCleaned : cleaned
                let kind: GlobalSearchResult.Kind = (cardID != nil && isDeck) ? .card : .node
                results.append(GlobalSearchResult(
                    kind: kind,
                    documentID: docID,
                    nodeID: nodeID,
                    cardID: cardID,
                    title: title.isEmpty ? "(空节点)" : title,
                    subtitle: docTitle,
                    isCardDeck: isDeck
                ))
            }
            return Array(results.prefix(limit))
        }
    }

    /// All tags with usage counts (active documents only).
    public func allTags() throws -> [TagCount] {
        try database.reader.read { db in
            try Row.fetchAll(db, sql: """
                SELECT t.tag, COUNT(*) AS n FROM node_tags t
                JOIN outline_nodes n ON n.id = t.node_id
                JOIN documents d ON d.id = n.document_id
                WHERE d.deleted_at IS NULL
                GROUP BY t.tag COLLATE NOCASE ORDER BY n DESC, t.tag
                """)
                .map { TagCount(tag: $0["tag"], count: $0["n"]) }
        }
    }
}

// MARK: - Card browser

public struct BrowserRow: Sendable, Hashable, Identifiable {
    public var id: RowID { card.id ?? 0 }
    public var card: Flashcard
    public var content: String
    public var note: String?
    public var documentTitle: String
    public var isCardDeck: Bool
    /// Pre-formatted 2-line plain-text title computed off the main thread during query decoding.
    public var displayTitle: String
    /// Pre-formatted plain-text note snippet computed off the main thread during query decoding.
    public var displayNote: String

    public init(
        card: Flashcard,
        content: String,
        note: String?,
        documentTitle: String,
        isCardDeck: Bool = false
    ) {
        self.card = card
        self.content = content
        self.note = note
        self.documentTitle = documentTitle
        self.isCardDeck = isCardDeck
        self.displayTitle = Self.compactDisplayText(content, maxChars: 240)
        self.displayNote = note.map { Self.compactDisplayText($0, maxChars: 180) } ?? ""
    }

    /// Fast bounded plain-text sanitizer for card browser rows (strips cloze wrappers, image markdown,
    /// basic HTML tags from imported Anki cards, inline LaTeX, and collapses multi-line whitespace).
    public static func compactDisplayText(_ raw: String, maxChars: Int) -> String {
        guard !raw.isEmpty else { return "" }
        let slice = raw.count > maxChars * 2 ? String(raw.prefix(maxChars * 2)) : raw
        var s = slice
        if s.contains("{{c") {
            s = ClozeRenderer.plainText(s)
        }
        if s.contains("![") {
            s = MathAndMediaFormatter.stripImageMarkdown(s)
        }
        if s.contains("<") && s.contains(">") {
            s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        }
        if s.contains("$") || s.contains("\\(") || s.contains("\\[") {
            s = MathAndMediaFormatter.formatInlineMath(s)
        }
        // Collapse consecutive newlines/spaces into neat single spaces for fast 2-line list rendering.
        var out = String()
        out.reserveCapacity(min(s.count, maxChars))
        var prevSpace = true
        var count = 0
        for ch in s {
            if ch.isWhitespace || ch.isNewline {
                if !prevSpace {
                    out.append(" ")
                    prevSpace = true
                    count += 1
                }
            } else {
                out.append(ch)
                prevSpace = false
                count += 1
            }
            if count >= maxChars { break }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}

public struct BrowserFilter: Sendable, Hashable {
    public enum StateFilter: String, Sendable, CaseIterable {
        case all
        case due
        case starred
        case flagged
        case familiar
        case new
        case learning
        case review
        case suspended
        case mistakes
    }
    public var text: String = ""
    public var documentID: RowID?
    public var folderID: RowID?
    public var state: StateFilter = .all
    public var grade: CardGrade?
    public var flag: CardFlag?

    public init(
        text: String = "",
        documentID: RowID? = nil,
        folderID: RowID? = nil,
        state: StateFilter = .all,
        grade: CardGrade? = nil,
        flag: CardFlag? = nil
    ) {
        self.text = text
        self.documentID = documentID
        self.folderID = folderID
        self.state = state
        self.grade = grade
        self.flag = flag
    }
}

public struct BrowserSummary: Sendable, Hashable {
    public var total = 0
    public var due = 0
    public var hard = 0
    public var normal = 0
    public var easy = 0
    public var starred = 0
    public var flagged = 0
    public var familiar = 0
    public var suspended = 0
    /// Stubborn / leech cards (`lapses >= 2` and not marked familiar).
    public var leeches = 0
    public var byFlag: [CardFlag: Int] = [:]

    public init() {}

    public func count(for grade: CardGrade) -> Int {
        switch grade {
        case .hard: hard
        case .normal: normal
        case .easy: easy
        }
    }
}

public struct BrowserRepository: Sendable {
    public let database: AppDatabase
    public init(_ database: AppDatabase) { self.database = database }

    public func rows(_ filter: BrowserFilter, now: Date = .now, limit: Int = 2000) throws -> [BrowserRow] {
        try database.reader.read { db in try Self.rows(db, filter, now: now, limit: limit) }
    }

    public func summary(documentID: RowID? = nil, folderID: RowID? = nil, now: Date = .now) throws -> BrowserSummary {
        try database.reader.read { db in try Self.summary(db, documentID: documentID, folderID: folderID, now: now) }
    }

    public static func rows(_ db: Database, _ filter: BrowserFilter, now: Date = .now, limit: Int = 2000) throws -> [BrowserRow] {
        var clauses: [String] = []
        var args: [any DatabaseValueConvertible] = []
        if let folderID = filter.folderID {
            let docIDs = try OutlineRepository.recursiveDocumentIDs(db, inFolder: folderID)
            guard !docIDs.isEmpty else { return [] }
            let placeholders = Array(repeating: "?", count: docIDs.count).joined(separator: ",")
            clauses.append("c.document_id IN (\(placeholders))")
            for id in docIDs { args.append(id) }
        } else if let doc = filter.documentID {
            clauses.append("c.document_id = ?")
            args.append(doc)
        }
        switch filter.state {
        case .all: break
        case .new: clauses.append("c.state = 'new' AND c.is_suspended = 0 AND c.is_familiar = 0")
        case .learning: clauses.append("c.state IN ('learning','relearning') AND c.is_suspended = 0 AND c.is_familiar = 0")
        case .review: clauses.append("c.state = 'review' AND c.is_suspended = 0 AND c.is_familiar = 0")
        case .suspended: clauses.append("c.is_suspended = 1")
        case .due: clauses.append("c.due_at <= ? AND c.state <> 'new' AND c.is_suspended = 0 AND c.is_familiar = 0"); args.append(now.timeIntervalSince1970)
        case .mistakes: clauses.append("c.lapses >= 2 AND c.is_familiar = 0")
        case .starred: clauses.append("c.is_starred = 1")
        case .flagged: clauses.append("c.flag > 0")
        case .familiar: clauses.append("c.is_familiar = 1")
        }
        if let grade = filter.grade {
            clauses.append(ReviewRepository.gradePredicate(for: grade, alias: "c"))
        }
        if let flag = filter.flag, flag != .none {
            clauses.append("c.flag = ?")
            args.append(flag.rawValue)
        }
        let text = filter.text.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
            if text.hasPrefix("#") {
                clauses.append("EXISTS(SELECT 1 FROM node_tags t WHERE t.node_id = n.id AND t.tag LIKE ? ESCAPE '\\')")
                args.append(ReviewRepository.likeEscape(String(text.dropFirst())) + "%")
            } else {
                clauses.append("(n.content LIKE ? ESCAPE '\\' OR n.note LIKE ? ESCAPE '\\')")
                let like = "%" + ReviewRepository.likeEscape(text) + "%"
                args.append(like); args.append(like)
            }
        }
        clauses.append("d.deleted_at IS NULL")
        args.append(limit)
        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let rows = try Row.fetchAll(db, sql: """
            SELECT c.*, SUBSTR(n.content, 1, 420) AS n_content, SUBSTR(n.note, 1, 280) AS n_note,
                   d.title AS d_title, d.is_card_deck AS d_is_deck
            FROM flashcards c JOIN outline_nodes n ON n.id = c.node_id JOIN documents d ON d.id = c.document_id
            \(whereSQL) ORDER BY c.due_at, c.id LIMIT ?
            """, arguments: StatementArguments(args))
        return try rows.map { row in
            BrowserRow(
                card: try Flashcard(row: row),
                content: row["n_content"] ?? "",
                note: row["n_note"],
                documentTitle: row["d_title"] ?? "",
                isCardDeck: (row["d_is_deck"] as Int64? ?? 0) != 0
            )
        }
    }

    public static func summary(_ db: Database, documentID: RowID? = nil, folderID: RowID? = nil, now: Date = .now) throws -> BrowserSummary {
        var s = BrowserSummary()
        let cards: [Flashcard]
        if let folderID {
            let docIDs = try OutlineRepository.recursiveDocumentIDs(db, inFolder: folderID)
            guard !docIDs.isEmpty else { return s }
            cards = try Flashcard.filter(docIDs.contains(Column("document_id"))).fetchAll(db)
        } else if let documentID {
            cards = try Flashcard.filter(Column("document_id") == documentID).fetchAll(db)
        } else {
            cards = try Flashcard.fetchAll(
                db,
                sql: "SELECT c.* FROM flashcards c JOIN documents d ON d.id = c.document_id WHERE d.deleted_at IS NULL"
            )
        }
        s.total = cards.count
        for c in cards {
            if c.isStarred { s.starred += 1 }
            if c.flag != .none {
                s.flagged += 1
                s.byFlag[c.flag, default: 0] += 1
            }
            if c.isFamiliar { s.familiar += 1 }
            if c.isSuspended { s.suspended += 1 }
            if c.lapses >= 2 && !c.isFamiliar { s.leeches += 1 }
            if !c.isSuspended && !c.isFamiliar && c.state != .new && c.dueAt <= now {
                s.due += 1
            }
            switch c.effectiveGrade {
            case .hard: s.hard += 1
            case .normal: s.normal += 1
            case .easy: s.easy += 1
            }
        }
        return s
    }
}

// MARK: - Statistics

public struct DailyReviewStat: Sendable, Hashable, Identifiable {
    public var id: Date { day }
    public var day: Date
    public var count: Int
    public var again: Int
    public var newCards: Int
    public var durationMs: Int
    public var retention: Double { count == 0 ? 0 : Double(count - again) / Double(count) }
}

public struct ForecastStat: Sendable, Hashable, Identifiable {
    public var id: Int { dayOffset }
    public var dayOffset: Int
    public var count: Int
}

public struct DailyWritingStat: Sendable, Hashable, Identifiable {
    public var id: Date { day }
    public var day: Date
    public var typedChars: Int

    public init(day: Date, typedChars: Int) {
        self.day = day
        self.typedChars = typedChars
    }
}

/// Per-document mastery progress for the Statistics knowledge-base leaderboard.
public struct DocumentMasteryStat: Sendable, Hashable, Identifiable {
    public var id: RowID { documentID }
    public var documentID: RowID
    public var title: String
    public var totalNodes: Int
    public var totalCards: Int
    /// Familiar + mature (`scheduledDays >= 21`).
    public var masteredCards: Int
    /// Learning / young review (`scheduledDays < 21` and not weak).
    public var learningCards: Int
    /// Stubborn / hard / overdue cards needing attention.
    public var weakCards: Int
    /// Untouched new cards.
    public var newCards: Int

    public var masteryRatio: Double {
        totalCards == 0 ? 0 : Double(masteredCards) / Double(totalCards)
    }
}

/// FSRS memory stability half-life tier bucket.
public struct StabilityBucketStat: Sendable, Hashable, Identifiable {
    public var id: Int
    public var label: String
    public var count: Int
}

/// Study volume & recall accuracy grouped by local hour of day (`0...23`).
public struct HourlyReviewStat: Sendable, Hashable, Identifiable {
    public var id: Int { hour }
    public var hour: Int
    public var count: Int
    public var again: Int
    public var retention: Double { count == 0 ? 0 : Double(count - again) / Double(count) }
}

public struct CollectionStats: Sendable, Hashable {
    public var totalCards = 0
    public var newCards = 0
    public var learningCards = 0
    public var reviewCards = 0
    public var matureCards = 0
    public var familiarCards = 0
    public var starredCards = 0
    public var flaggedCards = 0
    public var suspendedCards = 0
    public var totalReviews = 0
    public var streakDays = 0
    public var longestStreakDays = 0
    public var activeStudyDays = 0
    public var todayReviews = 0
    public var todayRetention: Double = 0
    public var averageRetrievability: Double = 0
    /// Genuine typed/edited character count today (excludes large pasted blocks).
    public var todayTypedChars = 0
    /// Cumulative typed/edited character count across all study days.
    public var totalTypedChars = 0
    public init() {}
}

public struct StatisticsRepository: Sendable {
    public let database: AppDatabase
    public var studyDay: StudyDay
    public init(_ database: AppDatabase, studyDay: StudyDay = StudyDay()) {
        self.database = database
        self.studyDay = studyDay
    }

    /// Accumulates genuinely typed/edited characters for the given study day and document.
    public func recordTypedCharacters(_ count: Int, documentID: RowID = 0, now: Date = .now) throws {
        guard count > 0 else { return }
        let dayStart = studyDay.start(of: now).timeIntervalSince1970
        let ts = now.timeIntervalSince1970
        try database.writer.write { db in
            try db.execute(sql: """
                INSERT INTO writing_stats (day_start, document_id, typed_chars, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT (day_start, document_id) DO UPDATE SET
                    typed_chars = writing_stats.typed_chars + excluded.typed_chars,
                    updated_at  = excluded.updated_at
                """, arguments: [dayStart, documentID, count, ts])
        }
    }

    public func dailyWriting(days: Int = 30, documentID: RowID? = nil, now: Date = .now) throws -> [DailyWritingStat] {
        let firstDay = studyDay.calendar.date(byAdding: .day, value: -(days - 1), to: studyDay.start(of: now)) ?? now
        return try database.reader.read { db in
            var buckets: [Date: Int] = [:]
            for i in 0..<days {
                let d = studyDay.calendar.date(byAdding: .day, value: i, to: firstDay) ?? firstDay
                buckets[d] = 0
            }
            let rows: [Row]
            if let documentID {
                rows = try Row.fetchAll(db, sql: """
                    SELECT day_start, SUM(typed_chars) FROM writing_stats
                    WHERE day_start >= ? AND document_id = ?
                    GROUP BY day_start
                    """, arguments: [firstDay.timeIntervalSince1970, documentID])
            } else {
                rows = try Row.fetchAll(db, sql: """
                    SELECT day_start, SUM(typed_chars) FROM writing_stats
                    WHERE day_start >= ?
                    GROUP BY day_start
                    """, arguments: [firstDay.timeIntervalSince1970])
            }
            for row in rows {
                let day = studyDay.start(of: Date(timeIntervalSince1970: row[0]))
                if buckets[day] != nil {
                    buckets[day, default: 0] += (row[1] as Int?) ?? 0
                }
            }
            return buckets.map { DailyWritingStat(day: $0.key, typedChars: $0.value) }
                .sorted { $0.day < $1.day }
        }
    }

    public func daily(days: Int = 30, documentID: RowID? = nil, now: Date = .now) throws -> [DailyReviewStat] {
        let firstDay = studyDay.calendar.date(byAdding: .day, value: -(days - 1), to: studyDay.start(of: now)) ?? now
        return try database.reader.read { db in
            let docJoin = documentID == nil ? "" : "JOIN flashcards c ON c.id = l.card_id AND c.document_id = \(documentID!)"
            let logs = try Row.fetchAll(db, sql: """
                SELECT l.reviewed_at, l.rating, l.state_before, l.review_duration_ms FROM review_logs l \(docJoin)
                WHERE l.reviewed_at >= ?
                """, arguments: [firstDay.timeIntervalSince1970])
            var buckets: [Date: DailyReviewStat] = [:]
            for i in 0..<days {
                let d = studyDay.calendar.date(byAdding: .day, value: i, to: firstDay) ?? firstDay
                buckets[d] = DailyReviewStat(day: d, count: 0, again: 0, newCards: 0, durationMs: 0)
            }
            for row in logs {
                let at = Date(timeIntervalSince1970: row[0])
                let day = studyDay.start(of: at)
                guard var s = buckets[day] else { continue }
                s.count += 1
                if (row[1] as Int) == 1 { s.again += 1 }
                if (row[2] as String) == "new" { s.newCards += 1 }
                s.durationMs += row[3] as Int
                buckets[day] = s
            }
            return buckets.values.sorted { $0.day < $1.day }
        }
    }

    public func forecast(days: Int = 30, now: Date = .now) throws -> [ForecastStat] {
        try database.reader.read { db in
            let start = studyDay.start(of: now)
            let dues = try Double.fetchAll(db, sql: "SELECT due_at FROM flashcards WHERE is_suspended = 0 AND is_familiar = 0 AND state <> 'new' AND due_at < ?",
                                           arguments: [start.addingTimeInterval(Double(days) * 86_400).timeIntervalSince1970])
            var counts = Array(repeating: 0, count: days)
            for due in dues {
                let offset = max(0, Int((due - start.timeIntervalSince1970) / 86_400))
                if offset < days { counts[offset] += 1 }
            }
            return counts.enumerated().map { ForecastStat(dayOffset: $0, count: $1) }
        }
    }

    /// Per-document mastery leaderboard sorted by weakest / highest card volume first.
    public func documentMasteryLeaderboard(now: Date = .now) throws -> [DocumentMasteryStat] {
        try database.reader.read { db in
            let docs = try Document.order(Column("sort_order"), Column("id")).fetchAll(db)
            let allCards = try Flashcard.fetchAll(db)
            let cardsByDoc = Dictionary(grouping: allCards, by: \.documentID)
            let nodeCountsRows = try Row.fetchAll(db, sql: "SELECT document_id, COUNT(*) FROM outline_nodes GROUP BY document_id")
            var nodeCounts: [RowID: Int] = [:]
            for r in nodeCountsRows {
                nodeCounts[r[0]] = r[1]
            }

            var out: [DocumentMasteryStat] = []
            for doc in docs {
                guard let docID = doc.id else { continue }
                let cards = cardsByDoc[docID] ?? []
                var mastered = 0, learning = 0, weak = 0, fresh = 0
                for c in cards where !c.isSuspended {
                    if c.isFamiliar {
                        mastered += 1
                    } else if c.state == .new {
                        fresh += 1
                    } else if c.lapses >= 2 || c.effectiveGrade == .hard {
                        weak += 1
                    } else if c.state == .review && c.scheduledDays >= 21 {
                        mastered += 1
                    } else {
                        learning += 1
                    }
                }
                let activeTotal = mastered + learning + weak + fresh
                out.append(DocumentMasteryStat(
                    documentID: docID,
                    title: doc.title,
                    totalNodes: nodeCounts[docID] ?? 0,
                    totalCards: activeTotal,
                    masteredCards: mastered,
                    learningCards: learning,
                    weakCards: weak,
                    newCards: fresh
                ))
            }
            return out.sorted {
                if ($0.totalCards > 0) != ($1.totalCards > 0) { return $0.totalCards > 0 }
                if $0.weakCards != $1.weakCards { return $0.weakCards > $1.weakCards }
                return $0.totalCards > $1.totalCards
            }
        }
    }

    /// FSRS memory stability half-life distribution across 6 human-readable tiers.
    public func stabilityDistribution(documentID: RowID? = nil) throws -> [StabilityBucketStat] {
        try database.reader.read { db in
            let cards: [Flashcard]
            if let documentID {
                cards = try Flashcard.filter(Column("document_id") == documentID).fetchAll(db)
            } else {
                cards = try Flashcard.fetchAll(db)
            }
            let labels = ["未学新卡", "< 3天", "3–14天", "15–60天", "60–180天", "> 180天"]
            var counts = Array(repeating: 0, count: labels.count)
            for c in cards where !c.isSuspended {
                if c.isFamiliar || c.stability > 180 {
                    counts[5] += 1
                } else if c.state == .new || c.stability <= 0 {
                    counts[0] += 1
                } else if c.stability < 3 {
                    counts[1] += 1
                } else if c.stability < 15 {
                    counts[2] += 1
                } else if c.stability <= 60 {
                    counts[3] += 1
                } else {
                    counts[4] += 1
                }
            }
            return labels.enumerated().map { StabilityBucketStat(id: $0.offset, label: $0.element, count: counts[$0.offset]) }
        }
    }

    /// 24-hour review volume & accuracy distribution to reveal the user's golden study hours.
    public func hourlyDistribution(days: Int = 90, documentID: RowID? = nil, now: Date = .now) throws -> [HourlyReviewStat] {
        let cutoff = studyDay.calendar.date(byAdding: .day, value: -days, to: now) ?? .distantPast
        return try database.reader.read { db in
            let docJoin = documentID == nil ? "" : "JOIN flashcards c ON c.id = l.card_id AND c.document_id = \(documentID!)"
            let rows = try Row.fetchAll(db, sql: """
                SELECT l.reviewed_at, l.rating FROM review_logs l \(docJoin)
                WHERE l.reviewed_at >= ?
                """, arguments: [cutoff.timeIntervalSince1970])
            var buckets = (0..<24).map { HourlyReviewStat(hour: $0, count: 0, again: 0) }
            for row in rows {
                let date = Date(timeIntervalSince1970: row[0])
                let hour = studyDay.calendar.component(.hour, from: date)
                if (0..<24).contains(hour) {
                    buckets[hour].count += 1
                    if (row[1] as Int) == 1 { buckets[hour].again += 1 }
                }
            }
            return buckets
        }
    }

    public func overview(documentID: RowID? = nil, now: Date = .now, scheduler: FSRSScheduler = FSRSScheduler()) throws -> CollectionStats {
        try database.reader.read { db in
            var s = CollectionStats()
            let cards: [Flashcard]
            if let documentID {
                cards = try Flashcard.filter(Column("document_id") == documentID).fetchAll(db)
            } else {
                cards = try Flashcard.fetchAll(db)
            }
            s.totalCards = cards.count
            var rSum = 0.0, rN = 0
            for c in cards {
                if c.isStarred { s.starredCards += 1 }
                if c.flag != .none { s.flaggedCards += 1 }
                if c.isFamiliar { s.familiarCards += 1; continue }
                if c.isSuspended { s.suspendedCards += 1; continue }
                switch c.state {
                case .new: s.newCards += 1
                case .learning, .relearning: s.learningCards += 1
                case .review:
                    s.reviewCards += 1
                    if c.scheduledDays >= 21 { s.matureCards += 1 }
                }
                if c.state != .new {
                    rSum += scheduler.retrievability(of: c.fsrsCard, at: now); rN += 1
                }
            }
            s.averageRetrievability = rN == 0 ? 0 : rSum / Double(rN)
            s.totalReviews = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM review_logs") ?? 0
            let todayStart = studyDay.start(of: now).timeIntervalSince1970
            let today = try Row.fetchOne(db, sql: "SELECT COUNT(*), SUM(rating = 1) FROM review_logs WHERE reviewed_at >= ?", arguments: [todayStart])
            s.todayReviews = today?[0] ?? 0
            let again: Int = today?[1] ?? 0
            s.todayRetention = s.todayReviews == 0 ? 0 : Double(s.todayReviews - again) / Double(s.todayReviews)

            // Typed/edited characters (today & cumulative, filtered by documentID if selected).
            if let documentID {
                s.todayTypedChars = try Int.fetchOne(db, sql: "SELECT IFNULL(SUM(typed_chars), 0) FROM writing_stats WHERE day_start = ? AND document_id = ?", arguments: [todayStart, documentID]) ?? 0
                s.totalTypedChars = try Int.fetchOne(db, sql: "SELECT IFNULL(SUM(typed_chars), 0) FROM writing_stats WHERE document_id = ?", arguments: [documentID]) ?? 0
            } else {
                s.todayTypedChars = try Int.fetchOne(db, sql: "SELECT IFNULL(SUM(typed_chars), 0) FROM writing_stats WHERE day_start = ?", arguments: [todayStart]) ?? 0
                s.totalTypedChars = try Int.fetchOne(db, sql: "SELECT IFNULL(SUM(typed_chars), 0) FROM writing_stats") ?? 0
            }

            // Active days, current streak, and longest historical streak across reviews + writing days.
            let reviewTimes = try Double.fetchAll(db, sql: "SELECT reviewed_at FROM review_logs ORDER BY reviewed_at DESC")
            let writeTimes = try Double.fetchAll(db, sql: "SELECT day_start FROM writing_stats WHERE typed_chars > 0")
            var activeDays = Set(reviewTimes.map { studyDay.start(of: Date(timeIntervalSince1970: $0)) })
            for wt in writeTimes {
                activeDays.insert(studyDay.start(of: Date(timeIntervalSince1970: wt)))
            }
            s.activeStudyDays = activeDays.count

            let reviewDays = Set(reviewTimes.map { studyDay.start(of: Date(timeIntervalSince1970: $0)) })
            var cursor = studyDay.start(of: now)
            if !reviewDays.contains(cursor) { cursor = studyDay.calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor }
            while reviewDays.contains(cursor) {
                s.streakDays += 1
                cursor = studyDay.calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
            }

            let sortedDays = activeDays.sorted()
            var bestRun = 0, curRun = 0
            var prevDay: Date?
            for d in sortedDays {
                if let prevDay,
                   let nextExpected = studyDay.calendar.date(byAdding: .day, value: 1, to: prevDay),
                   abs(nextExpected.timeIntervalSince(d)) < 3600 * 6 {
                    curRun += 1
                } else {
                    curRun = 1
                }
                bestRun = max(bestRun, curRun)
                prevDay = d
            }
            s.longestStreakDays = max(bestRun, s.streakDays)
            return s
        }
    }
}

// MARK: - Observation

extension AppDatabase {
    /// Async stream of a value re-fetched whenever the tables it reads change.
    /// Lets the UI layer observe the database without importing GRDB.
    public func observe<T: Sendable>(_ fetch: @escaping @Sendable (Database) throws -> T) -> AsyncThrowingStream<T, any Error> {
        let observation = ValueObservation.tracking(fetch)
        let reader = self.reader
        return AsyncThrowingStream { continuation in
            let cancellable = observation.start(
                in: reader,
                scheduling: .async(onQueue: .main),
                onError: { continuation.finish(throwing: $0) },
                onChange: { continuation.yield($0) }
            )
            continuation.onTermination = { _ in cancellable.cancel() }
        }
    }
}
