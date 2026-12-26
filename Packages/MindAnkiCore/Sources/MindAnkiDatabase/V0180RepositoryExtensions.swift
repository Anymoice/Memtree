import Foundation
import GRDB
import MindAnkiFSRS
import MindAnkiModels
import MindAnkiSync

// MARK: - Cross-Document Bidirectional Wiki-Links (`v0.18.0`)

public struct WikiLinkCandidate: Sendable, Hashable, Identifiable {
    public var id: RowID { nodeID }
    public var nodeID: RowID
    public var documentID: RowID
    public var documentTitle: String
    public var nodeTitle: String

    public init(nodeID: RowID, documentID: RowID, documentTitle: String, nodeTitle: String) {
        self.nodeID = nodeID
        self.documentID = documentID
        self.documentTitle = documentTitle
        self.nodeTitle = nodeTitle
    }
}

public struct BacklinkReference: Sendable, Hashable, Identifiable {
    public var id: RowID { sourceNodeID }
    public var sourceNodeID: RowID
    public var sourceDocumentID: RowID
    public var sourceDocumentTitle: String
    public var snippet: String

    public init(
        sourceNodeID: RowID,
        sourceDocumentID: RowID,
        sourceDocumentTitle: String,
        snippet: String
    ) {
        self.sourceNodeID = sourceNodeID
        self.sourceDocumentID = sourceDocumentID
        self.sourceDocumentTitle = sourceDocumentTitle
        self.snippet = snippet
    }
}

extension OutlineRepository {

    /// Searches active (non-trashed) mind map nodes across all documents for `[[...]]` autocomplete.
    public func searchNodesForWikiLink(
        query: String,
        excludeNodeID: RowID? = nil,
        limit: Int = 20
    ) throws -> [WikiLinkCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return try database.reader.read { db in
            let rows: [Row]
            if trimmed.isEmpty {
                rows = try Row.fetchAll(db, sql: """
                    SELECT n.id AS node_id, n.document_id, d.title AS doc_title, n.content
                    FROM outline_nodes n
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL
                      AND length(trim(n.content)) > 0
                      AND (? IS NULL OR n.id != ?)
                    ORDER BY n.updated_at DESC
                    LIMIT ?
                    """, arguments: [excludeNodeID, excludeNodeID, limit])
            } else {
                let pattern = "%\(trimmed)%"
                rows = try Row.fetchAll(db, sql: """
                    SELECT n.id AS node_id, n.document_id, d.title AS doc_title, n.content
                    FROM outline_nodes n
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL
                      AND (n.content LIKE ? OR d.title LIKE ?)
                      AND (? IS NULL OR n.id != ?)
                    ORDER BY
                      CASE WHEN n.content LIKE ? THEN 0 ELSE 1 END,
                      n.updated_at DESC
                    LIMIT ?
                    """, arguments: [pattern, pattern, excludeNodeID, excludeNodeID, "\(trimmed)%", limit])
            }
            return rows.map { row in
                let rawContent: String = row["content"] ?? ""
                return WikiLinkCandidate(
                    nodeID: row["node_id"],
                    documentID: row["document_id"],
                    documentTitle: row["doc_title"] ?? "未命名文档",
                    nodeTitle: InlineRichText.plainDisplayText(rawContent)
                )
            }
        }
    }

    /// Returns all active nodes across all documents that contain a `[[...|targetNodeID]]` link to `targetNodeID`.
    public func backlinks(toNodeID targetNodeID: RowID) throws -> [BacklinkReference] {
        let tokenPattern = "%|\(targetNodeID)]]%"
        return try database.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT n.id AS node_id, n.document_id, d.title AS doc_title, n.content, n.note
                FROM outline_nodes n
                JOIN documents d ON d.id = n.document_id
                WHERE d.deleted_at IS NULL
                  AND n.id != ?
                  AND (n.content LIKE ? OR n.note LIKE ?)
                ORDER BY n.updated_at DESC
                LIMIT 60
                """, arguments: [targetNodeID, tokenPattern, tokenPattern])
            return rows.map { row in
                let content: String = row["content"] ?? ""
                let note: String = row["note"] ?? ""
                let display = InlineRichText.plainDisplayText(content.isEmpty ? note : content)
                return BacklinkReference(
                    sourceNodeID: row["node_id"],
                    sourceDocumentID: row["document_id"],
                    sourceDocumentTitle: row["doc_title"] ?? "未命名文档",
                    snippet: String(display.prefix(80))
                )
            }
        }
    }

    /// Resolves the document owning `nodeID` (ignoring soft-deleted documents).
    public func nodeLocation(nodeID: RowID) throws -> (documentID: RowID, documentTitle: String)? {
        try database.reader.read { db -> (documentID: RowID, documentTitle: String)? in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT n.document_id, d.title AS doc_title
                FROM outline_nodes n
                JOIN documents d ON d.id = n.document_id
                WHERE n.id = ? AND d.deleted_at IS NULL
                """, arguments: [nodeID]) else {
                return nil
            }
            return (row["document_id"], row["doc_title"] ?? "未命名文档")
        }
    }

    // MARK: - Box-Select Batch Operations (`v0.18.0`)

    public func batchSetStyle(
        nodeIDs: [RowID],
        textColor: NodeColor? = nil,
        highlightColor: NodeColor? = nil,
        addMarker: NodeMarker? = nil,
        now: Date = .now
    ) throws {
        guard !nodeIDs.isEmpty else { return }
        try database.writer.write { db in
            for id in nodeIDs {
                guard var node = try OutlineNode.fetchOne(db, key: id) else { continue }
                if let textColor { node.textColor = textColor }
                if let highlightColor { node.highlight = highlightColor }
                if let addMarker {
                    var list = node.markerList
                    if !list.contains(addMarker) {
                        list.append(addMarker)
                        node.markerList = list
                    }
                }
                node.updatedAt = now
                try node.update(db)
            }
        }
    }

    public func batchMoveNodes(
        nodeIDs: [RowID],
        toParentID targetParentID: RowID?,
        now: Date = .now
    ) throws {
        let unique = Set(nodeIDs)
        guard !unique.isEmpty else { return }
        // Filter out nodes whose ancestor is also in `unique` to avoid redundant/broken moves.
        let allDocNodes: [OutlineNode] = try database.reader.read { db in
            guard let first = try OutlineNode.fetchOne(db, key: nodeIDs[0]) else { return [] }
            return try Self.nodes(db, documentID: first.documentID)
        }
        let byID = Dictionary(uniqueKeysWithValues: allDocNodes.compactMap { n in n.id.map { ($0, n) } })
        func hasSelectedAncestor(_ id: RowID) -> Bool {
            var cur = byID[id]?.parentID
            while let p = cur {
                if unique.contains(p) { return true }
                cur = byID[p]?.parentID
            }
            return false
        }
        let topLevelSelected = nodeIDs.filter { !hasSelectedAncestor($0) }
        for id in topLevelSelected {
            if let targetParentID, id == targetParentID { continue }
            try? move(id, to: .lastChild(of: targetParentID), now: now)
        }
    }
}

// MARK: - Review Analytics, Audio Review & Load Balancer Queries (`v0.19.0`)

public enum ReviewAnalyticsSupport {
    public struct RatingLogSummary: Sendable {
        public var total: Int
        public var passed: Int
        public var easy: Int
        public var hard: Int
    }

    public static func recentRatingSummary(database: AppDatabase, limit: Int = 2000) throws -> RatingLogSummary {
        try database.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT rating FROM review_logs ORDER BY reviewed_at DESC LIMIT ?
                """, arguments: [limit])
            var passed = 0
            var easy = 0
            var hard = 0
            for r in rows {
                let rating: Int = r["rating"] ?? 3
                if rating >= 2 { passed += 1 }
                if rating == 4 { easy += 1 }
                if rating <= 2 { hard += 1 }
            }
            return RatingLogSummary(total: rows.count, passed: passed, easy: easy, hard: hard)
        }
    }

    public static func audioReviewCards(database: AppDatabase, limit: Int = 60) throws -> [(prompt: String, answer: String)] {
        try audioReviewItems(database: database, limit: limit).map { ($0.prompt, $0.answer) }
    }

    /// Rich structured card payload for hands-free audio review (prompt + mnemonic + full branch/note answer).
    public struct AudioReviewCardItem: Sendable, Hashable, Identifiable {
        public var id: RowID { cardID }
        public var cardID: RowID
        public var nodeID: RowID
        public var documentID: RowID
        public var documentTitle: String
        public var prompt: String
        public var mnemonic: String
        public var answer: String
        public var isStarred: Bool

        public init(
            cardID: RowID,
            nodeID: RowID,
            documentID: RowID,
            documentTitle: String,
            prompt: String,
            mnemonic: String,
            answer: String,
            isStarred: Bool
        ) {
            self.cardID = cardID
            self.nodeID = nodeID
            self.documentID = documentID
            self.documentTitle = documentTitle
            self.prompt = prompt
            self.mnemonic = mnemonic
            self.answer = answer
            self.isStarred = isStarred
        }
    }

    public enum AudioReviewFilter: Sendable, Hashable {
        case dueFirst
        case examRisk(daysUntilExam: Int, threshold: Double)
        case starred
        case document(RowID)
        case folder(RowID)
    }

    public static func audioReviewItems(
        database: AppDatabase,
        filter: AudioReviewFilter = .dueFirst,
        limit: Int = 80,
        now: Date = .now
    ) throws -> [AudioReviewCardItem] {
        let cards: [Flashcard]
        switch filter {
        case .dueFirst:
            cards = try database.reader.read { db in
                try Flashcard.fetchAll(db, sql: """
                    SELECT c.* FROM flashcards c
                    JOIN documents d ON d.id = c.document_id
                    WHERE d.deleted_at IS NULL AND c.is_suspended = 0 AND c.is_familiar = 0
                    ORDER BY c.due_at ASC, c.id ASC
                    LIMIT ?
                    """, arguments: [max(1, limit)])
            }
        case .examRisk(let days, let threshold):
            let riskItems = try examRiskCards(
                database: database,
                daysUntilExam: days,
                maxRetrievability: threshold,
                includeNewCards: true,
                limit: limit,
                now: now
            )
            cards = riskItems.map(\.card)
        case .starred:
            cards = try ReviewRepository(database).queue(.starred, now: now).prefix(limit).map { $0 }
        case .document(let docID):
            cards = try ReviewRepository(database).queue(.document(docID), now: now).prefix(limit).map { $0 }
        case .folder(let folderID):
            cards = try ReviewRepository(database).queue(.folder(folderID), now: now).prefix(limit).map { $0 }
        }
        return try buildAudioItems(database: database, cards: cards)
    }

    private static func buildAudioItems(database: AppDatabase, cards: [Flashcard]) throws -> [AudioReviewCardItem] {
        guard !cards.isEmpty else { return [] }
        return try database.reader.read { db in
            var trees: [RowID: OutlineTree] = [:]
            var docTitles: [RowID: String] = [:]
            var result: [AudioReviewCardItem] = []
            result.reserveCapacity(cards.count)

            for card in cards {
                guard let cardID = card.id else { continue }
                let docID = card.documentID
                let title: String
                if let cached = docTitles[docID] {
                    title = cached
                } else {
                    let fetched = try String.fetchOne(db, sql: "SELECT title FROM documents WHERE id = ?", arguments: [docID]) ?? ""
                    docTitles[docID] = fetched
                    title = fetched
                }
                let tree: OutlineTree
                if let cached = trees[docID] {
                    tree = cached
                } else {
                    let built = OutlineTree(nodes: try OutlineRepository.nodes(db, documentID: docID))
                    trees[docID] = built
                    tree = built
                }
                guard let proj = CardProjection(card: card, tree: tree) else { continue }
                let rawNote = proj.note ?? ""
                let (cleanNote, mnemonic) = splitNoteAndMnemonic(rawNote)
                let promptText: String
                let answerText: String
                if let payload = proj.standalonePayload {
                    promptText = InlineRichText.plainDisplayText(payload.prompt)
                    if payload.kind == .multipleChoice {
                        let correct = payload.options.enumerated()
                            .filter(\.element.isCorrect)
                            .map { "\(StandaloneCardPayload.optionLetter($0.offset)). \($0.element.text)" }
                            .joined(separator: "；")
                        answerText = correct.isEmpty ? payload.answer : correct
                    } else {
                        answerText = InlineRichText.plainDisplayText(payload.answer)
                    }
                } else {
                    switch proj.cardType {
                    case .cloze:
                        promptText = InlineRichText.plainDisplayText(ClozeRenderer.plainText(proj.source, activeIndex: proj.clozeIndex, side: .front))
                        let revealed = InlineRichText.plainDisplayText(ClozeRenderer.plainText(proj.source, activeIndex: proj.clozeIndex, side: .back))
                        answerText = cleanNote.isEmpty ? revealed : "\(revealed)。\(cleanNote)"
                    case .qaNote:
                        promptText = InlineRichText.plainDisplayText(ClozeRenderer.plainText(proj.source))
                        let branchJoined = proj.branch.map { item -> String in
                            let t = InlineRichText.plainDisplayText(item.text)
                            let n = item.note.map { InlineRichText.plainDisplayText($0) } ?? ""
                            return n.isEmpty ? t : "\(t)：\(n)"
                        }.joined(separator: "；")
                        answerText = [cleanNote, branchJoined].filter { !$0.isEmpty }.joined(separator: "。")
                    case .qaChildren:
                        promptText = InlineRichText.plainDisplayText(ClozeRenderer.plainText(proj.source))
                        let branchJoined = proj.branch.map { item -> String in
                            let t = InlineRichText.plainDisplayText(item.text)
                            let n = item.note.map { InlineRichText.plainDisplayText($0) } ?? ""
                            return n.isEmpty ? t : "\(t)：\(n)"
                        }.joined(separator: "；")
                        answerText = [cleanNote, branchJoined].filter { !$0.isEmpty }.joined(separator: "。")
                    }
                }
                let cleanPrompt = MathAndMediaFormatter.stripImageMarkdown(promptText).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanAnswer = MathAndMediaFormatter.stripImageMarkdown(answerText).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanPrompt.isEmpty || !cleanAnswer.isEmpty else { continue }
                result.append(AudioReviewCardItem(
                    cardID: cardID,
                    nodeID: card.nodeID,
                    documentID: docID,
                    documentTitle: title,
                    prompt: cleanPrompt,
                    mnemonic: mnemonic,
                    answer: cleanAnswer,
                    isStarred: card.isStarred
                ))
            }
            return result
        }
    }

    private static func splitNoteAndMnemonic(_ raw: String) -> (body: String, mnemonic: String) {
        let marker = "【助记】"
        guard raw.contains(marker) else {
            return (InlineRichText.plainDisplayText(raw).trimmingCharacters(in: .whitespacesAndNewlines), "")
        }
        var bodyLines: [String] = []
        var mnemonicParts: [String] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            if let range = rawLine.range(of: marker) {
                let before = InlineRichText.plainDisplayText(String(rawLine[..<range.lowerBound])).trimmingCharacters(in: .whitespacesAndNewlines)
                let after = InlineRichText.plainDisplayText(String(rawLine[range.upperBound...])).trimmingCharacters(in: .whitespacesAndNewlines)
                if !before.isEmpty { bodyLines.append(before) }
                if !after.isEmpty { mnemonicParts.append(after) }
            } else {
                let cleaned = InlineRichText.plainDisplayText(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { bodyLines.append(cleaned) }
            }
        }
        return (bodyLines.joined(separator: "\n"), mnemonicParts.joined(separator: "；"))
    }

    // MARK: - Exam-Day Forgetting-Risk Priority Engine (`v0.29.0`)

    public struct ExamRiskCardItem: Sendable, Hashable, Identifiable {
        public var id: RowID { cardID }
        public var cardID: RowID
        public var card: Flashcard
        public var documentTitle: String
        public var prompt: String
        /// Predicted recall probability R(examDate) in `[0, 1]` on the target exam day (0 = unlearned new card).
        public var examRetrievability: Double
        /// Current recall probability R(now) in `[0, 1]`.
        public var currentRetrievability: Double
    }

    /// Evaluates every active card's predicted FSRS-5 retrievability `R(examDate)` on the target exam day
    /// (`now + daysUntilExam`), returning cards whose predicted recall probability falls at or below
    /// `maxRetrievability`, ordered from highest forgetting risk (lowest `R(examDate)`) to lowest.
    public static func examRiskCards(
        database: AppDatabase,
        daysUntilExam: Int,
        maxRetrievability: Double = 0.85,
        includeNewCards: Bool = true,
        documentID: RowID? = nil,
        folderID: RowID? = nil,
        parameters: FSRSParameters = .default,
        limit: Int = 120,
        now: Date = .now
    ) throws -> [ExamRiskCardItem] {
        let safeDays = max(1, min(daysUntilExam, 730))
        let examDate = now.addingTimeInterval(Double(safeDays) * 86_400)
        let threshold = min(max(maxRetrievability, 0.10), 0.99)
        let scheduler = FSRSScheduler(parameters: parameters)

        return try database.reader.read { db in
            let docIDsFilter: [RowID]?
            if let folderID {
                docIDsFilter = try OutlineRepository.recursiveDocumentIDs(db, inFolder: folderID)
            } else if let documentID {
                docIDsFilter = [documentID]
            } else {
                docIDsFilter = nil
            }

            let sql: String
            var args: [any DatabaseValueConvertible] = []
            if let docIDsFilter {
                guard !docIDsFilter.isEmpty else { return [] }
                let placeholders = Array(repeating: "?", count: docIDsFilter.count).joined(separator: ",")
                sql = """
                    SELECT c.*, d.title AS doc_title, n.content AS node_content
                    FROM flashcards c
                    JOIN documents d ON d.id = c.document_id
                    JOIN outline_nodes n ON n.id = c.node_id
                    WHERE d.deleted_at IS NULL AND c.is_suspended = 0 AND c.is_familiar = 0
                      AND c.document_id IN (\(placeholders))
                    """
                args.append(contentsOf: docIDsFilter)
            } else {
                sql = """
                    SELECT c.*, d.title AS doc_title, n.content AS node_content
                    FROM flashcards c
                    JOIN documents d ON d.id = c.document_id
                    JOIN outline_nodes n ON n.id = c.node_id
                    WHERE d.deleted_at IS NULL AND c.is_suspended = 0 AND c.is_familiar = 0
                    """
            }

            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            var scored: [ExamRiskCardItem] = []
            scored.reserveCapacity(rows.count)

            for row in rows {
                let card = try Flashcard(row: row)
                guard let cid = card.id else { continue }
                if card.state == .new && !includeNewCards { continue }

                let rNow: Double
                let rExam: Double
                if card.state == .new {
                    rNow = 0
                    rExam = 0
                } else {
                    rNow = scheduler.retrievability(of: card.fsrsCard, at: now)
                    rExam = scheduler.retrievability(of: card.fsrsCard, at: examDate)
                }

                guard rExam <= threshold else { continue }
                let title: String = row["doc_title"] ?? ""
                let content: String = row["node_content"] ?? ""
                let prompt = MathAndMediaFormatter.stripImageMarkdown(
                    InlineRichText.plainDisplayText(ClozeRenderer.plainText(content))
                ).trimmingCharacters(in: .whitespacesAndNewlines)

                scored.append(ExamRiskCardItem(
                    cardID: cid,
                    card: card,
                    documentTitle: title,
                    prompt: prompt,
                    examRetrievability: rExam,
                    currentRetrievability: rNow
                ))
            }

            // Highest forgetting risk first: already-studied cards about to drop below threshold first,
            // then unlearned new cards, tie-broken by lapses (descending) and due date (ascending).
            scored.sort { a, b in
                let aNew = a.card.state == .new
                let bNew = b.card.state == .new
                if aNew != bNew { return !aNew }
                if abs(a.examRetrievability - b.examRetrievability) > 0.0005 {
                    return a.examRetrievability < b.examRetrievability
                }
                if a.card.lapses != b.card.lapses {
                    return a.card.lapses > b.card.lapses
                }
                return a.card.dueAt < b.card.dueAt
            }

            return Array(scored.prefix(max(1, limit)))
        }
    }

    public static func dueDatesNext30Days(database: AppDatabase, startOfToday: Date) throws -> [Date] {
        try database.reader.read { db in
            let startEpoch = startOfToday.timeIntervalSince1970
            let endEpoch = startOfToday.addingTimeInterval(30 * 86_400).timeIntervalSince1970
            let epochs = try Double.fetchAll(db, sql: """
                SELECT due_at FROM flashcards
                WHERE is_suspended = 0 AND is_familiar = 0 AND state = 'review' AND due_at >= ? AND due_at < ?
                """, arguments: [startEpoch, endEpoch])
            return epochs.map { Date(timeIntervalSince1970: $0) }
        }
    }

    public static func balancePeakReviewDays(database: AppDatabase, dailyCounts: [Int], startOfToday: Date) throws -> Int {
        let avg = max(8, dailyCounts.reduce(0, +) / max(1, dailyCounts.count))
        let threshold = Int(Double(avg) * 1.45)
        var shifted = 0
        try database.writer.write { db in
            for day in 1..<min(28, dailyCounts.count) {
                guard dailyCounts[day] > threshold else { continue }
                let excess = dailyCounts[day] - avg
                let dayStart = startOfToday.addingTimeInterval(Double(day) * 86_400)
                let dayEnd = dayStart.addingTimeInterval(86_400)
                let ids = try RowID.fetchAll(db, sql: """
                    SELECT id FROM flashcards
                    WHERE is_suspended = 0 AND is_familiar = 0 AND state = 'review' AND due_at >= ? AND due_at < ?
                    LIMIT ?
                    """, arguments: [dayStart.timeIntervalSince1970, dayEnd.timeIntervalSince1970, max(1, excess / 2)])
                for (i, cid) in ids.enumerated() {
                    let deltaDays: Double = (i % 2 == 0) ? 1 : -1
                    let newDue = dayStart.addingTimeInterval(deltaDays * 86_400 + 3600 * 9)
                    try db.execute(sql: "UPDATE flashcards SET due_at = ?, updated_at = ? WHERE id = ?", arguments: [newDue.timeIntervalSince1970, Date.now.timeIntervalSince1970, cid])
                    shifted += 1
                }
            }
        }
        return shifted
    }

    // MARK: - Filtered / Cram Study & Leech Deck Builder (`v0.21.0`)

    public struct FilteredStudyQuery: Sendable, Hashable {
        public var leechesOnly: Bool = false
        public var starredOnly: Bool = false
        public var flagFilter: CardFlag? = nil
        public var weakOnly: Bool = false
        public var tagKeyword: String = ""
        public var limit: Int = 50

        public init(
            leechesOnly: Bool = false,
            starredOnly: Bool = false,
            flagFilter: CardFlag? = nil,
            weakOnly: Bool = false,
            tagKeyword: String = "",
            limit: Int = 50
        ) {
            self.leechesOnly = leechesOnly
            self.starredOnly = starredOnly
            self.flagFilter = flagFilter
            self.weakOnly = weakOnly
            self.tagKeyword = tagKeyword
            self.limit = limit
        }
    }

    public struct CramCardItem: Sendable, Hashable, Identifiable {
        public var id: RowID { cardID }
        public var cardID: RowID
        public var nodeID: RowID
        public var documentTitle: String
        public var prompt: String
        public var answer: String
        public var lapses: Int
        public var isStarred: Bool
        public var flag: CardFlag
    }

    /// Queries cards matching multi-dimensional cram criteria (leeches, stars, flags, weak stability, hashtags).
    public static func filteredCramCards(database: AppDatabase, query: FilteredStudyQuery) throws -> [CramCardItem] {
        try database.reader.read { db in
            var clauses = ["c.is_suspended = 0", "c.is_familiar = 0", "d.deleted_at IS NULL"]
            var args: [any DatabaseValueConvertible] = []
            if query.leechesOnly {
                clauses.append("c.lapses >= 2")
            }
            if query.starredOnly {
                clauses.append("c.is_starred = 1")
            }
            if let flag = query.flagFilter, flag != .none {
                clauses.append("c.flag = ?")
                args.append(flag.rawValue)
            }
            if query.weakOnly {
                clauses.append("(c.lapses >= 1 OR c.stability < 3.0)")
            }
            let tagTrim = query.tagKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tagTrim.isEmpty {
                let pat = "%\(tagTrim)%"
                clauses.append("(n.content LIKE ? OR n.note LIKE ?)")
                args.append(pat)
                args.append(pat)
            }
            let whereSQL = clauses.joined(separator: " AND ")
            args.append(max(1, min(query.limit, 200)))

            let rows = try Row.fetchAll(db, sql: """
                SELECT c.id AS card_id, c.node_id, d.title AS doc_title,
                       n.content, n.note, c.lapses, c.is_starred, c.flag
                FROM flashcards c
                JOIN outline_nodes n ON n.id = c.node_id
                JOIN documents d ON d.id = n.document_id
                WHERE \(whereSQL)
                ORDER BY c.lapses DESC, c.stability ASC, c.due_at ASC
                LIMIT ?
                """, arguments: StatementArguments(args))

            return rows.map { row in
                let rawFront: String = row["content"] ?? ""
                let rawBack: String = row["note"] ?? ""
                let flagRaw: Int = row["flag"] ?? 0
                return CramCardItem(
                    cardID: row["card_id"],
                    nodeID: row["node_id"],
                    documentTitle: row["doc_title"] ?? "",
                    prompt: InlineRichText.plainDisplayText(rawFront),
                    answer: InlineRichText.plainDisplayText(rawBack),
                    lapses: row["lapses"] ?? 0,
                    isStarred: (row["is_starred"] as Int? ?? 0) != 0,
                    flag: CardFlag(rawValue: flagRaw) ?? .none
                )
            }
        }
    }

    /// Returns the first active flashcard ID attached to a mind map node (for inline recall-mask grading).
    public static func primaryCardID(database: AppDatabase, forNodeID nodeID: RowID) throws -> RowID? {
        try database.reader.read { db in
            try RowID.fetchOne(db, sql: """
                SELECT id FROM flashcards WHERE node_id = ? AND is_suspended = 0 ORDER BY id ASC LIMIT 1
                """, arguments: [nodeID])
        }
    }

    // MARK: - Study Calendar Heatmap & Mastery Breakdown (`v0.22.0`)

    public struct StudyHeatmapDay: Sendable, Hashable, Identifiable {
        public var id: String { dayKey }
        public var dayKey: String
        public var date: Date
        public var count: Int

        public init(dayKey: String, date: Date, count: Int) {
            self.dayKey = dayKey
            self.date = date
            self.count = count
        }
    }

    public struct MasteryBreakdown: Sendable, Hashable {
        public var newCards: Int = 0
        public var learning: Int = 0
        public var weak: Int = 0
        public var mastered: Int = 0
        public var leeches: Int = 0
        public var total: Int { newCards + learning + weak + mastered + leeches }

        public init(
            newCards: Int = 0,
            learning: Int = 0,
            weak: Int = 0,
            mastered: Int = 0,
            leeches: Int = 0
        ) {
            self.newCards = newCards
            self.learning = learning
            self.weak = weak
            self.mastered = mastered
            self.leeches = leeches
        }
    }

    /// Computes daily review counts over the trailing `days` calendar days (default 84 days = 12 weeks).
    public static func studyHeatmap(
        database: AppDatabase,
        days: Int = 84,
        endDate: Date = .now,
        calendar: Calendar = .current
    ) throws -> [StudyHeatmapDay] {
        let clampedDays = max(7, min(days, 365))
        let endDayStart = calendar.startOfDay(for: endDate)
        let startDay = calendar.date(byAdding: .day, value: -(clampedDays - 1), to: endDayStart) ?? endDayStart

        let timestamps: [Date] = try database.reader.read { db in
            let epochs = try Double.fetchAll(db, sql: """
                SELECT reviewed_at FROM review_logs WHERE reviewed_at >= ? ORDER BY reviewed_at ASC
                """, arguments: [startDay.timeIntervalSince1970])
            return epochs.map { Date(timeIntervalSince1970: $0) }
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        var buckets: [String: Int] = [:]
        for ts in timestamps {
            let key = formatter.string(from: ts)
            buckets[key, default: 0] += 1
        }

        var result: [StudyHeatmapDay] = []
        result.reserveCapacity(clampedDays)
        for offset in 0..<clampedDays {
            let d = calendar.date(byAdding: .day, value: offset, to: startDay) ?? startDay
            let key = formatter.string(from: d)
            result.append(StudyHeatmapDay(dayKey: key, date: d, count: buckets[key] ?? 0))
        }
        return result
    }

    /// Computes a 5-bucket mastery breakdown across all active (non-suspended, non-deleted) flashcards.
    public static func masteryBreakdown(database: AppDatabase) throws -> MasteryBreakdown {
        try database.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT c.state, c.is_familiar, c.lapses, c.stability
                FROM flashcards c
                JOIN documents d ON d.id = c.document_id
                WHERE c.is_suspended = 0 AND d.deleted_at IS NULL
                """)
            var out = MasteryBreakdown()
            for r in rows {
                let state: String = r["state"] ?? "new"
                let familiar: Bool = (r["is_familiar"] as Int? ?? 0) != 0
                let lapses: Int = r["lapses"] ?? 0
                let stability: Double = r["stability"] ?? 0
                if familiar || (state == "review" && stability >= 14.0 && lapses < 2) {
                    out.mastered += 1
                } else if lapses >= 2 {
                    out.leeches += 1
                } else if state == "new" {
                    out.newCards += 1
                } else if state == "learning" || state == "relearning" {
                    out.learning += 1
                } else if stability < 7.0 {
                    out.weak += 1
                } else {
                    out.mastered += 1
                }
            }
            return out
        }
    }
}


