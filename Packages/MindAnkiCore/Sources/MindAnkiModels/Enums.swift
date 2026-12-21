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

/// The four canonical FSRS / Anki grading outcomes stored in `review_logs`.
public enum Rating: Int, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case again = 1
    case hard = 2
    case good = 3
    case easy = 4

    public static func < (lhs: Rating, rhs: Rating) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Three-tier card difficulty / review choice ("困难", "一般", "简单").
public enum CardGrade: String, Codable, Sendable, CaseIterable, Hashable {
    case hard
    case normal
    case easy

    public init(rating: Rating) {
        switch rating {
        case .again, .hard: self = .hard
        case .good: self = .normal
        case .easy: self = .easy
        }
    }

    /// Maps the 3-button UI choice to the underlying FSRS rating.
    /// - Parameter hardTriggersRelearn: when `true` (default), `hard` uses `.again`
    ///   so difficult / forgotten cards are re-learned promptly; when `false`, uses `.hard`.
    public func fsrsRating(hardTriggersRelearn: Bool = true) -> Rating {
        switch self {
        case .hard: hardTriggersRelearn ? .again : .hard
        case .normal: .good
        case .easy: .easy
        }
    }
}

/// Category flag on a flashcard (values `0…7` match Anki's `cards.flags & 7`).
public enum CardFlag: Int, Codable, Sendable, CaseIterable, Hashable {
    case none = 0
    case red = 1
    case orange = 2
    case green = 3
    case blue = 4
    case pink = 5
    case teal = 6
    case purple = 7

    /// Non-empty flags in display order.
    public static let palette: [CardFlag] = [.red, .orange, .green, .blue, .pink, .teal, .purple]

    public init(ankiFlags: Int) {
        self = CardFlag(rawValue: ankiFlags & 7) ?? .none
    }
}
