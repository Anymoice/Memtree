import Foundation

/// Schema-independent, in-memory view of an Anki collection.
///
/// `AnkiCollectionReader` fills it from either the legacy schema 11 (JSON in `col`)
/// or the modern schema 18 (dedicated `notetypes`/`fields`/`templates`/`decks` tables),
/// so the importer only ever deals with one shape.
public struct AnkiCollection: Sendable {
    /// `col.ver` (11 for legacy packages, 18 for modern ones).
    public var schemaVersion: Int
    /// `col.crt` — day zero for review-card `due` values.
    public var createdAt: Date
    public var decks: [Int64: AnkiDeck]
    public var notetypes: [Int64: AnkiNotetype]
    public var notes: [AnkiNote]
    public var cards: [AnkiCard]

    public init(
        schemaVersion: Int,
        createdAt: Date,
        decks: [Int64: AnkiDeck],
        notetypes: [Int64: AnkiNotetype],
        notes: [AnkiNote],
        cards: [AnkiCard]
    ) {
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.decks = decks
        self.notetypes = notetypes
        self.notes = notes
        self.cards = cards
    }

    /// Cards grouped by note id.
    public func cardsByNote() -> [Int64: [AnkiCard]] {
        Dictionary(grouping: cards, by: \.noteID)
    }
}

public struct AnkiDeck: Sendable, Hashable {
    public var id: Int64
    /// `"考研政治::马原::唯物论"` → `["考研政治", "马原", "唯物论"]`.
    public var path: [String]
    /// Filtered ("dynamic") decks only borrow cards; importers use `AnkiCard.homeDeckID`.
    public var isFiltered: Bool

    public var name: String { path.joined(separator: "::") }
}

public struct AnkiTemplate: Sendable, Hashable {
    public var ord: Int
    public var name: String
    public var questionFormat: String
    public var answerFormat: String
}

public struct AnkiNotetype: Sendable, Hashable {
    public var id: Int64
    public var name: String
    public var kind: AnkiSchema.ModelType
    public var fieldNames: [String]
    public var sortFieldIndex: Int
    public var templates: [AnkiTemplate]
    public var css: String
}

public struct AnkiNote: Sendable, Hashable {
    public var id: Int64
    public var guid: String
    public var notetypeID: Int64
    /// `notes.flds` split on `\u{1F}`; raw HTML.
    public var fields: [String]
    public var tags: [String]
    public var modified: Date
}

public struct AnkiCard: Sendable, Hashable {
    public struct MemoryState: Sendable, Hashable {
        public var stability: Double
        public var difficulty: Double
    }

    public var id: Int64
    public var noteID: Int64
    public var deckID: Int64
    /// Non-zero while the card sits in a filtered deck.
    public var originalDeckID: Int64
    /// Template ordinal (standard) or cloze number − 1 (cloze).
    public var ord: Int
    public var type: AnkiSchema.CardType
    public var queue: AnkiSchema.CardQueue
    public var due: Int64
    public var originalDue: Int64
    /// Days (review cards); negative values are seconds (legacy learning).
    public var interval: Int
    /// Permille ease (2500 = 250 %).
    public var easeFactor: Int
    public var reps: Int
    public var lapses: Int
    /// Anki card flags (`flags & 7` = flag colour 0…7).
    public var flags: Int = 0
    /// FSRS memory state written by Anki ≥ 23.10 into `cards.data` (`{"s":…,"d":…}`).
    public var memoryState: MemoryState?

    /// Deck the card really belongs to (ignoring filtered decks).
    public var homeDeckID: Int64 { originalDeckID != 0 ? originalDeckID : deckID }

    /// `due` as stored in the home deck.
    public var homeDue: Int64 { originalDeckID != 0 && originalDue != 0 ? originalDue : due }

    /// Absolute due date, or `nil` for new cards (whose `due` is a queue position).
    public func dueDate(collectionCreated: Date) -> Date? {
        switch type {
        case .new:
            return nil
        case .learning, .relearning:
            // Intraday learning: unix seconds. Interday learning (queue 3): days since crt.
            if queue == .dayLearning {
                return collectionCreated.addingTimeInterval(Double(homeDue) * 86_400)
            }
            return Date(timeIntervalSince1970: Double(homeDue))
        case .review:
            return collectionCreated.addingTimeInterval(Double(homeDue) * 86_400)
        }
    }
}
