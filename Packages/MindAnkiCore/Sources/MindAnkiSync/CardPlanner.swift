import Foundation
import MindAnkiModels

/// Identity of a card *slot* on a node. The database enforces
/// `UNIQUE(node_id, cloze_index)`, so:
/// - all Q&A flavours share slot `0` (switching `note` ⇄ `children` keeps progress);
/// - every cloze ordinal `N` owns slot `N`.
public struct CardSlot: Sendable, Hashable, Comparable {
    public var cardType: CardType
    public var clozeIndex: Int

    public init(cardType: CardType, clozeIndex: Int) {
        precondition(cardType.isQuestionAnswer == (clozeIndex == 0), "Q&A cards use slot 0, clozes use N >= 1")
        self.cardType = cardType
        self.clozeIndex = clozeIndex
    }

    public static func qa(_ type: CardType) -> CardSlot { CardSlot(cardType: type, clozeIndex: 0) }
    public static func cloze(_ index: Int) -> CardSlot { CardSlot(cardType: .cloze, clozeIndex: index) }

    public static func < (lhs: CardSlot, rhs: CardSlot) -> Bool { lhs.clozeIndex < rhs.clozeIndex }
}

/// An existing `flashcards` row, reduced to what the diff needs.
public struct ExistingCard: Sendable, Hashable {
    public var id: RowID
    public var cardType: CardType
    public var clozeIndex: Int

    public init(id: RowID, cardType: CardType, clozeIndex: Int) {
        self.id = id
        self.cardType = cardType
        self.clozeIndex = clozeIndex
    }
}

/// In-place flavour change of a Q&A card (slot 0) — FSRS progress is preserved.
public struct CardRetype: Sendable, Hashable {
    public var id: RowID
    public var newType: CardType

    public init(id: RowID, newType: CardType) {
        self.id = id
        self.newType = newType
    }
}

/// Minimal set of mutations that reconciles stored cards with a node's text.
public struct CardSyncPlan: Sendable, Hashable {
    /// Slots that need a fresh `new` card.
    public var inserts: [CardSlot]
    /// Q&A cards whose flavour changed (`qa_note` ⇄ `qa_children`).
    public var retypes: [CardRetype]
    /// Orphaned cards (cloze ordinal removed / Q&A mode turned off / duplicates).
    public var deletes: [RowID]

    public init(inserts: [CardSlot] = [], retypes: [CardRetype] = [], deletes: [RowID] = []) {
        self.inserts = inserts
        self.retypes = retypes
        self.deletes = deletes
    }

    public var isEmpty: Bool { inserts.isEmpty && retypes.isEmpty && deletes.isEmpty }
}

/// Pure function core of the node → flashcard projection engine.
/// The database layer calls it inside the same write transaction as the node update.
public enum CardPlanner {
    /// Slots a node *should* own given its current text and mode.
    public static func desiredSlots(content: String, qaMode: QACardMode) -> [CardSlot] {
        var slots: [CardSlot] = []
        if let qaType = CardType(qaMode: qaMode) {
            slots.append(.qa(qaType))
        }
        slots += ClozeParser.indices(in: content).map(CardSlot.cloze)
        return slots
    }

    /// Diffs desired slots against stored cards.
    public static func plan(desired: [CardSlot], existing: [ExistingCard]) -> CardSyncPlan {
        let desiredByIndex = Dictionary(desired.map { ($0.clozeIndex, $0) }, uniquingKeysWith: { first, _ in first })
        var inserts: [CardSlot] = []
        var retypes: [CardRetype] = []
        var deletes: [RowID] = []
        var covered = Set<Int>()

        for card in existing.sorted(by: { $0.clozeIndex < $1.clozeIndex || ($0.clozeIndex == $1.clozeIndex && $0.id < $1.id) }) {
            guard let slot = desiredByIndex[card.clozeIndex], !covered.contains(card.clozeIndex) else {
                deletes.append(card.id) // orphan, or a duplicate row for an already-covered slot
                continue
            }
            covered.insert(card.clozeIndex)
            if slot.cardType != card.cardType {
                retypes.append(CardRetype(id: card.id, newType: slot.cardType))
            }
        }
        for slot in desired.sorted() where !covered.contains(slot.clozeIndex) {
            inserts.append(slot)
            covered.insert(slot.clozeIndex)
        }
        return CardSyncPlan(inserts: inserts, retypes: retypes, deletes: deletes)
    }

    /// Convenience: plan directly from a node.
    public static func plan(for node: OutlineNode, existing: [ExistingCard]) -> CardSyncPlan {
        plan(desired: desiredSlots(content: node.content, qaMode: node.qaCardMode), existing: existing)
    }

    /// Smart default for "make card" (`Cmd+K`): toggles a card on/off.
    /// - Already a card → `.none`.
    /// - Has children → `.children` (branch card: the node + its whole subtree;
    ///   the note, if any, is shown on the back too).
    /// - Leaf → `.note` (the user is then prompted to write the answer into the note).
    public static func toggledQAMode(current: QACardMode, hasNote: Bool, hasChildren: Bool) -> QACardMode {
        guard current == .none else { return .none }
        return hasChildren ? .children : .note
    }
}
