import Foundation
import GRDB
import MindAnkiModels
import MindAnkiSync

/// Node → flashcard projection engine, executed inside the caller's write
/// transaction so text edits and card rows can never diverge.
public enum CardSync {
    /// Reconciles the cards of one node with its current content / Q&A mode.
    @discardableResult
    public static func sync(_ db: Database, node: OutlineNode, now: Date = .now) throws -> CardSyncPlan {
        guard let nodeID = node.id else { return CardSyncPlan() }
        let existing = try Row.fetchAll(db, sql: "SELECT id, card_type, cloze_index FROM flashcards WHERE node_id = ?", arguments: [nodeID])
            .compactMap { row -> ExistingCard? in
                guard let type = CardType(rawValue: row["card_type"]) else { return nil }
                return ExistingCard(id: row["id"], cardType: type, clozeIndex: row["cloze_index"])
            }
        let plan = CardPlanner.plan(for: node, existing: existing)
        guard !plan.isEmpty else { return plan }
        if !plan.deletes.isEmpty {
            _ = try Flashcard.deleteAll(db, keys: plan.deletes)
        }
        for retype in plan.retypes {
            try db.execute(sql: "UPDATE flashcards SET card_type = ? WHERE id = ?", arguments: [retype.newType.rawValue, retype.id])
        }
        for slot in plan.inserts {
            var card = Flashcard(
                documentID: node.documentID, nodeID: nodeID,
                cardType: slot.cardType, clozeIndex: slot.clozeIndex,
                dueAt: now, createdAt: now
            )
            try card.insert(db)
        }
        return plan
    }

    /// Rebuilds the `#tag` index for one node.
    public static func rebuildTags(_ db: Database, node: OutlineNode) throws {
        guard let nodeID = node.id else { return }
        try db.execute(sql: "DELETE FROM node_tags WHERE node_id = ?", arguments: [nodeID])
        var seen = Set<String>()
        for tag in TagParser.tags(content: node.content, note: node.note) where seen.insert(tag.lowercased()).inserted {
            try NodeTag(nodeID: nodeID, tag: tag).insert(db)
        }
    }

    /// Full reconciliation of a node after any text/mode change.
    public static func afterEdit(_ db: Database, node: OutlineNode, now: Date = .now) throws {
        try sync(db, node: node, now: now)
        try rebuildTags(db, node: node)
    }
}
