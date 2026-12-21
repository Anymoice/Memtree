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
    private(set) var againCount = 0
    private(set) var finished = false
    /// Incremented on each grade — drives haptics.
    private(set) var gradeTick = 0
    private(set) var lastRating: Rating?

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
        var againCount: Int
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
        case .document(let doc): app.document(doc)?.title ?? "文档"
        case .subtree: "分支专项"
        case .tag(let t): "#" + t.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        case .mistakes: "错题本"
        }
    }

    func intervalLabel(_ rating: Rating) -> String {
        guard let preview else { return "" }
        return IntervalFormatter.short(preview[rating].interval)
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

    func grade(_ rating: Rating) {
        guard let card, let cardID = card.id, revealed else { return }
        let duration = Int(min(Date().timeIntervalSince(shownAt), 600) * 1000)
        var entry = UndoEntry(undo: nil, queue: queue, position: position, reviewedCount: reviewedCount, againCount: againCount)
        do {
            if updatesSchedule {
                let result = try app.review.grade(cardID: cardID, rating: rating, scheduler: app.scheduler, durationMs: duration)
                entry.undo = result.undo
                // Learning steps due soon come back later in this session.
                let updated = result.card
                if updated.state == .learning || updated.state == .relearning,
                   updated.dueAt.timeIntervalSinceNow < 3600 {
                    queue.append(cardID)
                }
            } else if rating == .again {
                queue.append(cardID)
            }
            undoStack.append(entry)
            reviewedCount += 1
            if rating == .again { againCount += 1 }
            lastRating = rating
            gradeTick += 1
            position += 1
            loadCurrent()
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
            againCount = entry.againCount
            finished = false
            loadCurrent()
            revealed = true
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

    func saveEdit(content: String, note: String) {
        guard let card else { return }
        do {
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
            position += 1 // card vanished (node edited / deleted) – skip it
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
            guard let c = try database.reader.read({ try ReviewRepository.card($0, id: cardID) }), !c.isSuspended || !scope.isDaily else {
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
