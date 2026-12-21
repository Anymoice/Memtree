import Foundation

// MARK: - Identifiers

/// Row identifiers are SQLite `INTEGER PRIMARY KEY` values (aliases of `rowid`),
/// which give the fastest possible B-tree lookups and joins.
public typealias RowID = Int64

// MARK: - Enumerations shared by every layer

/// How an outline node projects itself into a question/answer flashcard.
public enum QACardMode: String, Codable, Sendable, CaseIterable, Hashable {
    /// Node is not a Q&A card (it may still own cloze cards).
    case none
    /// Front = `content`, back = `note`.
    case note
    /// Branch card: front = `content`, back = the node's whole subtree
    /// (children, grandchildren … as a nested list, plus the node note).
    /// The raw value stays `children` for schema / Anki compatibility.
    case children
}

/// Concrete kind of a scheduled flashcard row.
public enum CardType: String, Codable, Sendable, CaseIterable, Hashable {
    case qaNote = "qa_note"
    case qaChildren = "qa_children"
    case cloze

    /// `true` for both Q&A flavours. Q&A cards always occupy `clozeIndex == 0`.
    public var isQuestionAnswer: Bool { self != .cloze }

    /// The card type produced by a given Q&A mode (`nil` for `.none`).
    public init?(qaMode: QACardMode) {
        switch qaMode {
        case .none: return nil
        case .note: self = .qaNote
        case .children: self = .qaChildren
        }
    }
}

/// FSRS memory state of a card (mirrors the canonical FSRS state machine).
public enum CardState: String, Codable, Sendable, CaseIterable, Hashable {
    case new
    case learning
    case review
    case relearning
}

/// The four FSRS / Anki grading buttons.
public enum Rating: Int, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case again = 1
    case hard = 2
    case good = 3
    case easy = 4

    public static func < (lhs: Rating, rhs: Rating) -> Bool { lhs.rawValue < rhs.rawValue }
}
