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
    private(set) var reviewedCount = 0
    private(set) var hardCount = 0
    private(set) var familiarMarkedCount = 0
    private(set) var finished = false
    /// Incremented on each grade — drives haptics.
    private(set) var gradeTick = 0
    private(set) var lastGrade: CardGrade?

    var showContext = false
    var isEditing = false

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
        var wasRevealed: Bool
    }

    init(app: AppModel, database: AppDatabase, scope: ReviewScope, cards: [Flashcard], updatesSchedule: Bool) {
        self.app = app
        self.database = database
        self.scope = scope
        self.updatesSchedule = updatesSchedule
        self.queue = cards.compactMap(\.id)
        loadCurrent()
    }

    // MARK: Derived

    var total: Int { queue.count }
    var remaining: Int { max(queue.count - position, 0) }
    var progress: Double { queue.isEmpty ? 1 : Double(position) / Double(queue.count) }
    var canUndo: Bool { !undoStack.isEmpty }

    var title: String {
        switch scope {
        case .daily(let doc): doc.flatMap { app.document($0)?.title } ?? "今日复习"
        case .document(let doc): app.document(doc)?.title ?? "文档复习"
        case .subtree: "分支专项"
        case .tag(let t): "#" + t.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        case .mistakes: "需巩固卡片"
        case .starred: "收藏卡片"
        case .flagged(let flag):
            if let flag, flag != .none { "\(app.preferences.flagName(flag))旗标" } else { "旗标卡片" }
        case .grade(let g): "\(g.title)卡片"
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

    func reveal() {
        guard card != nil, !revealed else { return }
        revealed = true
    }

    /// Grades the current card using one of the 3 choices ("困难", "一般", "简单").
    func grade(_ choice: CardGrade) {
        guard let card, let cardID = card.id, revealed else { return }
        let fsrsRating = rating(for: choice)
        let duration = Int(min(Date().timeIntervalSince(shownAt), 600) * 1000)
        var entry = UndoEntry(
            undo: nil, queue: queue, position: position,
            reviewedCount: reviewedCount, hardCount: hardCount,
            familiarMarkedCount: familiarMarkedCount, wasRevealed: true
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
            familiarMarkedCount: familiarMarkedCount, wasRevealed: revealed
        )
        do {
            let undo = try app.review.markFamiliar(cardID)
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
            finished = false
            loadCurrent()
            revealed = entry.wasRevealed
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

    var currentNode: OutlineNode? {
        guard let card else { return nil }
        return tree?[card.nodeID]
    }

    // MARK: Loading

    private func loadCurrent() {
        revealed = false
        showContext = false
        while position < queue.count {
            if load(queue[position]) {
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
            revealed = wasRevealed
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
