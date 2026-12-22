import Foundation
import GRDB
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync

/// Options of `ApkgImporter.importPackage`.
public struct ApkgImportOptions: Sendable, Hashable {
    /// What to do with a note whose GUID is already linked to a node (`anki_note_links`).
    public enum DuplicatePolicy: String, Sendable, Hashable, CaseIterable {
        /// Rewrite the node's text / note / Q&A mode in place (its position is kept).
        case update
        /// Leave the existing node untouched and count the note as skipped.
        case skip
    }

    public var duplicatePolicy: DuplicatePolicy
    /// Import every card as new (and unsuspended), ignoring Anki progress.
    public var resetScheduling: Bool
    /// `true` (default): deck `A::B::C::…` → folder `A` / document `B` / chapter nodes `C › …`.
    /// `false`: every segment but the last becomes a nested folder; the last one the document.
    public var groupSubdecksAsChapters: Bool
    /// Copy media referenced by imported notes into the media directory.
    public var importMedia: Bool

    public init(
        duplicatePolicy: DuplicatePolicy = .update,
        resetScheduling: Bool = false,
        groupSubdecksAsChapters: Bool = true,
        importMedia: Bool = true
    ) {
        self.duplicatePolicy = duplicatePolicy
        self.resetScheduling = resetScheduling
        self.groupSubdecksAsChapters = groupSubdecksAsChapters
        self.importMedia = importMedia
    }
}

/// Summary of one import.
public struct ApkgImportReport: Sendable, Hashable {
    public var format: ApkgFormat
    /// Every document that received notes (newly created or reused by title).
    public var documentIDs: [RowID] = []
    public var documentsCreated = 0
    public var foldersCreated = 0
    /// Notes that produced a new outline node.
    public var notesImported = 0
    /// Notes whose GUID was already linked and whose node was updated in place.
    public var notesUpdated = 0
    /// Notes skipped as duplicates (`DuplicatePolicy.skip`) or because they were empty.
    public var notesSkipped = 0
    /// All outline nodes created (note nodes + chapter / breadcrumb / list-item nodes).
    public var nodesCreated = 0
    public var cardsCreated = 0
    /// Cards whose Anki progress (or suspension) was carried over.
    public var cardsWithProgress = 0
    public var mediaFilesCopied = 0
    /// Media already present in the library (same SHA-1) and reused instead of copied.
    public var mediaFilesReused = 0
    public var warnings: [String] = []

    public init(format: ApkgFormat) { self.format = format }
}

/// Imports Anki `.apkg` packages (every generation, see `ApkgPackage`) into the outline.
///
/// Mapping (see `docs/APKG_MAPPING.md`):
/// - deck `A::B::C` → folder `A` / document `B` / chapter node `C` (configurable);
/// - Cloze note types → node text = cloze field, note = other fields;
///   standard note types → text = sort field, note = other fields, `qa_card_mode = note`;
/// - Memtree's own `MindAnki Basic/Cloze` notes rebuild their outline position from the
///   `Breadcrumb` field and `qa_children` answers from the `<ul class="ma-children">` list;
/// - tags → trailing `#tags`; GUIDs → `anki_note_links` (re-import is idempotent);
/// - card progress → FSRS state of the matching card slot.
///
/// The whole import runs in one write transaction; media files written before a failure
/// are deleted again.
public struct ApkgImporter: Sendable {
    public let database: AppDatabase
    public let mediaDirectory: URL

    public init(database: AppDatabase, mediaDirectory: URL) {
        self.database = database
        self.mediaDirectory = mediaDirectory
    }

    @discardableResult
    public func importPackage(
        at url: URL,
        into folderID: RowID? = nil,
        options: ApkgImportOptions = .init(),
        now: Date = .now
    ) throws -> ApkgImportReport {
        let package = try ApkgPackage(contentsOf: url)
        defer { package.close() }
        let collection = try AnkiCollectionReader.read(at: package.collectionURL)
        let session = ImportSession(
            package: package, collection: collection, mediaDirectory: mediaDirectory,
            baseFolderID: folderID, options: options, now: now
        )
        do {
            return try database.writer.write { db in try session.run(db) }
        } catch {
            session.discardWrittenFiles()
            throw error
        }
    }
}

// MARK: - Session

/// Mutable state of one import (lives only for the duration of the write transaction).
final class ImportSession {
    enum NoteKind {
        case memtreeBasic, memtreeCloze, cloze, standard
    }

    struct ResolvedNote {
        var content: String
        var note: String?
        var qaMode: QACardMode
        var breadcrumb: [String]
        var childItems: [ListItem]
        var richFrontHTML: String?
        var richBackHTML: String?
        var richCSS: String?
    }

    /// One `<li>` of a branch-card answer (HTML text + nested items).
    struct ListItem: Equatable {
        var html: String
        var children: [ListItem] = []
    }

    struct ParentKey: Hashable {
        var document: RowID
        var parent: RowID?
    }

    let package: ApkgPackage
    let collection: AnkiCollection
    let mediaDirectory: URL
    let baseFolderID: RowID?
    let options: ApkgImportOptions
    let now: Date
    let fileManager = FileManager.default

    var report: ApkgImportReport
    var writtenFiles: [URL] = []
    var mediaRenames: [String: String] = [:]
    var salt: String?

    let cardsByNote: [Int64: [AnkiCard]]
    let notesByGuid: [String: AnkiNote]

    var documentsByDeckPath: [[String]: (document: RowID, chapters: [String])] = [:]
    var folderCache: [String: RowID] = [:]
    var loadedDocuments = Set<RowID>()
    /// Children of each parent: (match key, node id), in outline order.
    var childIndex: [ParentKey: [(key: String, id: RowID)]] = [:]
    var nextOrder: [ParentKey: Double] = [:]
    /// Structural nodes created by this import (breadcrumb / chapter / list-item nodes) that
    /// a later note with the same text may claim instead of creating a duplicate.
    var placeholders = Set<RowID>()

    init(package: ApkgPackage, collection: AnkiCollection, mediaDirectory: URL, baseFolderID: RowID?, options: ApkgImportOptions, now: Date) {
        self.package = package
        self.collection = collection
        self.mediaDirectory = mediaDirectory
        self.baseFolderID = baseFolderID
        self.options = options
        self.now = now
        report = ApkgImportReport(format: package.format)
        cardsByNote = collection.cardsByNote()
        notesByGuid = Dictionary(collection.notes.map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func discardWrittenFiles() {
        for url in writtenFiles { try? fileManager.removeItem(at: url) }
        writtenFiles.removeAll()
    }

    // MARK: Run

    func run(_ db: Database) throws -> ApkgImportReport {
        salt = try ApkgGUID.salt(db, create: false)
        let cardsBefore = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM flashcards") ?? 0

        if options.importMedia { try importMedia(db) }

        var warnedNotetypes = Set<Int64>()
        for note in collection.notes {
            guard let notetype = collection.notetypes[note.notetypeID] else {
                if warnedNotetypes.insert(note.notetypeID).inserted {
                    report.warnings.append("笔记类型 \(note.notetypeID) 缺失，相关笔记已跳过")
                }
                report.notesSkipped += 1
                continue
            }
            let kind = Self.kind(of: notetype)

            if kind == .memtreeCloze, note.guid.hasSuffix(ApkgGUID.clozeSuffix) {
                let baseGuid = String(note.guid.dropLast(ApkgGUID.clozeSuffix.count))
                if let base = notesByGuid[baseGuid], let baseType = collection.notetypes[base.notetypeID],
                   Self.kind(of: baseType) == .memtreeBasic {
                    continue // merged into its Basic note's unit
                }
                if let nodeID = try linkedNode(db, guid: baseGuid) {
                    try attachOrphanCloze(db, note: note, to: nodeID)
                    continue
                }
            }

            var secondary: AnkiNote?
            if kind == .memtreeBasic, let candidate = notesByGuid[note.guid + ApkgGUID.clozeSuffix],
               let type = collection.notetypes[candidate.notetypeID], Self.kind(of: type) == .memtreeCloze {
                secondary = candidate
            }
            try importUnit(db, primary: note, notetype: notetype, kind: kind, secondary: secondary)
        }

        let cardsAfter = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM flashcards") ?? 0
        report.cardsCreated = max(0, cardsAfter - cardsBefore)
        return report
    }

    static func kind(of notetype: AnkiNotetype) -> NoteKind {
        if notetype.name.hasPrefix("MindAnki Basic"), notetype.fieldNames == ["Front", "Back", "Breadcrumb"] {
            return .memtreeBasic
        }
        if notetype.name.hasPrefix("MindAnki Cloze"), notetype.fieldNames == ["Text", "Extra", "Breadcrumb"] {
            return .memtreeCloze
        }
        return notetype.kind == .cloze ? .cloze : .standard
    }

    // MARK: Units

    func importUnit(_ db: Database, primary: AnkiNote, notetype: AnkiNotetype, kind: NoteKind, secondary: AnkiNote?) throws {
        let isExternal = (kind == .standard || kind == .cloze)
        let primaryDeckPath = deckPath(for: primary)
        var resolved = resolve(primary, notetype: notetype, kind: kind, templateOrd: 0, deckPath: primaryDeckPath)
        if let secondary {
            // The Cloze twin holds the raw text (with markup); the Basic note the answer side.
            resolved.content = appendTags(secondary.tags, to: markdown(field(secondary, 0)))
        }
        if resolved.content.isEmpty, resolved.note == nil, resolved.childItems.isEmpty,
           resolved.richFrontHTML == nil, resolved.richBackHTML == nil {
            report.notesSkipped += 1
            report.warnings.append("空笔记已跳过（guid \(primary.guid)）")
            return
        }

        let allNoteCards = (cardsByNote[primary.id] ?? []).sorted { ($0.ord, $0.id) < ($1.ord, $1.id) }
        var primaryCards = allNoteCards.compactMap { card in slot(for: card, kind: kind).map { (card, $0) } }
        if let secondary {
            primaryCards += (cardsByNote[secondary.id] ?? []).map { ($0, $0.ord + 1) }
        }

        try upsertImportedUnit(
            db,
            guid: primary.guid,
            deckPath: primaryDeckPath,
            isCardDeck: isExternal,
            resolved: resolved,
            cards: primaryCards,
            countAsImportedNote: true
        )

        // External standard notes with multiple card templates (ord > 0, e.g. EN→CN + CN→EN):
        // import each non-empty additional template card so no reverse/multi-angle card is dropped.
        if kind == .standard {
            let extraCards = allNoteCards.filter { $0.ord > 0 }
            for extraCard in extraCards {
                let extraDeckPath = collection.decks[extraCard.homeDeckID]?.path ?? primaryDeckPath
                let extraResolved = resolve(primary, notetype: notetype, kind: kind, templateOrd: extraCard.ord, deckPath: extraDeckPath)
                guard extraResolved.richFrontHTML != nil || !extraResolved.content.isEmpty else { continue }
                try upsertImportedUnit(
                    db,
                    guid: "\(primary.guid)#ord\(extraCard.ord)",
                    deckPath: extraDeckPath,
                    isCardDeck: true,
                    resolved: extraResolved,
                    cards: [(extraCard, 0)],
                    countAsImportedNote: false
                )
            }
        }
    }

    private func upsertImportedUnit(
        _ db: Database,
        guid: String,
        deckPath: [String],
        isCardDeck: Bool,
        resolved: ResolvedNote,
        cards: [(AnkiCard, Int)],
        countAsImportedNote: Bool
    ) throws {
        if let existingID = try linkedNode(db, guid: guid) {
            guard options.duplicatePolicy == .update else {
                if countAsImportedNote { report.notesSkipped += 1 }
                return
            }
            guard var node = try OutlineNode.fetchOne(db, key: existingID) else { return }
            if node.content != resolved.content
                || node.note != resolved.note
                || node.qaCardMode != resolved.qaMode
                || node.richFrontHTML != resolved.richFrontHTML
                || node.richBackHTML != resolved.richBackHTML
                || node.richCSS != resolved.richCSS {
                node.content = resolved.content
                node.note = resolved.note
                node.qaCardMode = resolved.qaMode
                node.richFrontHTML = resolved.richFrontHTML
                node.richBackHTML = resolved.richBackHTML
                node.richCSS = resolved.richCSS
                node.updatedAt = now
                try node.update(db)
                try CardSync.afterEdit(db, node: node, now: now)
            }
            if countAsImportedNote { report.notesUpdated += 1 }
            remember(documentID: node.documentID)
            try applyScheduling(db, nodeID: existingID, cards: cards, onlyIfNew: true)
            return
        }

        let (documentID, chapters) = try document(db, for: deckPath, isCardDeck: isCardDeck)
        var parent: RowID?
        for segment in chapters + resolved.breadcrumb {
            parent = try ensureStructuralNode(db, document: documentID, parent: parent, content: segment)
        }
        let nodeID = try placeNoteNode(db, document: documentID, parent: parent, resolved: resolved, allowClaimPlaceholder: !isCardDeck)
        try db.execute(
            sql: "INSERT INTO anki_note_links(node_id, anki_guid, imported_at) VALUES (?, ?, ?)",
            arguments: [nodeID, guid, now.timeIntervalSince1970]
        )
        if resolved.qaMode == .children {
            try createListChildren(db, document: documentID, parent: nodeID, items: resolved.childItems)
        }
        if countAsImportedNote { report.notesImported += 1 }
        try applyScheduling(db, nodeID: nodeID, cards: cards, onlyIfNew: false)
    }

    /// A `…:cloze` Memtree note whose Basic twin is not in this package but whose node is
    /// already in the library: only the text (cloze markup) is refreshed.
    func attachOrphanCloze(_ db: Database, note: AnkiNote, to nodeID: RowID) throws {
        guard options.duplicatePolicy == .update else {
            report.notesSkipped += 1
            return
        }
        guard var node = try OutlineNode.fetchOne(db, key: nodeID) else { return }
        let content = appendTags(note.tags, to: markdown(field(note, 0)))
        if node.content != content {
            node.content = content
            node.updatedAt = now
            try node.update(db)
            try CardSync.afterEdit(db, node: node, now: now)
        }
        report.notesUpdated += 1
        remember(documentID: node.documentID)
        let cards = (cardsByNote[note.id] ?? []).map { ($0, $0.ord + 1) }
        try applyScheduling(db, nodeID: nodeID, cards: cards, onlyIfNew: true)
    }

    /// Card slot (`flashcards.cloze_index`) an Anki card maps onto.
    func slot(for card: AnkiCard, kind: NoteKind) -> Int? {
        switch kind {
        case .cloze, .memtreeCloze: card.ord + 1
        case .standard, .memtreeBasic: card.ord == 0 ? 0 : nil
        }
    }

    // MARK: Field mapping

    func field(_ note: AnkiNote, _ index: Int) -> String {
        note.fields.indices.contains(index) ? note.fields[index] : ""
    }

    func markdown(_ html: String) -> String {
        let text = AnkiHTML.toMarkdown(html)
        return mediaRenames.isEmpty ? text : AnkiHTML.rewriteMediaReferences(inMarkdown: text, renames: mediaRenames)
    }

    func resolve(
        _ note: AnkiNote,
        notetype: AnkiNotetype,
        kind: NoteKind,
        templateOrd: Int = 0,
        deckPath: [String] = []
    ) -> ResolvedNote {
        switch kind {
        case .memtreeBasic:
            let back = field(note, 1)
            var noteText: String?
            var qaMode = QACardMode.note
            var children: [ListItem] = []
            if let list = Self.parseChildrenList(back) {
                qaMode = .children
                func convert(_ items: [ListItem]) -> [ListItem] {
                    items.compactMap { item in
                        let text = markdown(item.html)
                        let kids = convert(item.children)
                        return text.isEmpty && kids.isEmpty ? nil : ListItem(html: text, children: kids)
                    }
                }
                children = convert(list.items)
                noteText = markdown(list.remainder).nilIfEmpty
            } else {
                noteText = markdown(back).nilIfEmpty
            }
            return ResolvedNote(
                content: appendTags(note.tags, to: markdown(field(note, 0))),
                note: noteText, qaMode: qaMode,
                breadcrumb: Self.breadcrumbSegments(field(note, 2)), childItems: children
            )
        case .memtreeCloze:
            return ResolvedNote(
                content: appendTags(note.tags, to: markdown(field(note, 0))),
                note: markdown(field(note, 1)).nilIfEmpty, qaMode: .none,
                breadcrumb: Self.breadcrumbSegments(field(note, 2)), childItems: []
            )
        case .cloze:
            let textIndex = note.fields.firstIndex(where: ClozeParser.containsCloze) ?? 0
            let rest = note.fields.indices.filter { $0 != textIndex }.map { markdown(note.fields[$0]) }.filter { !$0.isEmpty }
            let rendered = AnkiTemplateRenderer.render(
                note: note,
                notetype: notetype,
                templateOrd: 0,
                deckPath: deckPath,
                mediaRenames: mediaRenames
            )
            return ResolvedNote(
                content: appendTags(note.tags, to: markdown(field(note, textIndex))),
                note: rest.isEmpty ? nil : rest.joined(separator: "\n\n"), qaMode: .none,
                breadcrumb: [], childItems: [],
                richFrontHTML: rendered?.frontHTML.nilIfEmpty,
                richBackHTML: rendered?.backHTML.nilIfEmpty,
                richCSS: rendered?.css.nilIfEmpty
            )
        case .standard:
            let rendered = AnkiTemplateRenderer.render(
                note: note,
                notetype: notetype,
                templateOrd: templateOrd,
                deckPath: deckPath,
                mediaRenames: mediaRenames
            )
            let converted = note.fields.map(markdown)
            var frontIndex = converted.indices.contains(notetype.sortFieldIndex) ? notetype.sortFieldIndex : 0
            if converted.indices.contains(frontIndex), converted[frontIndex].isEmpty,
               let firstNonEmpty = converted.firstIndex(where: { !$0.isEmpty }) {
                frontIndex = firstNonEmpty
            }
            let front: String
            let noteText: String?
            if templateOrd > 0, let rendered {
                front = markdown(rendered.frontHTML)
                noteText = markdown(rendered.backHTML).nilIfEmpty
            } else {
                front = converted.indices.contains(frontIndex) ? converted[frontIndex] : ""
                let rest = converted.indices.filter { $0 != frontIndex }.map { converted[$0] }.filter { !$0.isEmpty }
                noteText = rest.isEmpty ? nil : rest.joined(separator: "\n\n")
            }
            return ResolvedNote(
                content: appendTags(note.tags, to: front),
                note: noteText, qaMode: .note,
                breadcrumb: [], childItems: [],
                richFrontHTML: rendered?.frontHTML.nilIfEmpty,
                richBackHTML: rendered?.backHTML.nilIfEmpty,
                richCSS: rendered?.css.nilIfEmpty
            )
        }
    }

    func appendTags(_ tags: [String], to content: String) -> String {
        var seen = Set(TagParser.tags(in: content).map { $0.lowercased() })
        let extra = tags.compactMap(AnkiHTML.memtreeTag(fromAnki:)).filter { seen.insert($0.lowercased()).inserted }
        guard !extra.isEmpty else { return content }
        let suffix = extra.map { "#" + $0 }.joined(separator: " ")
        return content.isEmpty ? suffix : content + " " + suffix
    }

    /// `A › B › C` (HTML) → `["A", "B", "C"]` (Markdown).
    static func breadcrumbSegments(_ html: String) -> [String] {
        AnkiHTML.toMarkdown(html)
            .components(separatedBy: ApkgExporter.breadcrumbSeparator.trimmingCharacters(in: .whitespaces))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Splits a Memtree branch-card answer into (nested) list items and the trailing note HTML.
    static func parseChildrenList(_ html: String) -> (items: [ListItem], remainder: String)? {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        let open = "<ul class=\"\(ApkgExporter.childrenListClass)\">"
        guard trimmed.hasPrefix(open) else { return nil }
        var cursor = trimmed.index(trimmed.startIndex, offsetBy: open.count)
        let items = parseList(trimmed, cursor: &cursor)
        return (items, String(trimmed[cursor...]))
    }

    /// Parses `<li>` items until the matching `</ul>` (consumed). `cursor` starts
    /// just after the opening `<ul …>`.
    private static func parseList(_ s: String, cursor: inout String.Index) -> [ListItem] {
        var items: [ListItem] = []
        while cursor < s.endIndex {
            guard let tag = s.range(of: "<", range: cursor..<s.endIndex) else { cursor = s.endIndex; break }
            let name = tagName(s, at: tag.lowerBound)
            if name == "/ul" {
                cursor = tagEnd(s, from: tag.lowerBound)
                return items
            }
            if name == "li" {
                cursor = tagEnd(s, from: tag.lowerBound)
                items.append(parseItem(s, cursor: &cursor))
            } else {
                cursor = tagEnd(s, from: tag.lowerBound)
            }
        }
        return items
    }

    /// Parses one `<li>` body (text + optional nested `<ul>`) through its `</li>`.
    private static func parseItem(_ s: String, cursor: inout String.Index) -> ListItem {
        var item = ListItem(html: "")
        var text = ""
        while cursor < s.endIndex {
            guard let tag = s.range(of: "<", range: cursor..<s.endIndex) else {
                text += s[cursor...]
                cursor = s.endIndex
                break
            }
            let name = tagName(s, at: tag.lowerBound)
            switch name {
            case "/li":
                text += s[cursor..<tag.lowerBound]
                cursor = tagEnd(s, from: tag.lowerBound)
                item.html = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return item
            case "ul", "ol":
                text += s[cursor..<tag.lowerBound]
                cursor = tagEnd(s, from: tag.lowerBound)
                item.children += parseList(s, cursor: &cursor)
            case "li", "/ul", "/ol":
                // Unclosed <li>: let the caller handle the next tag.
                text += s[cursor..<tag.lowerBound]
                cursor = tag.lowerBound
                item.html = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if name == "/ol" { cursor = tagEnd(s, from: tag.lowerBound) }
                return item
            default:
                let end = tagEnd(s, from: tag.lowerBound)
                text += s[cursor..<end]
                cursor = end
            }
        }
        item.html = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return item
    }

    /// Lower-cased tag name at `index` (pointing at `<`), e.g. `li`, `/ul`.
    private static func tagName(_ s: String, at index: String.Index) -> String {
        var name = ""
        var i = s.index(after: index)
        while i < s.endIndex {
            let c = s[i]
            if c == ">" || c == " " || c == "\t" || c == "\n" || (c == "/" && !name.isEmpty) { break }
            name.append(c)
            i = s.index(after: i)
        }
        return name.lowercased()
    }

    private static func tagEnd(_ s: String, from index: String.Index) -> String.Index {
        s.range(of: ">", range: index..<s.endIndex)?.upperBound ?? s.endIndex
    }

    // MARK: Links

    func linkedNode(_ db: Database, guid: String) throws -> RowID? {
        if let id = try RowID.fetchOne(db, sql: "SELECT node_id FROM anki_note_links WHERE anki_guid = ?", arguments: [guid]) {
            return id
        }
        // A note this library exported itself (derived GUID) — link it on the fly.
        guard let salt, let nodeID = ApkgGUID.nodeID(fromDerived: guid, salt: salt),
              try OutlineNode.exists(db, key: nodeID) else { return nil }
        let hasLink = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM anki_note_links WHERE node_id = ?)", arguments: [nodeID]) ?? false
        if !hasLink {
            try db.execute(
                sql: "INSERT INTO anki_note_links(node_id, anki_guid, imported_at) VALUES (?, ?, ?)",
                arguments: [nodeID, guid, now.timeIntervalSince1970]
            )
        }
        return nodeID
    }

    // MARK: Decks → folders / documents

    func deckPath(for note: AnkiNote) -> [String] {
        let cards = (cardsByNote[note.id] ?? []).sorted { ($0.ord, $0.id) < ($1.ord, $1.id) }
        for card in cards {
            if let deck = collection.decks[card.homeDeckID], !deck.isFiltered { return deck.path }
        }
        if let card = cards.first, let deck = collection.decks[card.homeDeckID] { return deck.path }
        return collection.decks[1]?.path ?? ["Default"]
    }

    func document(_ db: Database, for path: [String], isCardDeck: Bool) throws -> (RowID, [String]) {
        if let cached = documentsByDeckPath[path] { return (cached.document, cached.chapters) }
        let segments = path.isEmpty ? ["Default"] : path
        var folderID = baseFolderID
        let title: String
        let chapters: [String]
        if options.groupSubdecksAsChapters {
            if segments.count == 1 {
                title = segments[0]
                chapters = []
            } else {
                folderID = try folder(db, named: segments[0], parent: folderID)
                title = segments[1]
                chapters = Array(segments.dropFirst(2))
            }
        } else {
            for name in segments.dropLast() { folderID = try folder(db, named: name, parent: folderID) }
            title = segments[segments.count - 1]
            chapters = []
        }

        let documentID: RowID
        if let existing = try RowID.fetchOne(
            db, sql: "SELECT id FROM documents WHERE folder_id IS ? AND title = ? ORDER BY sort_order, id LIMIT 1",
            arguments: [folderID, title]
        ) {
            documentID = existing
            try loadIndex(db, document: existing)
        } else {
            let order = (try Double.fetchOne(db, sql: "SELECT MAX(sort_order) FROM documents WHERE folder_id IS ?", arguments: [folderID]) ?? 0) + 1
            var doc = Document(
                folderID: folderID,
                title: title,
                sortOrder: order,
                createdAt: now,
                updatedAt: now,
                isCardDeck: isCardDeck
            )
            try doc.insert(db)
            documentID = doc.id!
            loadedDocuments.insert(documentID)
            report.documentsCreated += 1
        }
        remember(documentID: documentID)
        documentsByDeckPath[path] = (documentID, chapters)
        return (documentID, chapters)
    }

    func folder(_ db: Database, named name: String, parent: RowID?) throws -> RowID {
        let cacheKey = "\(parent.map(String.init) ?? "-")/\(name)"
        if let id = folderCache[cacheKey] { return id }
        let id: RowID
        if let existing = try RowID.fetchOne(
            db, sql: "SELECT id FROM folders WHERE parent_id IS ? AND name = ? ORDER BY sort_order, id LIMIT 1",
            arguments: [parent, name]
        ) {
            id = existing
        } else {
            let order = (try Double.fetchOne(db, sql: "SELECT MAX(sort_order) FROM folders WHERE parent_id IS ?", arguments: [parent]) ?? 0) + 1
            var folder = Folder(parentID: parent, name: name, sortOrder: order, createdAt: now)
            try folder.insert(db)
            id = folder.id!
            report.foldersCreated += 1
        }
        folderCache[cacheKey] = id
        return id
    }

    func remember(documentID: RowID) {
        if !report.documentIDs.contains(documentID) { report.documentIDs.append(documentID) }
    }

    // MARK: Outline placement

    func loadIndex(_ db: Database, document: RowID) throws {
        guard loadedDocuments.insert(document).inserted else { return }
        for node in try OutlineRepository.nodes(db, documentID: document) {
            guard let id = node.id else { continue }
            let key = ParentKey(document: document, parent: node.parentID)
            childIndex[key, default: []].append((AnkiHTML.matchKey(node.content), id))
            nextOrder[key] = max(nextOrder[key] ?? 1, node.sortOrder + 1)
        }
    }

    func insertNode(
        _ db: Database,
        document: RowID,
        parent: RowID?,
        content: String,
        note: String?,
        qaMode: QACardMode,
        richFrontHTML: String? = nil,
        richBackHTML: String? = nil,
        richCSS: String? = nil
    ) throws -> RowID {
        let key = ParentKey(document: document, parent: parent)
        let order = nextOrder[key] ?? 1
        nextOrder[key] = order + 1
        var node = OutlineNode(
            documentID: document, parentID: parent, sortOrder: order,
            content: content, note: note, qaCardMode: qaMode,
            createdAt: now, updatedAt: now,
            richFrontHTML: richFrontHTML,
            richBackHTML: richBackHTML,
            richCSS: richCSS
        )
        try node.insert(db)
        try CardSync.afterEdit(db, node: node, now: now)
        let id = node.id!
        childIndex[key, default: []].append((AnkiHTML.matchKey(content), id))
        report.nodesCreated += 1
        return id
    }

    /// Finds (by normalised text) or creates a structural node under `parent`.
    func ensureStructuralNode(_ db: Database, document: RowID, parent: RowID?, content: String) throws -> RowID {
        let key = AnkiHTML.matchKey(content)
        if let existing = childIndex[ParentKey(document: document, parent: parent)]?.first(where: { $0.key == key }) {
            return existing.id
        }
        let id = try insertNode(db, document: document, parent: parent, content: content, note: nil, qaMode: .none)
        placeholders.insert(id)
        return id
    }

    /// Creates the note's node, or claims a structural placeholder with the same text
    /// (created earlier from a breadcrumb or a `qa_children` list).
    func placeNoteNode(
        _ db: Database,
        document: RowID,
        parent: RowID?,
        resolved: ResolvedNote,
        allowClaimPlaceholder: Bool = true
    ) throws -> RowID {
        let key = AnkiHTML.matchKey(resolved.content)
        if allowClaimPlaceholder,
           !key.isEmpty,
           let candidate = childIndex[ParentKey(document: document, parent: parent)]?
            .first(where: { $0.key == key && placeholders.contains($0.id) }),
           var node = try OutlineNode.fetchOne(db, key: candidate.id) {
            placeholders.remove(candidate.id)
            node.content = resolved.content
            node.note = resolved.note
            node.qaCardMode = resolved.qaMode
            node.richFrontHTML = resolved.richFrontHTML
            node.richBackHTML = resolved.richBackHTML
            node.richCSS = resolved.richCSS
            node.updatedAt = now
            try node.update(db)
            try CardSync.afterEdit(db, node: node, now: now)
            return candidate.id
        }
        return try insertNode(
            db,
            document: document,
            parent: parent,
            content: resolved.content,
            note: resolved.note,
            qaMode: resolved.qaMode,
            richFrontHTML: resolved.richFrontHTML,
            richBackHTML: resolved.richBackHTML,
            richCSS: resolved.richCSS
        )
    }

    /// Subtree of a branch card, reusing existing children with the same text.
    func createListChildren(_ db: Database, document: RowID, parent: RowID, items: [ListItem]) throws {
        var used = Set<RowID>()
        for item in items {
            let key = AnkiHTML.matchKey(item.html)
            let id: RowID
            if let existing = childIndex[ParentKey(document: document, parent: parent)]?
                .first(where: { $0.key == key && !used.contains($0.id) }) {
                id = existing.id
            } else {
                id = try insertNode(db, document: document, parent: parent, content: item.html, note: nil, qaMode: .none)
                placeholders.insert(id)
            }
            used.insert(id)
            if !item.children.isEmpty {
                try createListChildren(db, document: document, parent: id, items: item.children)
            }
        }
    }

    // MARK: Scheduling

    func applyScheduling(_ db: Database, nodeID: RowID, cards: [(AnkiCard, Int)], onlyIfNew: Bool) throws {
        guard !options.resetScheduling else { return }
        for (ankiCard, slot) in cards {
            guard var card = try Flashcard
                .filter(Column("node_id") == nodeID && Column("cloze_index") == slot)
                .fetchOne(db) else { continue }
            if onlyIfNew, card.state != .new || card.reps > 0 { continue }
            let changed = Self.apply(ankiCard, to: &card, collectionCreated: collection.createdAt, now: now)
            if changed {
                try card.update(db)
                report.cardsWithProgress += 1
            }
        }
    }

    /// Maps Anki progress onto an FSRS card. Returns false when there was nothing to carry over.
    static func apply(_ anki: AnkiCard, to card: inout Flashcard, collectionCreated: Date, now: Date) -> Bool {
        card.isSuspended = anki.queue == .suspended
        card.flag = CardFlag(ankiFlags: anki.flags)
        card.reps = max(0, anki.reps)
        card.lapses = max(0, anki.lapses)
        let due = anki.dueDate(collectionCreated: collectionCreated) ?? now
        let memory = anki.memoryState
        func difficulty(fallback: Double) -> Double {
            let d = memory?.difficulty ?? (anki.easeFactor > 0 ? AnkiSchedulingMap.difficulty(fromEase: anki.easeFactor) : fallback)
            return min(max(d, 1), 10)
        }

        switch anki.type {
        case .new:
            card.state = .new
            card.dueAt = now
            card.stability = 0
            card.difficulty = 0
            card.scheduledDays = 0
            card.elapsedDays = 0
            card.lastReviewAt = nil
            return card.isSuspended || card.flag != .none || card.reps > 0
        case .review:
            let interval = max(anki.interval, 1)
            card.state = .review
            card.dueAt = due
            card.stability = max(memory?.stability ?? Double(interval), 0.01)
            card.difficulty = difficulty(fallback: AnkiSchedulingMap.initialGoodDifficulty)
            card.scheduledDays = interval
            card.lastReviewAt = min(due.addingTimeInterval(-Double(interval) * 86_400), now)
        case .learning:
            card.state = .learning
            card.dueAt = due
            card.stability = max(memory?.stability ?? AnkiSchedulingMap.initialGoodStability, 0.01)
            card.difficulty = difficulty(fallback: AnkiSchedulingMap.initialGoodDifficulty)
            card.scheduledDays = 0
            card.lastReviewAt = min(due, now)
        case .relearning:
            card.state = .relearning
            card.dueAt = due
            card.stability = max(memory?.stability ?? Double(max(anki.interval, 1)), 0.01)
            card.difficulty = difficulty(fallback: AnkiSchedulingMap.initialGoodDifficulty)
            card.scheduledDays = 0
            card.lastReviewAt = min(due, now)
        }
        card.elapsedDays = 0
        card.learningSteps = 0
        return true
    }

    // MARK: Media

    func importMedia(_ db: Database) throws {
        var referenced = Set<String>()
        for note in collection.notes {
            for field in note.fields { referenced.formUnion(AnkiHTML.mediaReferences(inHTML: field)) }
        }
        let available = Dictionary(package.media.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })
        let missing = referenced.filter { available[$0] == nil }
        if !missing.isEmpty {
            report.warnings.append("包内缺少 \(missing.count) 个被引用的媒体文件：\(missing.sorted().prefix(5).joined(separator: "、"))")
        }
        let wanted = package.media.filter { referenced.contains($0.filename) }
        guard !wanted.isEmpty else { return }

        try fileManager.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        var takenNames = Set(try String.fetchAll(db, sql: "SELECT filename FROM media_assets"))
        for entry in wanted {
            guard ApkgPackage.isSafeFilename(entry.filename) else {
                report.warnings.append("已忽略不安全的媒体文件名：\(entry.filename)")
                continue
            }
            let data = try package.data(for: entry)
            let sha1 = SHA1.hexDigest(Array(data))
            if let existing = try String.fetchOne(db, sql: "SELECT filename FROM media_assets WHERE sha1 = ? ORDER BY id", arguments: [sha1]),
               fileManager.fileExists(atPath: mediaDirectory.appendingPathComponent(existing).path) {
                if existing != entry.filename { mediaRenames[entry.filename] = existing }
                report.mediaFilesReused += 1
                continue
            }
            let name = uniqueFilename(entry.filename, taken: takenNames)
            let target = mediaDirectory.appendingPathComponent(name)
            try data.write(to: target, options: .atomic)
            writtenFiles.append(target)
            takenNames.insert(name)
            var asset = MediaAsset(filename: name, sha1: sha1, byteSize: data.count, createdAt: now)
            try asset.insert(db)
            if name != entry.filename { mediaRenames[entry.filename] = name }
            report.mediaFilesCopied += 1
        }
    }

    /// `photo.png` → `photo-1.png`, `photo-2.png`, … until neither the database nor the
    /// media directory knows the name.
    func uniqueFilename(_ name: String, taken: Set<String>) -> String {
        func isFree(_ candidate: String) -> Bool {
            !taken.contains(candidate) && !fileManager.fileExists(atPath: mediaDirectory.appendingPathComponent(candidate).path)
        }
        if isFree(name) { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? name : ns.deletingPathExtension
        var n = 1
        while true {
            let candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
            if isFree(candidate) { return candidate }
            n += 1
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
