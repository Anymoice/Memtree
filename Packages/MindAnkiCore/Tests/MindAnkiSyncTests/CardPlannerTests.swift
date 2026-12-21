import Foundation
import Testing
import MindAnkiModels
@testable import MindAnkiSync

@Suite("Node → card planner")
struct CardPlannerTests {
    @Test("Desired slots combine Q&A and clozes")
    func desired() {
        #expect(CardPlanner.desiredSlots(content: "plain", qaMode: .none).isEmpty)
        #expect(CardPlanner.desiredSlots(content: "Q?", qaMode: .children) == [.qa(.qaChildren)])
        #expect(CardPlanner.desiredSlots(content: "{{c2::x}}{{c1::y}}", qaMode: .note) == [.qa(.qaNote), .cloze(1), .cloze(2)])
    }

    @Test("Fresh node gets inserts only")
    func freshNode() {
        let plan = CardPlanner.plan(desired: [.cloze(1), .cloze(2)], existing: [])
        #expect(plan == CardSyncPlan(inserts: [.cloze(1), .cloze(2)]))
    }

    @Test("Keeps surviving clozes, deletes removed ordinals, inserts new ones")
    func clozeDiff() {
        let existing = [
            ExistingCard(id: 10, cardType: .cloze, clozeIndex: 1),
            ExistingCard(id: 11, cardType: .cloze, clozeIndex: 2),
        ]
        let plan = CardPlanner.plan(desired: [.cloze(1), .cloze(3)], existing: existing)
        #expect(plan.inserts == [.cloze(3)])
        #expect(plan.deletes == [11])
        #expect(plan.retypes.isEmpty)
    }

    @Test("Switching Q&A flavour retypes in place (progress preserved)")
    func retype() {
        let plan = CardPlanner.plan(desired: [.qa(.qaChildren)], existing: [ExistingCard(id: 5, cardType: .qaNote, clozeIndex: 0)])
        #expect(plan == CardSyncPlan(retypes: [CardRetype(id: 5, newType: .qaChildren)]))
    }

    @Test("Turning Q&A off deletes; duplicates are pruned")
    func deletes() {
        let existing = [
            ExistingCard(id: 1, cardType: .qaNote, clozeIndex: 0),
            ExistingCard(id: 2, cardType: .cloze, clozeIndex: 1),
            ExistingCard(id: 3, cardType: .cloze, clozeIndex: 1),
        ]
        let plan = CardPlanner.plan(desired: [.cloze(1)], existing: existing)
        #expect(plan.deletes.sorted() == [1, 3])
        #expect(plan.inserts.isEmpty)
    }

    @Test("Unchanged node yields empty plan")
    func idempotent() {
        let node = OutlineNode(id: 1, documentID: 1, sortOrder: 0, content: "{{c1::a}}", qaCardMode: .note)
        let existing = [ExistingCard(id: 1, cardType: .qaNote, clozeIndex: 0), ExistingCard(id: 2, cardType: .cloze, clozeIndex: 1)]
        #expect(CardPlanner.plan(for: node, existing: existing).isEmpty)
    }

    @Test("Cmd+K smart toggle")
    func toggle() {
        #expect(CardPlanner.toggledQAMode(current: .none, hasNote: true, hasChildren: true) == .children)
        #expect(CardPlanner.toggledQAMode(current: .none, hasNote: true, hasChildren: false) == .note)
        #expect(CardPlanner.toggledQAMode(current: .none, hasNote: false, hasChildren: true) == .children)
        #expect(CardPlanner.toggledQAMode(current: .none, hasNote: false, hasChildren: false) == .note)
        #expect(CardPlanner.toggledQAMode(current: .children, hasNote: false, hasChildren: true) == .none)
    }
}
