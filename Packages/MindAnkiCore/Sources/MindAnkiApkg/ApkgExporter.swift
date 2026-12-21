import Foundation
import GRDB
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import ZIPFoundation

/// Options of `ApkgExporter.export`.
public struct ApkgExportOptions: Sendable, Hashable {
    /// Write FSRS progress as Anki card state (`type/queue/due/ivl/factor`) plus
    /// `cards.data = {"s","d"}`. When `false`, every card is exported as new.
    public var includeScheduling: Bool
    /// Bundle files referenced by `![](…)` / `[sound:…]` from the media directory.
    public var includeMedia: Bool

    public init(includeScheduling: Bool = true, includeMedia: Bool = true) {
        self.includeScheduling = includeScheduling
        self.includeMedia = includeMedia
    }
}

/// Summary of one export.
public struct ApkgExportReport: Sendable, Hashable {
    /// Deck names written (one per document, parents excluded).
    public var decks: [String] = []
    public var notes = 0
    public var cards = 0
    public var mediaFiles = 0
    /// Referenced media files that were not found in the media directory.
    public var missingMedia: [String] = []
    public var warnings: [String] = []

    public init() {}
}

public enum ApkgExportError: Error, Sendable, Equatable, CustomStringConvertible {
    case noDocuments
    case documentNotFound(RowID)

    public var description: String {
        switch self {
        case .noDocuments: "没有选择要导出的文档"
        case let .documentNotFound(id): "文档 \(id) 不存在"
        }
    }
}

/// Writes documents as a legacy (schema 11) Anki package that every Anki client imports:
/// `collection.anki21` + identical `collection.anki2`, a JSON `media` map and numbered media files.
///
/// - One deck per document, named `Folder::Sub::Document`.
/// - Q&A nodes → `MindAnki Basic` (Front / Back / Breadcrumb); `qa_children` answers become
///   `<ul class="ma-children">`. Nodes with clozes → `MindAnki Cloze` (Text / Extra / Breadcrumb).
///   A node that is both exports two notes (`guid` and `guid:cloze`).
/// - `#tags` move from the fields into `notes.tags` (`/` → `::`).
/// - Nodes without cards are not exported as notes; they survive as breadcrumb segments of
///   their descendants (and as list items of `qa_children` cards), which the importer uses
///   to rebuild the hierarchy.
public struct ApkgExporter: Sendable {
    public static let breadcrumbSeparator = " › "
    public static let childrenListClass = "ma-children"
    public static let noteBlockClass = "ma-note"

    public let database: AppDatabase
    /// Directory holding the library's media files (`AppPaths.mediaDirectory()`); `nil` disables media.
    public let mediaDirectory: URL?

    public init(database: AppDatabase, mediaDirectory: URL? = nil) {
        self.database = database
        self.mediaDirectory = mediaDirectory
    }

    @discardableResult
    public func export(
        documentIDs: [RowID],
        to url: URL,
        options: ApkgExportOptions = .init(),
        now: Date = .now
    ) throws -> ApkgExportReport {
        guard !documentIDs.isEmpty else { throw ApkgExportError.noDocuments }
        let salt = try database.writer.write { db in try ApkgGUID.salt(db, create: true)! }
        let snapshots = try database.reader.read { db in
            try documentIDs.map { try DocumentSnapshot.load(db, documentID: $0) }
        }

        var builder = CollectionBuilder(salt: salt, options: options, now: now)
        for snapshot in snapshots { try builder.add(snapshot) }

        var report = builder.report
        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("apkg-export-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: work) }

        // Media
        var mediaFiles: [(index: Int, name: String, url: URL)] = []
        if options.includeMedia, let mediaDirectory {
            for name in builder.mediaReferences {
                let fileURL = mediaDirectory.appendingPathComponent(name)
                guard ApkgPackage.isSafeFilename(name), fileManager.fileExists(atPath: fileURL.path) else {
                    report.missingMedia.append(name)
                    continue
                }
                mediaFiles.append((mediaFiles.count, name, fileURL))
            }
        } else if options.includeMedia, !builder.mediaReferences.isEmpty {
            report.missingMedia = builder.mediaReferences
        }
        report.mediaFiles = mediaFiles.count

        // Collection
        let collectionURL = work.appendingPathComponent("collection.anki21")
        try builder.write(to: collectionURL)
        report.cards = builder.report.cards
        let collectionData = try Data(contentsOf: collectionURL)

        var manifest: [String: String] = [:]
        for file in mediaFiles { manifest[String(file.index)] = file.name }
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])

        // ZIP (written next to the scratch files, then moved into place)
        let zipURL = work.appendingPathComponent("package.apkg")
        let archive: Archive
        do {
            archive = try Archive(url: zipURL, accessMode: .create)
        } catch {
            throw ApkgError.notAZipArchive
        }
        try Self.add(collectionData, named: AnkiSchema.Entry.collectionAnki21, to: archive)
        try Self.add(collectionData, named: AnkiSchema.Entry.collectionAnki2, to: archive)
        try Self.add(manifestData, named: AnkiSchema.Entry.media, to: archive)
        for file in mediaFiles {
            try Self.add(try Data(contentsOf: file.url), named: String(file.index), to: archive, compress: false)
        }

        if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.moveItem(at: zipURL, to: url)
        return report
    }

    private static func add(_ data: Data, named name: String, to archive: Archive, compress: Bool = true) throws {
        try archive.addEntry(
            with: name, type: .file, uncompressedSize: Int64(data.count),
            compressionMethod: compress ? .deflate : .none
        ) { position, size in
            data.subdata(in: Int(position)..<Int(position) + size)
        }
    }
}

// MARK: - Snapshot

/// Everything the exporter needs from one document, read in a single transaction.
struct DocumentSnapshot {
    var document: Document
    var folderPath: [String]
    var tree: OutlineTree
    var cardsByNode: [RowID: [Flashcard]]
    var links: [RowID: String]

    static func load(_ db: Database, documentID: RowID) throws -> DocumentSnapshot {
        guard let document = try Document.fetchOne(db, key: documentID) else {
            throw ApkgExportError.documentNotFound(documentID)
        }
        var folderPath: [String] = []
        var folderID = document.folderID
        var guardCount = 0
        while let id = folderID, guardCount < 1_000, let folder = try Folder.fetchOne(db, key: id) {
            folderPath.insert(folder.name, at: 0)
            folderID = folder.parentID
            guardCount += 1
        }
        let nodes = try OutlineRepository.nodes(db, documentID: documentID)
        let cards = try Flashcard.filter(Column("document_id") == documentID).order(Column("node_id"), Column("cloze_index")).fetchAll(db)
        var links: [RowID: String] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT l.node_id, l.anki_guid FROM anki_note_links l
            JOIN outline_nodes n ON n.id = l.node_id WHERE n.document_id = ?
            """, arguments: [documentID]) {
            links[row["node_id"]] = row["anki_guid"]
        }
        return DocumentSnapshot(
            document: document, folderPath: folderPath, tree: OutlineTree(nodes: nodes),
            cardsByNode: Dictionary(grouping: cards, by: \.nodeID), links: links
        )
    }
}

// MARK: - Collection builder

struct CollectionBuilder {
    struct Note {
        var id: Int64
        var guid: String
        var modelID: Int64
        var fields: [String]
        var tags: [String]
        var modified: Int64
    }

    struct Card {
        var id: Int64
        var noteID: Int64
        var deckID: Int64
        var ord: Int
        var type: AnkiSchema.CardType
        var queue: AnkiSchema.CardQueue
        var due: Int64
        var interval: Int
        var factor: Int
        var reps: Int
        var lapses: Int
        var left: Int
        var flags: Int = 0
        var data: String
    }

    struct Deck {
        var id: Int64
        var name: String
    }

    struct PendingCard {
        var noteIndex: Int
        var deckID: Int64
        var ord: Int
        var flashcard: Flashcard?
    }

    let salt: String
    let options: ApkgExportOptions
    let now: Date
    let baseID: Int64

    var report = ApkgExportReport()
    var notes: [Note] = []
    var pendingCards: [PendingCard] = []
    var decks: [Deck] = []
    var deckIDsByName: [String: Int64] = [:]
    var mediaReferences: [String] = []
    private var seenMedia = Set<String>()
    private var usedGuids = Set<String>()
    var tagRegistry = Set<String>()

    init(salt: String, options: ApkgExportOptions, now: Date) {
        self.salt = salt
        self.options = options
        self.now = now
        baseID = Int64((now.timeIntervalSince1970 * 1000).rounded())
    }

    // MARK: Notes

    mutating func add(_ snapshot: DocumentSnapshot) throws {
        let deckID = deck(named: deckName(for: snapshot))
        let tree = snapshot.tree
        var stack = tree.roots.reversed() as [RowID]
        while let id = stack.popLast() {
            stack.append(contentsOf: tree.children(of: id).reversed())
            guard let node = tree[id] else { continue }
            try addNotes(for: node, in: snapshot, deckID: deckID)
        }
    }

    private mutating func addNotes(for node: OutlineNode, in snapshot: DocumentSnapshot, deckID: Int64) throws {
        guard let nodeID = node.id else { return }
        let clozeIndices = ClozeParser.indices(in: node.content)
        let isQA = node.qaCardMode != .none
        guard isQA || !clozeIndices.isEmpty else { return }

        let tree = snapshot.tree
        let cards = Dictionary((snapshot.cardsByNode[nodeID] ?? []).map { ($0.clozeIndex, $0) }, uniquingKeysWith: { first, _ in first })
        let baseGuid = snapshot.links[nodeID] ?? ApkgGUID.derived(nodeID: nodeID, salt: salt)
        let tags = TagParser.tags(content: node.content, note: node.note).map(AnkiHTML.ankiTag(fromMemtree:))
        tagRegistry.formUnion(tags)
        let content = AnkiHTML.stripTags(node.content)
        let noteText = AnkiHTML.stripTags(node.note ?? "")
        let breadcrumb = tree.ancestors(of: nodeID)
            .compactMap { tree[$0] }
            .map { AnkiHTML.fromMarkdown(AnkiHTML.revealClozes($0.content)) }
            .joined(separator: AnkiHTML.escape(ApkgExporter.breadcrumbSeparator))
        let modified = Int64(node.updatedAt.timeIntervalSince1970)

        if isQA {
            var back: String
            if node.qaCardMode == .children {
                // Branch card: the whole subtree as nested lists.
                func items(_ parent: RowID) -> String {
                    tree.children(of: parent).compactMap { id -> String? in
                        guard let child = tree[id] else { return nil }
                        let text = AnkiHTML.fromMarkdown(AnkiHTML.revealClozes(child.content))
                        let nested = tree.hasChildren(id) ? "<ul>\(items(id))</ul>" : ""
                        return "<li>\(text)\(nested)</li>"
                    }.joined()
                }
                back = "<ul class=\"\(ApkgExporter.childrenListClass)\">\(items(nodeID))</ul>"
                if !noteText.isEmpty {
                    back += "<div class=\"\(ApkgExporter.noteBlockClass)\">\(AnkiHTML.fromMarkdown(noteText))</div>"
                }
            } else {
                back = AnkiHTML.fromMarkdown(noteText)
            }
            let front = AnkiHTML.fromMarkdown(AnkiHTML.revealClozes(content))
            let index = appendNote(guid: baseGuid, modelID: MindAnkiModelIDs.basic, fields: [front, back, breadcrumb], tags: tags, modified: modified)
            pendingCards.append(PendingCard(noteIndex: index, deckID: deckID, ord: 0, flashcard: cards[0]))
        }
        if !clozeIndices.isEmpty {
            let guid = isQA ? baseGuid + ApkgGUID.clozeSuffix : baseGuid
            let fields = [AnkiHTML.fromMarkdown(content), AnkiHTML.fromMarkdown(noteText), breadcrumb]
            let index = appendNote(guid: guid, modelID: MindAnkiModelIDs.cloze, fields: fields, tags: tags, modified: modified)
            for n in clozeIndices {
                pendingCards.append(PendingCard(noteIndex: index, deckID: deckID, ord: n - 1, flashcard: cards[n]))
            }
        }
    }

    private mutating func appendNote(guid: String, modelID: Int64, fields: [String], tags: [String], modified: Int64) -> Int {
        var unique = guid
        var n = 2
        while !usedGuids.insert(unique).inserted {
            unique = "\(guid)#\(n)"
            n += 1
        }
        if unique != guid { report.warnings.append("GUID 冲突，已改为 \(unique)") }
        for field in fields {
            for name in AnkiHTML.mediaReferences(inHTML: field) where seenMedia.insert(name).inserted {
                mediaReferences.append(name)
            }
        }
        notes.append(Note(id: baseID + Int64(notes.count), guid: unique, modelID: modelID, fields: fields, tags: tags, modified: modified))
        report.notes = notes.count
        return notes.count - 1
    }

    // MARK: Decks

    private func deckName(for snapshot: DocumentSnapshot) -> String {
        (snapshot.folderPath + [snapshot.document.title]).map(Self.cleanDeckSegment).joined(separator: "::")
    }

    static func cleanDeckSegment(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\u{1F}", with: " ")
        while t.contains("::") { t = t.replacingOccurrences(of: "::", with: ":") }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "未命名" : t
    }

    /// Registers a deck (and its parents); returns its id. Duplicate document names get a suffix.
    private mutating func deck(named requested: String) -> Int64 {
        var name = requested
        var n = 2
        while report.decks.contains(name) {
            name = "\(requested) (\(n))"
            n += 1
        }
        let parts = name.components(separatedBy: "::")
        var id: Int64 = 1
        for depth in 1...parts.count {
            let prefix = parts.prefix(depth).joined(separator: "::")
            if let known = deckIDsByName[prefix] {
                id = known
            } else {
                id = baseID + Int64(decks.count) + 1
                decks.append(Deck(id: id, name: prefix))
                deckIDsByName[prefix] = id
            }
        }
        report.decks.append(name)
        return id
    }

    // MARK: Scheduling

    /// Day zero of review `due` values: local midnight of the earliest of `now` and every
    /// exported review due date, so all `due` day numbers are non-negative.
    func collectionCreated() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        var earliest = now
        if options.includeScheduling {
            for pending in pendingCards {
                if let card = pending.flashcard, card.state == .review, card.dueAt < earliest { earliest = card.dueAt }
            }
        }
        return calendar.startOfDay(for: earliest)
    }

    func resolveCards(crt: Date) -> [Card] {
        var newPosition: Int64 = 0
        return pendingCards.enumerated().map { offset, pending in
            let noteID = notes[pending.noteIndex].id
            var card = Card(
                id: baseID + Int64(offset), noteID: noteID, deckID: pending.deckID, ord: pending.ord,
                type: .new, queue: .new, due: 0, interval: 0, factor: 0, reps: 0, lapses: 0, left: 0,
                flags: pending.flashcard?.flag.rawValue ?? 0, data: ""
            )
            guard options.includeScheduling, let fc = pending.flashcard, fc.state != .new else {
                newPosition += 1
                card.due = newPosition
                if options.includeScheduling, let fc = pending.flashcard, fc.isSuspended { card.queue = .suspended }
                return card
            }
            card.reps = fc.reps
            card.lapses = fc.lapses
            card.factor = fc.difficulty > 0 ? AnkiSchedulingMap.ease(fromDifficulty: fc.difficulty) : 2500
            switch fc.state {
            case .new:
                break
            case .learning:
                card.type = .learning
                card.queue = .learning
                card.due = Int64(fc.dueAt.timeIntervalSince1970.rounded())
                card.left = 1001
            case .relearning:
                card.type = .relearning
                card.queue = .learning
                card.due = Int64(fc.dueAt.timeIntervalSince1970.rounded())
                card.interval = max(1, fc.scheduledDays)
                card.left = 1001
            case .review:
                card.type = .review
                card.queue = .review
                card.due = Int64((fc.dueAt.timeIntervalSince(crt) / 86_400).rounded(.down))
                card.interval = max(1, fc.scheduledDays)
            }
            if fc.isSuspended { card.queue = .suspended }
            if fc.stability > 0 {
                card.data = "{\"s\":\(Self.round4(fc.stability)),\"d\":\(Self.round4(fc.difficulty))}"
            }
            return card
        }
    }

    static func round4(_ x: Double) -> Double { (x * 10_000).rounded() / 10_000 }

    // MARK: SQLite

    mutating func write(to url: URL) throws {
        let crt = collectionCreated()
        let cards = resolveCards(crt: crt)
        report.cards = cards.count
        let models = try modelsJSON()
        let decksJSON = decksJSONObject()
        let conf = confJSON(nextPosition: cards.filter { $0.type == .new }.count + 1)
        let tags = Dictionary(tagRegistry.map { ($0, 0) }, uniquingKeysWith: { a, _ in a })
        let modMillis = baseID
        let modSecs = baseID / 1000
        let notes = self.notes

        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: AnkiSchema.ddl)
            try db.execute(
                sql: """
                INSERT INTO col (id, crt, mod, scm, ver, dty, usn, ls, conf, models, decks, dconf, tags)
                VALUES (1, ?, ?, ?, ?, 0, 0, 0, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    Int64(crt.timeIntervalSince1970), modMillis, modMillis, AnkiSchema.schemaVersion,
                    try Self.json(conf), try Self.json(models), try Self.json(decksJSON),
                    try Self.json(Self.deckConfigJSON(mod: modSecs)), try Self.json(tags),
                ]
            )
            let noteStatement = try db.makeStatement(sql: """
                INSERT INTO notes (id, guid, mid, mod, usn, tags, flds, sfld, csum, flags, data)
                VALUES (?, ?, ?, ?, -1, ?, ?, ?, ?, 0, '')
                """)
            for note in notes {
                let sortField = AnkiHTML.stripForSortField(note.fields.first ?? "")
                let tagString = note.tags.isEmpty ? "" : " \(note.tags.joined(separator: " ")) "
                try noteStatement.execute(arguments: [
                    note.id, note.guid, note.modelID, note.modified, tagString,
                    note.fields.joined(separator: AnkiSchema.fieldSeparatorString),
                    sortField, AnkiChecksum.fieldChecksum(sortField),
                ])
            }
            let cardStatement = try db.makeStatement(sql: """
                INSERT INTO cards (id, nid, did, ord, mod, usn, type, queue, due, ivl, factor, reps, lapses, left, odue, odid, flags, data)
                VALUES (?, ?, ?, ?, ?, -1, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0, ?, ?)
                """)
            for card in cards {
                try cardStatement.execute(arguments: [
                    card.id, card.noteID, card.deckID, card.ord, modSecs,
                    card.type.rawValue, card.queue.rawValue, card.due, card.interval, card.factor,
                    card.reps, card.lapses, card.left, card.flags, card.data,
                ])
            }
        }
        try queue.close()
    }

    // MARK: col JSON

    static func json(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    private func modelsJSON() throws -> [String: Any] {
        let mod = baseID / 1000
        let defaultDeck = decks.first?.id ?? 1
        func model(_ t: AnkiNoteTypeTemplate, id: Int64) -> [String: Any] {
            var m: [String: Any] = [
                "id": id, "name": t.name, "type": t.type.rawValue, "mod": mod, "usn": -1,
                "sortf": t.sortFieldIndex, "did": defaultDeck, "css": t.css,
                "latexPre": "\\documentclass[12pt]{article}\n\\special{papersize=3in,5in}\n\\usepackage[utf8]{inputenc}\n\\usepackage{amssymb,amsmath}\n\\pagestyle{empty}\n\\setlength{\\parindent}{0in}\n\\begin{document}\n",
                "latexPost": "\\end{document}", "latexsvg": false, "tags": [String](), "vers": [Int](),
                "flds": t.fields.enumerated().map { ord, name -> [String: Any] in
                    ["name": name, "ord": ord, "sticky": false, "rtl": false, "font": "Arial", "size": 20, "media": [String]()]
                },
                "tmpls": [[
                    "name": t.templateName, "ord": 0, "qfmt": t.questionFormat, "afmt": t.answerFormat,
                    "bqfmt": "", "bafmt": "", "did": NSNull(), "bfont": "", "bsize": 0,
                ] as [String: Any]],
            ]
            if t.type == .standard { m["req"] = [[0, "any", [0]] as [Any]] }
            return m
        }
        return [
            String(MindAnkiModelIDs.basic): model(try MindAnkiTemplates.basic(), id: MindAnkiModelIDs.basic),
            String(MindAnkiModelIDs.cloze): model(try MindAnkiTemplates.cloze(), id: MindAnkiModelIDs.cloze),
        ]
    }

    private func decksJSONObject() -> [String: Any] {
        let mod = baseID / 1000
        func deck(id: Int64, name: String) -> [String: Any] {
            [
                "id": id, "name": name, "mod": mod, "usn": -1, "desc": "", "dyn": 0, "conf": 1,
                "collapsed": false, "browserCollapsed": false, "extendNew": 0, "extendRev": 0,
                "newToday": [0, 0], "revToday": [0, 0], "lrnToday": [0, 0], "timeToday": [0, 0],
            ]
        }
        var result: [String: Any] = ["1": deck(id: 1, name: "Default")]
        for d in decks { result[String(d.id)] = deck(id: d.id, name: d.name) }
        return result
    }

    private func confJSON(nextPosition: Int) -> [String: Any] {
        [
            "nextPos": nextPosition, "estTimes": true, "activeDecks": [1], "sortType": "noteFld",
            "timeLim": 0, "sortBackwards": false, "addToCur": true, "curDeck": decks.first?.id ?? 1,
            "newBury": true, "newSpread": 0, "dueCounts": true, "curModel": MindAnkiModelIDs.basic,
            "collapseTime": 1200, "schedVer": 2,
        ]
    }

    static func deckConfigJSON(mod: Int64) -> [String: Any] {
        [
            "1": [
                "id": 1, "name": "Default", "mod": mod, "usn": 0, "maxTaken": 60, "autoplay": true,
                "timer": 0, "replayq": true, "dyn": false,
                "new": [
                    "delays": [1.0, 10.0], "ints": [1, 4, 0], "initialFactor": 2500, "order": 1,
                    "perDay": 20, "bury": false, "separate": true,
                ] as [String: Any],
                "rev": [
                    "perDay": 200, "ease4": 1.3, "ivlFct": 1.0, "maxIvl": 36_500, "bury": false,
                    "hardFactor": 1.2, "fuzz": 0.05, "minSpace": 1,
                ] as [String: Any],
                "lapse": [
                    "delays": [10.0], "mult": 0.0, "minInt": 1, "leechFails": 8, "leechAction": 1,
                ] as [String: Any],
            ] as [String: Any],
        ]
    }
}
