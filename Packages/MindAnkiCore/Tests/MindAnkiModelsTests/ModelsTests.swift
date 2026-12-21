import Foundation
import Testing
@testable import MindAnkiModels

@Suite("Domain models")
struct ModelsTests {
    @Test("Raw values match the SQLite CHECK constraints")
    func rawValues() {
        #expect(QACardMode.allCases.map(\.rawValue) == ["none", "note", "children"])
        #expect(CardType.allCases.map(\.rawValue) == ["qa_note", "qa_children", "cloze"])
        #expect(CardState.allCases.map(\.rawValue) == ["new", "learning", "review", "relearning"])
        #expect(Rating.allCases.map(\.rawValue) == [1, 2, 3, 4])
    }

    @Test("Q&A mode maps to card type")
    func qaModeMapping() {
        #expect(CardType(qaMode: .none) == nil)
        #expect(CardType(qaMode: .note) == .qaNote)
        #expect(CardType(qaMode: .children) == .qaChildren)
        #expect(CardType.qaNote.isQuestionAnswer)
        #expect(!CardType.cloze.isQuestionAnswer)
    }

    @Test("hasNote ignores whitespace", arguments: [(nil, false), ("", false), ("  \n", false), ("x", true)] as [(String?, Bool)])
    func hasNote(note: String?, expected: Bool) {
        let node = OutlineNode(documentID: 1, sortOrder: 0, note: note)
        #expect(node.hasNote == expected)
    }
}
