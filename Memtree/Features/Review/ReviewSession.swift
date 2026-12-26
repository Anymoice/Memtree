import Foundation
import MindAnkiCore
import Observation

/// One review run. Cards are projections of outline nodes, so the session
/// re-reads the live outline for every card (edits made mid-session show up
/// immediately, and editing in the session writes straight to the outline).
@MainActor
@Observable
final class ReviewSession: Identifiable {
    let id = UUID()
    let scope: ReviewScope
    /// `false` = cram / preview: ratings don't touch FSRS scheduling.
    let updatesSchedule: Bool

    private(set) var queue: [RowID]
    private(set) var position = 0
    private(set) var card: Flashcard?
    private(set) var projection: CardProjection?
    private(set) var tree: OutlineTree?
    private(set) var preview: FSRSPreview?
    private(set) var revealed = false
    /// Number of branch sub-items currently unveiled when reviewing a `.qaChildren` branch card.
    private(set) var revealedBranchCount = 0
    /// Multi-item list overlap mode ("列表顺序遮罩"): keeps the preceding item as a cue,
    /// masks the active item at `overlapFocusIndex`, and hides subsequent items until reached.
    var isListOverlapMode = false
    private(set) var overlapFocusIndex = 0
    private(set) var overlapItemRevealed = false
    private(set) var reviewedCount = 0
    private(set) var hardCount = 0
    private(set) var familiarMarkedCount = 0
    private(set) var buriedSiblingsCount = 0
    private(set) var finished = false
    /// Incremented on each grade — drives haptics.
    private(set) var gradeTick = 0
    private(set) var lastGrade: CardGrade?

    var showContext = false
    var isEditing = false
    /// Optional type-in / voice recall check mode ("默写与口述校验").
    var isScratchpadEnabled = false
    var scratchpadInput = ""

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private var trees: [RowID: OutlineTree] = [:]
    @ObservationIgnored private var shownAt = Date()
    @ObservationIgnored private var undoStack: [UndoEntry] = []

    private struct UndoEntry {
        var undo: ReviewUndo?
        var queue: [RowID]
        var position: Int
        var reviewedCount: Int
        var hardCount: Int
        var familiarMarkedCount: Int
        var buriedSiblingsCount: Int
        var wasRevealed: Bool
        var revealedBranchCount: Int
        var overlapFocusIndex: Int
        var overlapItemRevealed: Bool
    }

    init(app: AppModel, database: AppDatabase, scope: ReviewScope, cards: [Flashcard], updatesSchedule: Bool) {
        self.app = app
        self.database = database
        self.scope = scope
        self.updatesSchedule = updatesSchedule
        self.isListOverlapMode = app.preferences.listOverlapMode
        self.queue = cards.compactMap(\.id)
        loadCurrent()
    }

    // MARK: Derived

    var total: Int { queue.count }
    var remaining: Int { max(queue.count - position, 0) }
    var progress: Double { queue.isEmpty ? 1 : Double(position) / Double(queue.count) }
    var canUndo: Bool { !undoStack.isEmpty }
    var totalBranchItems: Int { projection?.branch.count ?? 0 }

    var canUseListOverlap: Bool {
        projection?.cardType == .qaChildren && totalBranchItems >= 2
    }

    var isOverlapActiveForCurrentCard: Bool {
        isListOverlapMode && canUseListOverlap
    }

    var hasMoreBranchItemsToReveal: Bool {
        guard revealed, projection?.cardType == .qaChildren, totalBranchItems > 0 else { return false }
        if isOverlapActiveForCurrentCard {
            return overlapFocusIndex < totalBranchItems - 1 || !overlapItemRevealed
        }
        return revealedBranchCount < totalBranchItems
    }

    /// Predicted exam-day recall probability string when running an `.examRisk` sprint session.
    var currentCardExamRiskText: String? {
        guard case .examRisk(let days, _, _, _) = scope, let card else { return nil }
        if card.state == .new {
            return "未学新卡 · 距离考试 \(days) 天"
        }
        let examDate = Date.now.addingTimeInterval(Double(max(1, days)) * 86_400)
        let r = app.scheduler.retrievability(of: card.fsrsCard, at: examDate)
        let pct = Int((r * 100).rounded())
        return "考日预计记忆率 \(pct)%（\(days)天后）"
    }

    var isCurrentDocumentCardDeck: Bool {
        card.flatMap { app.document($0.documentID)?.isCardDeck } ?? false
    }

    var title: String {
        switch scope {
        case .daily(let doc): doc.flatMap { app.document($0)?.title } ?? "今日复习"
        case .dailyFolder(let fid): app.folder(fid)?.name ?? "群组今日复习"
        case .document(let doc): app.document(doc)?.title ?? "文档复习"
        case .folder(let fid): app.folder(fid)?.name ?? "群组专项"
        case .subtree: "分支专项"
        case .tag(let t): "#" + t.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        case .mistakes: "顽固难点专项"
        case .starred: "收藏卡片"
        case .flagged(let flag):
            if let flag, flag != .none { "\(app.preferences.flagName(flag))旗标" } else { "旗标卡片" }
        case .grade(let g): "\(g.title)卡片"
        case .custom: "批量所选卡片"
        case .examRisk(let days, _, _, _): "考前预警 · \(days)天"
        }
    }

    /// Plain expected answer string for character-level LCS recall comparison ("默写校验").
    var expectedAnswerPlainText: String {
        guard let p = projection else { return "" }
        if let payload = p.standalonePayload {
            switch payload.kind {
            case .qa, .singleSided, .vocabulary:
                return payload.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            case .multipleChoice:
                return payload.options
                    .enumerated()
                    .filter(\.element.isCorrect)
                    .map { "\(StandaloneCardPayload.optionLetter($0.offset)). \($0.element.text)" }
                    .joined(separator: " ")
            case .cloze, .imageOcclusion:
                break
            }
        }
        switch p.cardType {
        case .cloze:
            return ClozeRenderer.runs(for: p.source, activeIndex: p.clozeIndex, side: .back)
                .filter { $0.style == .revealed }
                .map { MathAndMediaFormatter.stripImageMarkdown($0.text) }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        case .qaNote:
            return MathAndMediaFormatter.stripImageMarkdown(p.note ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        case .qaChildren:
            if !p.childItems.isEmpty {
                return p.childItems
                    .map { MathAndMediaFormatter.stripImageMarkdown($0) }
                    .joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return MathAndMediaFormatter.stripImageMarkdown(p.note ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Clean spoken utterance text for the current card face (front before flip; full prompt + answer after flip).
    var speechText: String {
        guard let p = projection else { return "" }
        if let payload = p.standalonePayload {
            switch payload.kind {
            case .vocabulary:
                if revealed {
                    let parts = [payload.prompt, payload.answer, payload.exampleSentence]
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    return parts.joined(separator: "。")
                }
                return payload.prompt
            case .singleSided:
                return [payload.prompt, payload.answer]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "。")
            case .multipleChoice:
                if revealed {
                    let correct = payload.options
                        .enumerated()
                        .filter(\.element.isCorrect)
                        .map { "\(StandaloneCardPayload.optionLetter($0.offset)) \($0.element.text)" }
                        .joined(separator: "，")
                    return "\(payload.prompt)。正确答案：\(correct)"
                }
                return payload.prompt
            case .qa:
                return revealed ? "\(payload.prompt)。\(payload.answer)" : payload.prompt
            case .cloze, .imageOcclusion:
                break
            }
        }
        switch p.cardType {
        case .cloze:
            let body = ClozeRenderer.plainText(p.source, activeIndex: p.clozeIndex, side: revealed ? .back : .front)
            if revealed, let note = p.note, !note.isEmpty {
                return "\(body)。\(note)"
            }
            return body
        case .qaNote:
            let front = ClozeRenderer.plainText(p.source)
            if revealed, let note = p.note, !note.isEmpty {
                return "\(front)。\(note)"
            }
            return front
        case .qaChildren:
            let front = ClozeRenderer.plainText(p.source)
            guard revealed else { return front }
            let count = max(1, min(revealedBranchCount, p.branch.count))
            let items = p.branch.prefix(count).map(\.text).joined(separator: "；")
            if !items.isEmpty {
                return "\(front)。\(items)"
            }
            if let note = p.note, !note.isEmpty {
                return "\(front)。\(note)"
            }
            return front
        }
    }

    func rating(for grade: CardGrade) -> Rating {
        grade.fsrsRating(hardTriggersRelearn: app.preferences.hardTriggersRelearn)
    }

    func intervalLabel(_ grade: CardGrade) -> String {
        guard let preview else { return "" }
        return IntervalFormatter.short(preview[rating(for: grade)].interval)
    }

    /// Lineage of the current node (for the mini map highlight).
    var lineage: Set<RowID> {
        guard let card, let tree else { return [] }
        return Set(tree.ancestors(of: card.nodeID) + [card.nodeID])
    }

    /// Root for the context mini map: two levels above the card's node.
    var contextRoot: RowID? {
        guard let card, let tree else { return nil }
        let ancestors = tree.ancestors(of: card.nodeID)
        return ancestors.count >= 2 ? ancestors[ancestors.count - 2] : ancestors.first
    }

    var documentTitle: String {
        card.flatMap { app.document($0.documentID)?.title } ?? ""
    }

    // MARK: Flow

    private var revealedAt: Date = .distantPast

    func reveal() {
        guard card != nil, !revealed else { return }
        revealed = true
        revealedAt = Date()
        if isOverlapActiveForCurrentCard {
            overlapFocusIndex = 0
            overlapItemRevealed = false
            revealedBranchCount = 0
        } else if projection?.cardType == .qaChildren,
                  app.preferences.progressiveBranchReveal,
                  totalBranchItems > 1 {
            revealedBranchCount = 1
        } else {
            revealedBranchCount = totalBranchItems
        }
        if app.preferences.autoSpeakOnReveal {
            SpeechManager.shared.speak(speechText)
        }
    }

    func toggleListOverlapMode() {
        isListOverlapMode.toggle()
        if revealed && isOverlapActiveForCurrentCard {
            overlapFocusIndex = 0
            overlapItemRevealed = false
            revealedBranchCount = 0
        } else if revealed {
            revealedBranchCount = totalBranchItems
        }
    }

    func stepBranchReveal() {
        guard revealed else { return }
        if isOverlapActiveForCurrentCard {
            if !overlapItemRevealed {
                overlapItemRevealed = true
                revealedBranchCount = min(totalBranchItems, overlapFocusIndex + 1)
            } else if overlapFocusIndex < totalBranchItems - 1 {
                overlapFocusIndex += 1
                overlapItemRevealed = false
                revealedBranchCount = overlapFocusIndex
            }
            return
        }
        guard revealedBranchCount < totalBranchItems else { return }
        revealedBranchCount += 1
    }

    func revealAllBranchItems() {
        guard revealed else { return }
        if isOverlapActiveForCurrentCard {
            overlapFocusIndex = max(0, totalBranchItems - 1)
            overlapItemRevealed = true
        }
        revealedBranchCount = totalBranchItems
    }

    /// Grades the current card using one of the 3 choices ("困难", "一般", "简单").
    func grade(_ choice: CardGrade) {
        guard let card, let cardID = card.id, revealed else { return }
        // Guard against accidental double-tap on Space/Return/button right as the answer flips open.
        guard Date().timeIntervalSince(revealedAt) >= 0.18 else { return }
        let fsrsRating = rating(for: choice)
        let duration = Int(min(Date().timeIntervalSince(shownAt), 600) * 1000)
        var entry = UndoEntry(
            undo: nil, queue: queue, position: position,
            reviewedCount: reviewedCount, hardCount: hardCount,
            familiarMarkedCount: familiarMarkedCount,
            buriedSiblingsCount: buriedSiblingsCount,
            wasRevealed: true, revealedBranchCount: revealedBranchCount,
            overlapFocusIndex: overlapFocusIndex,
            overlapItemRevealed: overlapItemRevealed
        )
        do {
            if updatesSchedule {
                let result = try app.review.grade(cardID: cardID, rating: fsrsRating, scheduler: app.scheduler, durationMs: duration)
                entry.undo = result.undo
                let updated = result.card
                if updated.state == .learning || updated.state == .relearning,
                   updated.dueAt.timeIntervalSinceNow < 3600 {
                    queue.append(cardID)
                }
            } else {
                // Even in cram mode, persist the 3-tier difficulty tag so the Cards tab reflects it.
                let before = card
                try app.review.setGrade([cardID], choice)
                entry.undo = ReviewUndo(before: before, logID: nil)
                if choice == .hard {
                    queue.append(cardID)
                }
            }

            // Bury sibling cards from the same outline node so reviewing c1 does not immediately spoil c2/c3.
            if app.preferences.burySiblingCards {
                let buried = try buryRemainingSiblings(of: cardID, nodeID: card.nodeID)
                if !buried.isEmpty {
                    entry.undo?.buriedSiblings = buried
                }
            }

            undoStack.append(entry)
            reviewedCount += 1
            if choice == .hard { hardCount += 1 }
            lastGrade = choice
            gradeTick += 1
            position += 1
            loadCurrent()
        } catch {
            app.show(error)
        }
    }

    /// Marks the current card as permanently familiar (no future scheduled review) and advances.
    func markCurrentFamiliar() {
        guard let card, let cardID = card.id else { return }
        let entry = UndoEntry(
            undo: nil, queue: queue, position: position,
            reviewedCount: reviewedCount, hardCount: hardCount,
            familiarMarkedCount: familiarMarkedCount,
            buriedSiblingsCount: buriedSiblingsCount,
            wasRevealed: revealed, revealedBranchCount: revealedBranchCount,
            overlapFocusIndex: overlapFocusIndex,
            overlapItemRevealed: overlapItemRevealed
        )
        do {
            var undo = try app.review.markFamiliar(cardID)
            if app.preferences.burySiblingCards {
                let buried = try buryRemainingSiblings(of: cardID, nodeID: card.nodeID)
                if !buried.isEmpty {
                    undo.buriedSiblings = buried
                }
            }
            var saved = entry
            saved.undo = undo
            undoStack.append(saved)
            familiarMarkedCount += 1
            lastGrade = .easy
            gradeTick += 1
            position += 1
            app.info("已标记为熟悉，后续不再安排复习")
            loadCurrent()
        } catch {
            app.show(error)
        }
    }

    private func buryRemainingSiblings(of cardID: RowID, nodeID: RowID) throws -> [Flashcard] {
        let siblingIDs = Set(try app.review.siblingCardIDs(of: cardID, nodeID: nodeID))
        guard !siblingIDs.isEmpty else { return [] }
        let futureSlice = (position + 1 < queue.count) ? queue[(position + 1)...] : []
        let removedFromQueueCount = futureSlice.filter { siblingIDs.contains($0) }.count
        if removedFromQueueCount > 0 {
            let head = Array(queue.prefix(position + 1))
            let tail = futureSlice.filter { !siblingIDs.contains($0) }
            queue = head + tail
        }
        let deferredInDB = try app.review.burySiblings(
            of: cardID,
            nodeID: nodeID,
            deferInDatabase: updatesSchedule && scope.isDaily
        )
        let effectiveCount = max(removedFromQueueCount, deferredInDB.count)
        if effectiveCount > 0 {
            buriedSiblingsCount += effectiveCount
            app.info("已延后同节点 \(effectiveCount) 张兄弟卡至次日，防止串联提示")
        }
        return deferredInDB
    }

    func toggleStar() {
        guard let cardID = card?.id else { return }
        do {
            let starred = try app.review.toggleStarred(cardID)
            self.card?.isStarred = starred
        } catch {
            app.show(error)
        }
    }

    func setFlag(_ flag: CardFlag) {
        guard let cardID = card?.id else { return }
        do {
            try app.review.setFlag([cardID], flag)
            self.card?.flag = flag
        } catch {
            app.show(error)
        }
    }

    func undo() {
        guard let entry = undoStack.popLast() else { return }
        do {
            if let u = entry.undo { try app.review.undo(u) }
            queue = entry.queue
            position = entry.position
            reviewedCount = entry.reviewedCount
            hardCount = entry.hardCount
            familiarMarkedCount = entry.familiarMarkedCount
            buriedSiblingsCount = entry.buriedSiblingsCount
            finished = false
            loadCurrent()
            revealed = entry.wasRevealed
            revealedBranchCount = entry.revealedBranchCount
            overlapFocusIndex = entry.overlapFocusIndex
            overlapItemRevealed = entry.overlapItemRevealed
        } catch {
            app.show(error)
        }
    }

    /// Skips the current card without grading.
    func skip() {
        guard card != nil else { return }
        position += 1
        loadCurrent()
    }

    func suspendCurrent() {
        guard let id = card?.id else { return }
        app.perform { try app.review.setSuspended([id], true) }
        skip()
    }

    // MARK: Editing (writes to the outline node — single source of truth)

    func saveEdit(content: String, note: String, typedCount: Int = 0) {
        guard let card else { return }
        do {
            app.recordTypedCount(typedCount, documentID: card.documentID)
            try app.outline.updateNode(card.nodeID, content: content, note: .some(note.isEmpty ? nil : note))
            trees[card.documentID] = nil
            isEditing = false
            refreshCurrent()
        } catch {
            app.show(error)
        }
    }

    func reloadAfterStandaloneEdit() {
        if let card {
            trees[card.documentID] = nil
        }
        isEditing = false
        refreshCurrent()
    }

    var currentNode: OutlineNode? {
        guard let card else { return nil }
        return tree?[card.nodeID]
    }

    // MARK: Loading

    private func loadCurrent() {
        SpeechManager.shared.stop()
        revealed = false
        revealedBranchCount = 0
        overlapFocusIndex = 0
        overlapItemRevealed = false
        scratchpadInput = ""
        showContext = false
        while position < queue.count {
            if load(queue[position]) {
                if projection?.standalonePayload?.kind == .singleSided {
                    revealed = true
                    revealedBranchCount = totalBranchItems
                }
                shownAt = Date()
                return
            }
            position += 1
        }
        card = nil
        projection = nil
        preview = nil
        finished = true
    }

    /// Reloads the current card after an edit; skips it if the edit removed the card.
    private func refreshCurrent() {
        guard position < queue.count else { return }
        let wasRevealed = revealed
        if !load(queue[position]) {
            loadCurrent()
        } else {
            let isSingleSided = projection?.standalonePayload?.kind == .singleSided
            revealed = wasRevealed || isSingleSided
            if revealed {
                revealedBranchCount = totalBranchItems
            }
        }
    }

    private func load(_ cardID: RowID) -> Bool {
        do {
            guard let c = try database.reader.read({ try ReviewRepository.card($0, id: cardID) }),
                  !c.isFamiliar,
                  (!c.isSuspended || !scope.isDaily) else {
                return false
            }
            let t: OutlineTree
            if let cached = trees[c.documentID] {
                t = cached
            } else {
                t = try app.outline.tree(for: c.documentID)
                trees[c.documentID] = t
            }
            guard let p = CardProjection(card: c, tree: t) else { return false }
            card = c
            tree = t
            projection = p
            preview = app.review.preview(c, scheduler: app.scheduler)
            return true
        } catch {
            app.show(error)
            return false
        }
    }
}
