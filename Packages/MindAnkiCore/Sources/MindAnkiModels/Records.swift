import Foundation

// Plain value types mirroring the SQLite tables 1:1.
// Property names are camelCase; the persistence layer maps them to snake_case
// columns, and stores every `Date` as REAL unix seconds.

/// `folders` — hierarchical container for documents.
public struct Folder: Codable, Sendable, Hashable, Identifiable {
    public var id: RowID?
    public var parentID: RowID?
    public var name: String
    public var sortOrder: Double
    public var createdAt: Date
    /// Optional user-selected folder tint colour (schema v6; `nil` = default system blue).
    public var color: NodeColor?
    /// Soft-delete timestamp for 30-day Trash (schema v11; `nil` = active).
    public var deletedAt: Date?

    public init(
        id: RowID? = nil,
        parentID: RowID? = nil,
        name: String,
        sortOrder: Double = 0,
        createdAt: Date = .now,
        color: NodeColor? = nil,
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.parentID = parentID
        self.name = name
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.color = color
        self.deletedAt = deletedAt
    }
}

/// `documents` — one outline (and simultaneously one deck).
public struct Document: Codable, Sendable, Hashable, Identifiable {
    public static let defaultDailyNewLimit = 20

    public var id: RowID?
    public var folderID: RowID?
    public var title: String
    public var sortOrder: Double
    public var dailyNewLimit: Int
    public var createdAt: Date
    public var updatedAt: Date
    /// Mind map presentation (schema v3).
    public var mapStructure: MapStructure
    public var mapTheme: MapTheme
    public var mapEdge: MapEdgeStyle
    /// XMind-style cross-node relationship arrows & group callout boxes (schema v5).
    public var mapRelationsJson: String
    public var mapGroupsJson: String
    /// `true` when imported from an external Anki `.apkg` as a pure card-study deck (no mind map).
    public var isCardDeck: Bool
    /// `true` when sibling nodes under the same parent share equal horizontal width ("统一同级主题").
    public var mapUniformWidth: Bool
    /// `true` when the mind map uses compact level & sibling spacing ("紧凑导图布局").
    public var mapCompact: Bool
    /// Node box silhouette (`roundedRect` or `capsule`, schema v9).
    public var mapNodeShape: MapNodeShape
    /// Optional custom `#RRGGBB` canvas background hex (`nil` = theme default canvas background, schema v9).
    public var mapBackgroundHex: String?
    /// `true` when node note text is expanded inline; `false` collapses to compact yellow note badge (schema v9).
    public var mapShowNotes: Bool
    /// Optional 7-colour rainbow branch scheme layered over the base theme (schema v10).
    public var mapRainbowScheme: MapRainbowScheme
    /// Branch colour propagation mode (`tinted` card fill vs `line` only, schema v10).
    public var mapBranchColorMode: MapBranchColorMode
    /// Layout algorithm mode (`tidy` compact contour vs `boundingBox` outer box, schema v10).
    public var mapLayoutMode: MapLayoutMode
    /// Connector endpoint marker style (`none`, `arrow`, `triangle`, schema v10).
    public var mapLineFinish: MapLineFinishStyle
    /// Soft-delete timestamp for 30-day Trash (schema v11; `nil` = active).
    public var deletedAt: Date?
    /// `true` when document is locked in read-only mode (schema v12).
    public var isLocked: Bool

    public init(
        id: RowID? = nil,
        folderID: RowID? = nil,
        title: String,
        sortOrder: Double = 0,
        dailyNewLimit: Int = Document.defaultDailyNewLimit,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        mapStructure: MapStructure = .balanced,
        mapTheme: MapTheme = .mistSlate,
        mapEdge: MapEdgeStyle = .elbow,
        mapRelationsJson: String = "[]",
        mapGroupsJson: String = "[]",
        isCardDeck: Bool = false,
        mapUniformWidth: Bool = false,
        mapCompact: Bool = false,
        mapNodeShape: MapNodeShape = .roundedRect,
        mapBackgroundHex: String? = nil,
        mapShowNotes: Bool = true,
        mapRainbowScheme: MapRainbowScheme = .none,
        mapBranchColorMode: MapBranchColorMode = .tinted,
        mapLayoutMode: MapLayoutMode = .tidy,
        mapLineFinish: MapLineFinishStyle = .none,
        deletedAt: Date? = nil,
        isLocked: Bool = false
    ) {
        self.id = id
        self.folderID = folderID
        self.title = title
        self.sortOrder = sortOrder
        self.dailyNewLimit = dailyNewLimit
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.mapStructure = mapStructure
        self.mapTheme = mapTheme
        self.mapEdge = mapEdge
        self.mapRelationsJson = mapRelationsJson
        self.mapGroupsJson = mapGroupsJson
        self.isCardDeck = isCardDeck
        self.mapUniformWidth = mapUniformWidth
        self.mapCompact = mapCompact
        self.mapNodeShape = mapNodeShape
        self.mapBackgroundHex = HexColorValidator.normalize(mapBackgroundHex)
        self.mapShowNotes = mapShowNotes
        self.mapRainbowScheme = mapRainbowScheme
        self.mapBranchColorMode = mapBranchColorMode
        self.mapLayoutMode = mapLayoutMode
        self.mapLineFinish = mapLineFinish
        self.deletedAt = deletedAt
        self.isLocked = isLocked
    }

    public var mapRelations: [MindMapRelation] {
        get {
            guard let data = mapRelationsJson.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([MindMapRelation].self, from: data) else { return [] }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let str = String(data: data, encoding: .utf8) {
                mapRelationsJson = str
            } else {
                mapRelationsJson = "[]"
            }
        }
    }

    public var mapGroups: [MindMapGroup] {
        get {
            guard let data = mapGroupsJson.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([MindMapGroup].self, from: data) else { return [] }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let str = String(data: data, encoding: .utf8) {
                mapGroupsJson = str
            } else {
                mapGroupsJson = "[]"
            }
        }
    }

    /// Whether the effective canvas background (custom override or theme default) is dark.
    public var hasDarkCanvasBackground: Bool {
        if let hex = mapBackgroundHex, let customDark = HexColorValidator.isDark(hex) {
            return customDark
        }
        return mapTheme.isDarkTheme
    }
}

/// `outline_nodes` — the single source of truth for both outline and mind map.
public struct OutlineNode: Codable, Sendable, Hashable, Identifiable {
    public var id: RowID?
    public var documentID: RowID
    /// `nil` for top-level nodes of a document.
    public var parentID: RowID?
    /// Fractional index: inserting between two siblings never renumbers others.
    public var sortOrder: Double
    /// Main text. Supports light Markdown, `{{cN::answer::hint}}` clozes and `#tags`.
    public var content: String
    public var note: String?
    public var isCollapsed: Bool
    public var qaCardMode: QACardMode
    public var createdAt: Date
    public var updatedAt: Date
    // Formatting (schema v3 / v7)
    /// 0 = body (`T`), 1…4 = heading level (`H1`…`H4`).
    public var heading: Int
    public var textStyle: NodeTextStyle
    public var textColor: NodeColor?
    public var highlight: NodeColor?
    /// Task-style completion (rendered struck through and dimmed).
    public var isDone: Bool
    // XMind-style node properties (schema v5)
    /// Optional user-resized width in points (`nil` = automatic fit).
    public var customWidth: Int?
    /// Sequence numbering format displayed ahead of the node title.
    public var numbering: NodeNumbering
    /// Comma-separated `NodeMarker` identifiers.
    public var markers: String
    // Rich Anki HTML/CSS card template payload (schema v7)
    public var richFrontHTML: String?
    public var richBackHTML: String?
    public var richCSS: String?
    // Standalone preset card payload JSON (schema v9, used in `isCardDeck` standalone decks)
    public var cardTemplateJson: String?
    // Schema v12: node todo checkbox, hyperlink, and inline table grid
    public var isTodo: Bool
    public var linkURL: String?
    public var linkTitle: String?
    public var tableJson: String?

    public init(
        id: RowID? = nil,
        documentID: RowID,
        parentID: RowID? = nil,
        sortOrder: Double,
        content: String = "",
        note: String? = nil,
        isCollapsed: Bool = false,
        qaCardMode: QACardMode = .none,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        heading: Int = 0,
        textStyle: NodeTextStyle = [],
        textColor: NodeColor? = nil,
        highlight: NodeColor? = nil,
        isDone: Bool = false,
        customWidth: Int? = nil,
        numbering: NodeNumbering = .none,
        markers: String = "",
        richFrontHTML: String? = nil,
        richBackHTML: String? = nil,
        richCSS: String? = nil,
        cardTemplateJson: String? = nil,
        isTodo: Bool = false,
        linkURL: String? = nil,
        linkTitle: String? = nil,
        tableJson: String? = nil
    ) {
        self.id = id
        self.documentID = documentID
        self.parentID = parentID
        self.sortOrder = sortOrder
        self.content = content
        self.note = note
        self.isCollapsed = isCollapsed
        self.qaCardMode = qaCardMode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.heading = NodeHeading.clamp(heading)
        self.textStyle = textStyle
        self.textColor = textColor
        self.highlight = highlight
        self.isDone = isDone
        self.customWidth = customWidth.map(NodeWidth.clamp)
        self.numbering = numbering
        self.markers = markers
        self.richFrontHTML = richFrontHTML
        self.richBackHTML = richBackHTML
        self.richCSS = richCSS
        self.cardTemplateJson = cardTemplateJson
        self.isTodo = isTodo
        self.linkURL = linkURL
        self.linkTitle = linkTitle
        self.tableJson = tableJson
    }

    public var standaloneCardPayload: StandaloneCardPayload? {
        get { StandaloneCardPayload.decode(cardTemplateJson) }
        set { cardTemplateJson = newValue?.encodedJSON() }
    }

    public var nodeTable: MindMapNodeTable? {
        get { MindMapNodeTable.decode(tableJson) }
        set { tableJson = newValue?.encodedJSON() }
    }

    /// Clamped heading level (`0...4`, where `0` = body `T` and `1...4` = `H1`…`H4`).
    public var clampedHeading: Int {
        NodeHeading.clamp(heading)
    }

    /// Parsed XMind-style markers on this node.
    public var markerList: [NodeMarker] {
        get { NodeMarker.parse(markers) }
        set { markers = NodeMarker.encode(newValue) }
    }

    /// `true` when the node is a branch card (the node + its whole subtree).
    public var isBranchCard: Bool { qaCardMode == .children }

    /// `true` when the note contains visible text.
    public var hasNote: Bool {
        guard let note else { return false }
        return !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// `flashcards` — scheduling entity. Contains *no* text: front/back are
/// projected at render time from the referenced `OutlineNode`.
public struct Flashcard: Codable, Sendable, Hashable, Identifiable {
    public var id: RowID?
    public var documentID: RowID
    public var nodeID: RowID
    public var cardType: CardType
    /// `0` for Q&A cards, `N >= 1` for `{{cN::…}}` clozes.
    public var clozeIndex: Int
    public var isSuspended: Bool

    // Card organisation (schema v4)
    /// Bookmarked / favourite card.
    public var isStarred: Bool
    /// Category flag (0 = none, 1…7 = coloured flags compatible with Anki).
    public var flag: CardFlag
    /// Permanently familiar: excluded from future scheduled reviews until unmarked.
    public var isFamiliar: Bool
    /// Latest 3-tier user grade (`hard` / `normal` / `easy`), or `nil` if ungraded.
    public var lastGrade: CardGrade?

    // FSRS memory state
    public var state: CardState
    public var dueAt: Date
    public var stability: Double
    public var difficulty: Double
    public var elapsedDays: Int
    public var scheduledDays: Int
    /// Index into the (re)learning step list for short-term scheduling.
    public var learningSteps: Int
    public var reps: Int
    public var lapses: Int
    public var lastReviewAt: Date?
    public var createdAt: Date

    public init(
        id: RowID? = nil,
        documentID: RowID,
        nodeID: RowID,
        cardType: CardType,
        clozeIndex: Int,
        isSuspended: Bool = false,
        isStarred: Bool = false,
        flag: CardFlag = .none,
        isFamiliar: Bool = false,
        lastGrade: CardGrade? = nil,
        state: CardState = .new,
        dueAt: Date = .now,
        stability: Double = 0,
        difficulty: Double = 0,
        elapsedDays: Int = 0,
        scheduledDays: Int = 0,
        learningSteps: Int = 0,
        reps: Int = 0,
        lapses: Int = 0,
        lastReviewAt: Date? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.documentID = documentID
        self.nodeID = nodeID
        self.cardType = cardType
        self.clozeIndex = clozeIndex
        self.isSuspended = isSuspended
        self.isStarred = isStarred
        self.flag = flag
        self.isFamiliar = isFamiliar
        self.lastGrade = lastGrade
        self.state = state
        self.dueAt = dueAt
        self.stability = stability
        self.difficulty = difficulty
        self.elapsedDays = elapsedDays
        self.scheduledDays = scheduledDays
        self.learningSteps = learningSteps
        self.reps = reps
        self.lapses = lapses
        self.lastReviewAt = lastReviewAt
        self.createdAt = createdAt
    }

    /// Deterministic 3-tier classification ("困难", "一般", "简单") for every card,
    /// using explicit `lastGrade` when available and falling back to FSRS metrics.
    public var effectiveGrade: CardGrade {
        if let lastGrade { return lastGrade }
        if lapses >= 2 || difficulty >= 6.8 { return .hard }
        if isFamiliar || (state == .review && scheduledDays >= 21 && difficulty > 0 && difficulty <= 4.5) {
            return .easy
        }
        return .normal
    }
}

/// `review_logs` — append-only review history (feeds statistics & FSRS optimisation).
public struct ReviewLog: Codable, Sendable, Hashable, Identifiable {
    public var id: RowID?
    /// Becomes `nil` if the card is later deleted, so statistics keep their history.
    public var cardID: RowID?
    public var rating: Rating
    public var stateBefore: CardState
    public var stabilityBefore: Double
    public var difficultyBefore: Double
    public var elapsedDays: Int
    public var scheduledDays: Int
    public var reviewDurationMs: Int
    public var reviewedAt: Date

    public init(
        id: RowID? = nil,
        cardID: RowID?,
        rating: Rating,
        stateBefore: CardState,
        stabilityBefore: Double,
        difficultyBefore: Double,
        elapsedDays: Int,
        scheduledDays: Int,
        reviewDurationMs: Int,
        reviewedAt: Date = .now
    ) {
        self.id = id
        self.cardID = cardID
        self.rating = rating
        self.stateBefore = stateBefore
        self.stabilityBefore = stabilityBefore
        self.difficultyBefore = difficultyBefore
        self.elapsedDays = elapsedDays
        self.scheduledDays = scheduledDays
        self.reviewDurationMs = reviewDurationMs
        self.reviewedAt = reviewedAt
    }
}

/// `node_tags` — denormalised `#tag` index extracted from `content`/`note`.
public struct NodeTag: Codable, Sendable, Hashable {
    public var nodeID: RowID
    public var tag: String

    public init(nodeID: RowID, tag: String) {
        self.nodeID = nodeID
        self.tag = tag
    }
}

/// `media_assets` — files copied into the sandbox media directory (e.g. from `.apkg`).
public struct MediaAsset: Codable, Sendable, Hashable, Identifiable {
    public var id: RowID?
    public var filename: String
    public var sha1: String
    public var byteSize: Int
    public var createdAt: Date

    public init(id: RowID? = nil, filename: String, sha1: String, byteSize: Int, createdAt: Date = .now) {
        self.id = id
        self.filename = filename
        self.sha1 = sha1
        self.byteSize = byteSize
        self.createdAt = createdAt
    }
}
