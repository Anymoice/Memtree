import Foundation
import GRDB
import MindAnkiModels
import MindAnkiSync

public enum OutlineError: Error, Sendable, Hashable {
    case nodeNotFound(RowID)
    case documentNotFound(RowID)
    case folderNotFound(RowID)
    case invalidMove
}

/// All structural and textual mutations of folders, documents and outline nodes.
///
/// Every mutating method is a single write transaction that also reconciles
/// flashcards (`CardSync`) and the tag index, so the outline stays the single
/// source of truth.
public struct OutlineRepository: Sendable {
    public let database: AppDatabase
    public init(_ database: AppDatabase) { self.database = database }

    private var writer: any DatabaseWriter { database.writer }

    // MARK: - Folders

    @discardableResult
    public func createFolder(name: String, parentID: RowID? = nil, color: NodeColor? = nil, now: Date = .now) throws -> Folder {
        try writer.write { db in
            let order = try nextOrder(db, sql: "SELECT MAX(sort_order) FROM folders WHERE parent_id IS ?", parentID)
            var folder = Folder(
                parentID: parentID,
                name: Self.cleanName(name, fallback: "新建文件夹"),
                sortOrder: order,
                createdAt: now,
                color: color
            )
            try folder.insert(db)
            return folder
        }
    }

    public func renameFolder(_ id: RowID, to name: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE folders SET name = ? WHERE id = ?", arguments: [Self.cleanName(name, fallback: "未命名"), id])
        }
    }

    public func setFolderColor(_ id: RowID, _ color: NodeColor?) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE folders SET color = ? WHERE id = ?", arguments: [color?.rawValue, id])
        }
    }

    public func moveFolder(_ id: RowID, toParent parentID: RowID?) throws {
        try writer.write { db in
            if let parentID {
                // Refuse cycles: parent must not be inside `id`.
                let inside = try Bool.fetchOne(db, sql: """
                    WITH RECURSIVE sub(id) AS (SELECT ? UNION ALL SELECT f.id FROM folders f JOIN sub ON f.parent_id = sub.id)
                    SELECT EXISTS(SELECT 1 FROM sub WHERE id = ?)
                    """, arguments: [id, parentID]) ?? false
                guard !inside else { throw OutlineError.invalidMove }
            }
            let order = try nextOrder(db, sql: "SELECT MAX(sort_order) FROM folders WHERE parent_id IS ?", parentID)
            try db.execute(sql: "UPDATE folders SET parent_id = ?, sort_order = ? WHERE id = ?", arguments: [parentID, order, id])
        }
    }

    public func deleteFolder(_ id: RowID) throws {
        try writer.write { db in _ = try Folder.deleteOne(db, key: id) }
    }

    // MARK: - Documents

    /// Creates a document with one empty top-level node ready for typing (or an empty card deck when `isCardDeck == true`).
    @discardableResult
    public func createDocument(
        title: String,
        folderID: RowID? = nil,
        dailyNewLimit: Int = Document.defaultDailyNewLimit,
        mapStructure: MapStructure = .balanced,
        mapTheme: MapTheme = .mistSlate,
        mapEdge: MapEdgeStyle = .elbow,
        mapNodeShape: MapNodeShape = .roundedRect,
        mapBackgroundHex: String? = nil,
        mapShowNotes: Bool = true,
        mapUniformWidth: Bool = false,
        mapCompact: Bool = false,
        mapRainbowScheme: MapRainbowScheme = .none,
        mapBranchColorMode: MapBranchColorMode = .tinted,
        mapLayoutMode: MapLayoutMode = .tidy,
        mapLineFinish: MapLineFinishStyle = .none,
        isCardDeck: Bool = false,
        now: Date = .now
    ) throws -> Document {
        try writer.write { db in
            let order = try nextOrder(db, sql: "SELECT MAX(sort_order) FROM documents WHERE folder_id IS ?", folderID)
            var doc = Document(
                folderID: folderID,
                title: Self.cleanName(title, fallback: isCardDeck ? "未命名牌组" : "未命名文档"),
                sortOrder: order,
                dailyNewLimit: max(0, dailyNewLimit),
                createdAt: now,
                updatedAt: now,
                mapStructure: mapStructure,
                mapTheme: mapTheme,
                mapEdge: mapEdge,
                isCardDeck: isCardDeck,
                mapUniformWidth: mapUniformWidth,
                mapCompact: mapCompact,
                mapNodeShape: mapNodeShape,
                mapBackgroundHex: mapBackgroundHex,
                mapShowNotes: mapShowNotes,
                mapRainbowScheme: mapRainbowScheme,
                mapBranchColorMode: mapBranchColorMode,
                mapLayoutMode: mapLayoutMode,
                mapLineFinish: mapLineFinish
            )
            try doc.insert(db)
            if !isCardDeck {
                var first = OutlineNode(documentID: doc.id!, sortOrder: 1, createdAt: now, updatedAt: now)
                try first.insert(db)
            }
            return doc
        }
    }

    /// Creates a pure standalone card inside an `isCardDeck == true` card deck (never creates or links to a mind map).
    /// If `deckID` is `nil`, automatically reuses an existing standalone card deck in `folderID` or creates `"默认卡片牌组"`.
    @discardableResult
    public func createStandaloneCard(
        deckID: RowID? = nil,
        newDeckTitle: String? = nil,
        folderID: RowID? = nil,
        payload: StandaloneCardPayload,
        isStarred: Bool? = nil,
        flag: CardFlag? = nil,
        now: Date = .now
    ) throws -> (deck: Document, node: OutlineNode) {
        try writer.write { db in
            let targetDeck: Document
            if let explicitTitle = newDeckTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !explicitTitle.isEmpty {
                let order = try Self.nextOrder(db, sql: "SELECT MAX(sort_order) FROM documents WHERE folder_id IS ?", folderID)
                var fresh = Document(
                    folderID: folderID,
                    title: explicitTitle,
                    sortOrder: order,
                    createdAt: now,
                    updatedAt: now,
                    isCardDeck: true
                )
                try fresh.insert(db)
                targetDeck = fresh
            } else if let deckID, let existing = try Document.fetchOne(db, key: deckID), existing.isCardDeck, existing.deletedAt == nil {
                targetDeck = existing
            } else if let existingDeck = try Document
                .filter(Column("is_card_deck") == true && Column("deleted_at") == nil)
                .order(Column("updated_at").desc, Column("id").desc)
                .fetchOne(db) {
                targetDeck = existingDeck
            } else {
                let order = try Self.nextOrder(db, sql: "SELECT MAX(sort_order) FROM documents WHERE folder_id IS ?", folderID)
                var fresh = Document(
                    folderID: folderID,
                    title: "我的卡片牌组",
                    sortOrder: order,
                    createdAt: now,
                    updatedAt: now,
                    isCardDeck: true
                )
                try fresh.insert(db)
                targetDeck = fresh
            }

            let targetDeckID = targetDeck.id!
            let projected = payload.projectedNodeFields()
            let (_, order) = try Self.slot(db, documentID: targetDeckID, .lastChild(of: nil))
            var node = OutlineNode(
                documentID: targetDeckID,
                parentID: nil,
                sortOrder: order,
                content: projected.content,
                note: projected.note,
                qaCardMode: projected.qaMode,
                createdAt: now,
                updatedAt: now,
                cardTemplateJson: payload.encodedJSON()
            )
            try node.insert(db)
            try CardSync.afterEdit(db, node: node, now: now)
            if let nodeID = node.id {
                if let isStarred {
                    try db.execute(sql: "UPDATE flashcards SET is_starred = ? WHERE node_id = ?", arguments: [isStarred, nodeID])
                }
                if let flag {
                    try db.execute(sql: "UPDATE flashcards SET flag = ? WHERE node_id = ?", arguments: [flag.rawValue, nodeID])
                }
            }
            try db.execute(
                sql: "UPDATE documents SET updated_at = ? WHERE id = ?",
                arguments: [now.timeIntervalSince1970, targetDeckID]
            )
            return (targetDeck, node)
        }
    }

    /// Updates an existing standalone preset card in place, preserving its FSRS review progress.
    @discardableResult
    public func updateStandaloneCard(
        nodeID: RowID,
        payload: StandaloneCardPayload,
        isStarred: Bool? = nil,
        flag: CardFlag? = nil,
        now: Date = .now
    ) throws -> OutlineNode {
        try writer.write { db in
            var node = try Self.require(db, nodeID)
            let projected = payload.projectedNodeFields()
            node.content = projected.content
            node.note = projected.note
            node.qaCardMode = projected.qaMode
            node.cardTemplateJson = payload.encodedJSON()
            node.richFrontHTML = nil
            node.richBackHTML = nil
            node.updatedAt = now
            try node.update(db)
            try CardSync.afterEdit(db, node: node, now: now)
            if let isStarred {
                try db.execute(sql: "UPDATE flashcards SET is_starred = ? WHERE node_id = ?", arguments: [isStarred, nodeID])
            }
            if let flag {
                try db.execute(sql: "UPDATE flashcards SET flag = ? WHERE node_id = ?", arguments: [flag.rawValue, nodeID])
            }
            return node
        }
    }

    public func renameDocument(_ id: RowID, to title: String, now: Date = .now) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE documents SET title = ?, updated_at = ? WHERE id = ?",
                           arguments: [Self.cleanName(title, fallback: "未命名文档"), now.timeIntervalSince1970, id])
        }
    }

    public func moveDocument(_ id: RowID, toFolder folderID: RowID?) throws {
        try writer.write { db in
            let order = try nextOrder(db, sql: "SELECT MAX(sort_order) FROM documents WHERE folder_id IS ?", folderID)
            try db.execute(sql: "UPDATE documents SET folder_id = ?, sort_order = ? WHERE id = ?", arguments: [folderID, order, id])
        }
    }

    public func setDailyNewLimit(_ id: RowID, _ limit: Int) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE documents SET daily_new_limit = ? WHERE id = ?", arguments: [max(0, limit), id])
        }
    }

    public func setAllDailyNewLimits(_ limit: Int) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE documents SET daily_new_limit = ?", arguments: [max(0, limit)])
        }
    }

    public func deleteDocument(_ id: RowID) throws {
        try writer.write { db in _ = try Document.deleteOne(db, key: id) }
    }

    // MARK: - 30-Day Trash (Soft Delete / Restore / Purge)

    /// Moves a single document to Trash (`最近删除`) instead of destroying it immediately.
    public func softDeleteDocument(_ id: RowID, now: Date = .now) throws {
        try writer.write { db in
            let ts = now.timeIntervalSince1970
            try db.execute(
                sql: "UPDATE documents SET deleted_at = ?, updated_at = ? WHERE id = ?",
                arguments: [ts, ts, id]
            )
        }
    }

    /// Moves a folder, all nested sub-folders, and all documents inside them to Trash.
    public func softDeleteFolder(_ id: RowID, now: Date = .now) throws {
        try writer.write { db in
            let ts = now.timeIntervalSince1970
            let folderIDs = try RowID.fetchAll(db, sql: """
                WITH RECURSIVE sub(id) AS (
                    SELECT ? UNION ALL SELECT f.id FROM folders f JOIN sub ON f.parent_id = sub.id
                ) SELECT id FROM sub
                """, arguments: [id])
            guard !folderIDs.isEmpty else { return }
            let placeholders = Array(repeating: "?", count: folderIDs.count).joined(separator: ",")
            try db.execute(
                sql: "UPDATE folders SET deleted_at = ?, updated_at = ? WHERE id IN (\(placeholders))",
                arguments: StatementArguments([ts, ts] + folderIDs.map { $0 as any DatabaseValueConvertible })
            )
            try db.execute(
                sql: "UPDATE documents SET deleted_at = ?, updated_at = ? WHERE folder_id IN (\(placeholders)) AND deleted_at IS NULL",
                arguments: StatementArguments([ts, ts] + folderIDs.map { $0 as any DatabaseValueConvertible })
            )
        }
    }

    /// Restores a trashed document back to the active library. If its original folder is trashed or missing, moves it to root.
    public func restoreDocument(_ id: RowID, now: Date = .now) throws {
        try writer.write { db in
            guard let doc = try Document.fetchOne(db, key: id) else { return }
            var targetFolderID = doc.folderID
            if let fid = targetFolderID {
                let folderActive = try Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS(SELECT 1 FROM folders WHERE id = ? AND deleted_at IS NULL)",
                    arguments: [fid]
                ) ?? false
                if !folderActive { targetFolderID = nil }
            }
            try db.execute(
                sql: "UPDATE documents SET deleted_at = NULL, folder_id = ?, updated_at = ? WHERE id = ?",
                arguments: [targetFolderID, now.timeIntervalSince1970, id]
            )
        }
    }

    /// Restores a trashed folder together with its nested sub-folders and documents.
    public func restoreFolder(_ id: RowID, now: Date = .now) throws {
        try writer.write { db in
            guard let folder = try Folder.fetchOne(db, key: id) else { return }
            let ts = now.timeIntervalSince1970
            var targetParentID = folder.parentID
            if let pid = targetParentID {
                let parentActive = try Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS(SELECT 1 FROM folders WHERE id = ? AND deleted_at IS NULL)",
                    arguments: [pid]
                ) ?? false
                if !parentActive { targetParentID = nil }
            }
            let folderIDs = try RowID.fetchAll(db, sql: """
                WITH RECURSIVE sub(id) AS (
                    SELECT ? UNION ALL SELECT f.id FROM folders f JOIN sub ON f.parent_id = sub.id
                ) SELECT id FROM sub
                """, arguments: [id])
            let placeholders = Array(repeating: "?", count: folderIDs.count).joined(separator: ",")
            try db.execute(
                sql: "UPDATE folders SET deleted_at = NULL, updated_at = ? WHERE id IN (\(placeholders))",
                arguments: StatementArguments([ts] + folderIDs.map { $0 as any DatabaseValueConvertible })
            )
            try db.execute(
                sql: "UPDATE folders SET parent_id = ? WHERE id = ?",
                arguments: [targetParentID, id]
            )
            try db.execute(
                sql: "UPDATE documents SET deleted_at = NULL, updated_at = ? WHERE folder_id IN (\(placeholders))",
                arguments: StatementArguments([ts] + folderIDs.map { $0 as any DatabaseValueConvertible })
            )
        }
    }

    public func permanentlyDeleteDocument(_ id: RowID) throws {
        try deleteDocument(id)
    }

    public func permanentlyDeleteFolder(_ id: RowID) throws {
        try writer.write { db in
            let folderIDs = try RowID.fetchAll(db, sql: """
                WITH RECURSIVE sub(id) AS (
                    SELECT ? UNION ALL SELECT f.id FROM folders f JOIN sub ON f.parent_id = sub.id
                ) SELECT id FROM sub
                """, arguments: [id])
            if !folderIDs.isEmpty {
                let placeholders = Array(repeating: "?", count: folderIDs.count).joined(separator: ",")
                try db.execute(
                    sql: "DELETE FROM documents WHERE folder_id IN (\(placeholders))",
                    arguments: StatementArguments(folderIDs)
                )
            }
            _ = try Folder.deleteOne(db, key: id)
        }
    }

    /// Permanently deletes every trashed folder and document whose `deleted_at` is older than `olderThanDays` (default 30 days).
    @discardableResult
    public func purgeExpiredTrash(olderThanDays days: Int = 30, now: Date = .now) throws -> Int {
        let cutoff = now.timeIntervalSince1970 - Double(max(0, days)) * 86_400
        return try writer.write { db in
            let expiredDocs = try RowID.fetchAll(
                db,
                sql: "SELECT id FROM documents WHERE deleted_at IS NOT NULL AND deleted_at <= ?",
                arguments: [cutoff]
            )
            let expiredFolders = try RowID.fetchAll(
                db,
                sql: "SELECT id FROM folders WHERE deleted_at IS NOT NULL AND deleted_at <= ?",
                arguments: [cutoff]
            )
            if !expiredDocs.isEmpty {
                try db.execute(
                    sql: "DELETE FROM documents WHERE deleted_at IS NOT NULL AND deleted_at <= ?",
                    arguments: [cutoff]
                )
            }
            if !expiredFolders.isEmpty {
                try db.execute(
                    sql: "DELETE FROM folders WHERE deleted_at IS NOT NULL AND deleted_at <= ?",
                    arguments: [cutoff]
                )
            }
            return expiredDocs.count + expiredFolders.count
        }
    }

    /// Empties all items currently in Trash immediately.
    @discardableResult
    public func emptyTrash() throws -> Int {
        try writer.write { db in
            let docCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM documents WHERE deleted_at IS NOT NULL") ?? 0
            let folderCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM folders WHERE deleted_at IS NOT NULL") ?? 0
            try db.execute(sql: "DELETE FROM documents WHERE deleted_at IS NOT NULL")
            try db.execute(sql: "DELETE FROM folders WHERE deleted_at IS NOT NULL")
            return docCount + folderCount
        }
    }

    public func trashedFolders() throws -> [Folder] {
        try database.reader.read { db in
            try Folder
                .filter(Column("deleted_at") != nil)
                .order(Column("deleted_at").desc, Column("id").desc)
                .fetchAll(db)
        }
    }

    public func trashedDocuments() throws -> [Document] {
        try database.reader.read { db in
            try Document
                .filter(Column("deleted_at") != nil)
                .order(Column("deleted_at").desc, Column("id").desc)
                .fetchAll(db)
        }
    }

    public func trashCount() throws -> Int {
        try database.reader.read { db in
            let d = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM documents WHERE deleted_at IS NOT NULL") ?? 0
            let f = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM folders WHERE deleted_at IS NOT NULL") ?? 0
            return d + f
        }
    }

    // MARK: - Reads

    public func folders() throws -> [Folder] {
        try database.reader.read { db in try Self.allFolders(db) }
    }

    public func documents() throws -> [Document] {
        try database.reader.read { db in try Self.allDocuments(db) }
    }

    public static func allFolders(_ db: Database) throws -> [Folder] {
        try Folder
            .filter(Column("deleted_at") == nil)
            .order(Column("sort_order"), Column("id"))
            .fetchAll(db)
    }

    public static func allDocuments(_ db: Database) throws -> [Document] {
        try Document
            .filter(Column("deleted_at") == nil)
            .order(Column("sort_order"), Column("id"))
            .fetchAll(db)
    }

    public static func document(_ db: Database, id: RowID) throws -> Document? {
        try Document.fetchOne(db, key: id)
    }

    public func document(_ id: RowID) throws -> Document? {
        try database.reader.read { db in try Document.fetchOne(db, key: id) }
    }

    public func nodes(in documentID: RowID) throws -> [OutlineNode] {
        try database.reader.read { db in try Self.nodes(db, documentID: documentID) }
    }

    public static func nodes(_ db: Database, documentID: RowID) throws -> [OutlineNode] {
        try OutlineNode.filter(Column("document_id") == documentID).order(Column("sort_order"), Column("id")).fetchAll(db)
    }

    public func tree(for documentID: RowID) throws -> OutlineTree {
        OutlineTree(nodes: try nodes(in: documentID))
    }

    public func node(_ id: RowID) throws -> OutlineNode? {
        try database.reader.read { db in try OutlineNode.fetchOne(db, key: id) }
    }

    /// IDs of `rootID` and all of its descendants (recursive CTE).
    public static func subtreeIDs(_ db: Database, rootID: RowID) throws -> [RowID] {
        try RowID.fetchAll(db, sql: """
            WITH RECURSIVE sub(id) AS (
                SELECT ? UNION ALL SELECT n.id FROM outline_nodes n JOIN sub ON n.parent_id = sub.id
            ) SELECT id FROM sub
            """, arguments: [rootID])
    }

    /// Ancestor chain root → parent (excluding the node itself).
    public static func ancestors(_ db: Database, of nodeID: RowID) throws -> [OutlineNode] {
        let rows = try OutlineNode.fetchAll(db, sql: """
            WITH RECURSIVE up(id, parent_id, depth) AS (
                SELECT id, parent_id, 0 FROM outline_nodes WHERE id = ?
                UNION ALL SELECT n.id, n.parent_id, up.depth + 1 FROM outline_nodes n JOIN up ON n.id = up.parent_id
            )
            SELECT outline_nodes.* FROM up JOIN outline_nodes ON outline_nodes.id = up.id
            WHERE up.depth > 0 ORDER BY up.depth DESC
            """, arguments: [nodeID])
        return rows
    }

    /// All active document IDs inside `folderID` and any nested active sub-folders (recursive CTE).
    public static func recursiveDocumentIDs(_ db: Database, inFolder folderID: RowID) throws -> [RowID] {
        try RowID.fetchAll(db, sql: """
            WITH RECURSIVE sub_folders(id) AS (
                SELECT ?
                UNION ALL
                SELECT f.id FROM folders f JOIN sub_folders sf ON f.parent_id = sf.id WHERE f.deleted_at IS NULL
            )
            SELECT id FROM documents WHERE deleted_at IS NULL AND folder_id IN (SELECT id FROM sub_folders) ORDER BY sort_order, id
            """, arguments: [folderID])
    }

    public func recursiveDocumentIDs(inFolder folderID: RowID) throws -> [RowID] {
        try database.reader.read { db in try Self.recursiveDocumentIDs(db, inFolder: folderID) }
    }

    // MARK: - Node creation

    public enum Placement: Sendable, Hashable {
        /// Directly after the given sibling.
        case after(RowID)
        /// Directly before the given sibling.
        case before(RowID)
        /// As the first child of the given parent (nil = document top).
        case firstChild(of: RowID?)
        /// As the last child of the given parent (nil = document top).
        case lastChild(of: RowID?)
    }

    @discardableResult
    public func insertNode(
        documentID: RowID,
        _ placement: Placement,
        content: String = "",
        note: String? = nil,
        qaMode: QACardMode = .none,
        now: Date = .now
    ) throws -> OutlineNode {
        try writer.write { db in
            try Self.insertNode(db, documentID: documentID, placement, content: content, note: note, qaMode: qaMode, now: now)
        }
    }

    @discardableResult
    public static func insertNode(
        _ db: Database,
        documentID: RowID,
        _ placement: Placement,
        content: String = "",
        note: String? = nil,
        qaMode: QACardMode = .none,
        isCollapsed: Bool = false,
        now: Date = .now
    ) throws -> OutlineNode {
        let (parentID, order) = try slot(db, documentID: documentID, placement)
        // Inherit numbering style from existing siblings if uniform.
        let inheritedRaw = try String.fetchOne(
            db,
            sql: "SELECT numbering FROM outline_nodes WHERE document_id = ? AND parent_id IS ? AND numbering <> 'none' ORDER BY sort_order LIMIT 1",
            arguments: [documentID, parentID]
        )
        let inheritedNumbering = inheritedRaw.flatMap(NodeNumbering.init(rawValue:)) ?? .none
        var node = OutlineNode(
            documentID: documentID, parentID: parentID, sortOrder: order,
            content: content, note: note, isCollapsed: isCollapsed, qaCardMode: qaMode,
            createdAt: now, updatedAt: now, numbering: inheritedNumbering
        )
        try node.insert(db)
        if parentID != nil {
            // Make sure the new node is visible.
            try db.execute(sql: "UPDATE outline_nodes SET is_collapsed = 0 WHERE id = ? AND is_collapsed = 1", arguments: [parentID])
        }
        try CardSync.afterEdit(db, node: node, now: now)
        return node
    }

    /// Splits a node at a caret position (Return in the middle of text): the
    /// tail moves into a new sibling below. Returns the new node.
    @discardableResult
    public func split(_ id: RowID, headContent: String, tailContent: String, now: Date = .now) throws -> OutlineNode {
        try writer.write { db in
            var node = try Self.require(db, id)
            node.content = headContent
            node.updatedAt = now
            try node.update(db)
            try CardSync.afterEdit(db, node: node, now: now)
            // If the node is expanded with children, the new line becomes its first child (outliner convention).
            let hasKids = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM outline_nodes WHERE parent_id = ?)", arguments: [id]) ?? false
            let placement: Placement = hasKids && !node.isCollapsed ? .firstChild(of: id) : .after(id)
            return try Self.insertNode(db, documentID: node.documentID, placement, content: tailContent, now: now)
        }
    }

    // MARK: - Node edits

    /// Updates text and/or note; reconciles cards & tags. Returns the card plan applied.
    @discardableResult
    public func updateNode(_ id: RowID, content: String? = nil, note: String?? = nil, now: Date = .now) throws -> CardSyncPlan {
        try writer.write { db in
            var node = try Self.require(db, id)
            if let content, content != node.content {
                node.content = content
                node.richFrontHTML = nil
                node.richBackHTML = nil
            }
            if let note {
                let cleaned = note.flatMap { $0.isEmpty ? nil : $0 }
                if cleaned != node.note {
                    node.note = cleaned
                    node.richFrontHTML = nil
                    node.richBackHTML = nil
                }
            }
            node.updatedAt = now
            try node.update(db)
            let plan = try CardSync.sync(db, node: node, now: now)
            try CardSync.rebuildTags(db, node: node)
            return plan
        }
    }

    public func setQAMode(_ id: RowID, _ mode: QACardMode, now: Date = .now) throws {
        try writer.write { db in
            var node = try Self.require(db, id)
            node.qaCardMode = mode
            node.updatedAt = now
            try node.update(db)
            try CardSync.sync(db, node: node, now: now)
        }
    }

    /// `Cmd+K` behaviour. Returns the resulting mode.
    @discardableResult
    public func toggleQACard(_ id: RowID, now: Date = .now) throws -> QACardMode {
        try writer.write { db in
            var node = try Self.require(db, id)
            let hasKids = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM outline_nodes WHERE parent_id = ?)", arguments: [id]) ?? false
            node.qaCardMode = CardPlanner.toggledQAMode(current: node.qaCardMode, hasNote: node.hasNote, hasChildren: hasKids)
            node.updatedAt = now
            try node.update(db)
            try CardSync.sync(db, node: node, now: now)
            return node.qaCardMode
        }
    }

    // MARK: - Formatting

    /// Applies `change` to every node in `ids` (one transaction, one `updated_at`).
    public func format(_ ids: [RowID], now: Date = .now, _ change: (inout OutlineNode) -> Void) throws {
        guard !ids.isEmpty else { return }
        try writer.write { db in
            for id in ids {
                var node = try Self.require(db, id)
                let before = node
                change(&node)
                node.heading = NodeHeading.clamp(node.heading)
                guard node != before else { continue }
                node.updatedAt = now
                try node.update(db)
            }
        }
    }

    public func setHeading(_ ids: [RowID], _ level: Int, now: Date = .now) throws {
        try format(ids, now: now) { $0.heading = level }
    }

    /// Toggles a character style: removed if every node already has it, added otherwise.
    public func toggleTextStyle(_ ids: [RowID], _ style: NodeTextStyle, now: Date = .now) throws {
        let all = try database.reader.read { db in
            try ids.allSatisfy { try Self.require(db, $0).textStyle.contains(style) }
        }
        try format(ids, now: now) { node in
            if all { node.textStyle.remove(style) } else { node.textStyle.insert(style) }
        }
    }

    public func setTextColor(_ ids: [RowID], _ color: NodeColor?, now: Date = .now) throws {
        try format(ids, now: now) { $0.textColor = color }
    }

    public func setHighlight(_ ids: [RowID], _ color: NodeColor?, now: Date = .now) throws {
        try format(ids, now: now) { $0.highlight = color }
    }

    /// Toggles completion: all done → all undone, otherwise all done.
    public func toggleDone(_ ids: [RowID], now: Date = .now) throws {
        let all = try database.reader.read { db in try ids.allSatisfy { try Self.require(db, $0).isDone } }
        try format(ids, now: now) { $0.isDone = !all }
    }

    public func clearFormatting(_ ids: [RowID], now: Date = .now) throws {
        try format(ids, now: now) { node in
            node.heading = 0
            node.textStyle = []
            node.textColor = nil
            node.highlight = nil
        }
    }

    public func setCustomWidth(_ ids: [RowID], _ width: Int?, now: Date = .now) throws {
        try format(ids, now: now) { node in
            node.customWidth = width.map(NodeWidth.clamp)
        }
    }

    public func setNumbering(_ ids: [RowID], _ numbering: NodeNumbering, now: Date = .now) throws {
        try format(ids, now: now) { node in
            node.numbering = numbering
        }
    }

    public func toggleMarker(_ ids: [RowID], _ marker: NodeMarker, now: Date = .now) throws {
        try format(ids, now: now) { node in
            node.markerList = NodeMarker.toggled(marker, in: node.markerList)
        }
    }

    public func clearMarkers(_ ids: [RowID], now: Date = .now) throws {
        try format(ids, now: now) { node in
            node.markers = ""
        }
    }

    // MARK: - Mind map presentation & XMind annotations

    public func setMapPresentation(
        _ documentID: RowID,
        structure: MapStructure? = nil,
        theme: MapTheme? = nil,
        edge: MapEdgeStyle? = nil,
        nodeShape: MapNodeShape? = nil,
        backgroundHex: String?? = nil,
        showNotes: Bool? = nil,
        uniformWidth: Bool? = nil,
        compact: Bool? = nil,
        rainbowScheme: MapRainbowScheme? = nil,
        branchColorMode: MapBranchColorMode? = nil,
        layoutMode: MapLayoutMode? = nil,
        lineFinish: MapLineFinishStyle? = nil,
        now: Date = .now
    ) throws {
        try writer.write { db in
            guard var doc = try Document.fetchOne(db, key: documentID) else { throw OutlineError.documentNotFound(documentID) }
            if let structure { doc.mapStructure = structure }
            if let theme { doc.mapTheme = theme }
            if let edge { doc.mapEdge = edge }
            if let nodeShape { doc.mapNodeShape = nodeShape }
            if let backgroundHex { doc.mapBackgroundHex = HexColorValidator.normalize(backgroundHex) }
            if let showNotes { doc.mapShowNotes = showNotes }
            if let uniformWidth { doc.mapUniformWidth = uniformWidth }
            if let compact { doc.mapCompact = compact }
            if let rainbowScheme { doc.mapRainbowScheme = rainbowScheme }
            if let branchColorMode { doc.mapBranchColorMode = branchColorMode }
            if let layoutMode { doc.mapLayoutMode = layoutMode }
            if let lineFinish { doc.mapLineFinish = lineFinish }
            doc.updatedAt = now
            try doc.update(db)
        }
    }

    public func upsertRelation(_ documentID: RowID, _ relation: MindMapRelation, now: Date = .now) throws {
        guard relation.fromNodeID != relation.toNodeID else { return }
        try writer.write { db in
            guard var doc = try Document.fetchOne(db, key: documentID) else { throw OutlineError.documentNotFound(documentID) }
            var list = doc.mapRelations
            if let idx = list.firstIndex(where: { $0.id == relation.id }) {
                list[idx] = relation
            } else {
                list.append(relation)
            }
            doc.mapRelations = list
            doc.updatedAt = now
            try doc.update(db)
        }
    }

    public func deleteRelation(_ documentID: RowID, id: String, now: Date = .now) throws {
        try writer.write { db in
            guard var doc = try Document.fetchOne(db, key: documentID) else { throw OutlineError.documentNotFound(documentID) }
            doc.mapRelations.removeAll { $0.id == id }
            doc.updatedAt = now
            try doc.update(db)
        }
    }

    public func upsertGroup(_ documentID: RowID, _ group: MindMapGroup, now: Date = .now) throws {
        guard !group.nodeIDs.isEmpty else { return }
        try writer.write { db in
            guard var doc = try Document.fetchOne(db, key: documentID) else { throw OutlineError.documentNotFound(documentID) }
            var list = doc.mapGroups
            if let idx = list.firstIndex(where: { $0.id == group.id }) {
                list[idx] = group
            } else {
                list.append(group)
            }
            doc.mapGroups = list
            doc.updatedAt = now
            try doc.update(db)
        }
    }

    public func deleteGroup(_ documentID: RowID, id: String, now: Date = .now) throws {
        try writer.write { db in
            guard var doc = try Document.fetchOne(db, key: documentID) else { throw OutlineError.documentNotFound(documentID) }
            doc.mapGroups.removeAll { $0.id == id }
            doc.updatedAt = now
            try doc.update(db)
        }
    }

    /// Shows exactly `level` levels below `rootID` (or the document top level):
    /// nodes shallower than `level` are expanded, nodes at `level` are collapsed.
    /// Deeper nodes keep their state (they are hidden anyway).
    public func expand(documentID: RowID, under rootID: RowID? = nil, toLevel level: Int) throws {
        try writer.write { db in
            let nodes = try Self.nodes(db, documentID: documentID)
            let tree = OutlineTree(nodes: nodes)
            func walk(_ parent: RowID?, depth: Int) throws {
                for id in tree.children(of: parent) {
                    guard tree.hasChildren(id) else { continue }
                    let collapse = depth >= level
                    if tree[id]?.isCollapsed != collapse {
                        try db.execute(sql: "UPDATE outline_nodes SET is_collapsed = ? WHERE id = ?", arguments: [collapse, id])
                    }
                    if !collapse { try walk(id, depth: depth + 1) }
                }
            }
            try walk(rootID, depth: 1)
        }
    }

    public func setCollapsed(_ id: RowID, _ collapsed: Bool) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE outline_nodes SET is_collapsed = ? WHERE id = ?", arguments: [collapsed, id])
        }
    }

    /// Collapses / expands every node with children in a document (or subtree).
    public func setAllCollapsed(documentID: RowID, under rootID: RowID? = nil, _ collapsed: Bool) throws {
        try writer.write { db in
            let ids: [RowID]
            if let rootID {
                ids = try Self.subtreeIDs(db, rootID: rootID).filter { $0 != rootID }
            } else {
                ids = try RowID.fetchAll(db, sql: "SELECT id FROM outline_nodes WHERE document_id = ?", arguments: [documentID])
            }
            for id in ids {
                try db.execute(sql: """
                    UPDATE outline_nodes SET is_collapsed = ? WHERE id = ?
                    AND EXISTS(SELECT 1 FROM outline_nodes c WHERE c.parent_id = outline_nodes.id)
                    """, arguments: [collapsed, id])
            }
        }
    }

    // MARK: - Structure

    /// `Tab`: becomes the last child of the previous sibling. No-op (returns false) for a first child.
    @discardableResult
    public func indent(_ id: RowID, now: Date = .now) throws -> Bool {
        try writer.write { db in
            var node = try Self.require(db, id)
            guard let prev = try OutlineNode
                .filter(Column("document_id") == node.documentID)
                .filter(node.parentID == nil ? Column("parent_id") == nil : Column("parent_id") == node.parentID)
                .filter(Column("sort_order") < node.sortOrder)
                .order(Column("sort_order").desc)
                .fetchOne(db)
            else { return false }
            let order = try Self.nextOrder(db, sql: "SELECT MAX(sort_order) FROM outline_nodes WHERE parent_id = ?", prev.id)
            node.parentID = prev.id
            node.sortOrder = order
            node.updatedAt = now
            try node.update(db)
            try db.execute(sql: "UPDATE outline_nodes SET is_collapsed = 0 WHERE id = ?", arguments: [prev.id])
            return true
        }
    }

    /// `Shift+Tab`: becomes the sibling right after its parent. No-op for top-level nodes
    /// (or when the parent is the hoisted root, which the caller passes as `boundary`).
    @discardableResult
    public func outdent(_ id: RowID, boundary: RowID? = nil, now: Date = .now) throws -> Bool {
        try writer.write { db in
            var node = try Self.require(db, id)
            guard let parentID = node.parentID, parentID != boundary else { return false }
            let parent = try Self.require(db, parentID)
            let (_, order) = try Self.slot(db, documentID: node.documentID, .after(parentID))
            node.parentID = parent.parentID
            node.sortOrder = order
            node.updatedAt = now
            try node.update(db)
            return true
        }
    }

    public enum Direction: Sendable { case up, down }

    /// `Cmd+Option+↑/↓`: swaps with the neighbouring sibling.
    @discardableResult
    public func move(_ id: RowID, _ direction: Direction, now: Date = .now) throws -> Bool {
        try writer.write { db in
            var node = try Self.require(db, id)
            var request = OutlineNode
                .filter(Column("document_id") == node.documentID)
                .filter(node.parentID == nil ? Column("parent_id") == nil : Column("parent_id") == node.parentID)
            switch direction {
            case .up: request = request.filter(Column("sort_order") < node.sortOrder).order(Column("sort_order").desc)
            case .down: request = request.filter(Column("sort_order") > node.sortOrder).order(Column("sort_order"))
            }
            guard var neighbour = try request.fetchOne(db) else { return false }
            swap(&node.sortOrder, &neighbour.sortOrder)
            node.updatedAt = now
            try node.update(db)
            try neighbour.update(db)
            return true
        }
    }

    /// Drag & drop: moves `id` (with its subtree) to a placement, possibly in another document.
    public func move(_ id: RowID, to placement: Placement, inDocument targetDocumentID: RowID? = nil, now: Date = .now) throws {
        try writer.write { db in
            var node = try Self.require(db, id)
            let documentID = targetDocumentID ?? node.documentID
            let (parentID, order) = try Self.slot(db, documentID: documentID, placement, excluding: id)
            if let parentID {
                let sub = try Self.subtreeIDs(db, rootID: id)
                guard !sub.contains(parentID) else { throw OutlineError.invalidMove }
            }
            if documentID != node.documentID {
                // Move the whole subtree across documents (cards follow via trigger).
                let sub = try Self.subtreeIDs(db, rootID: id)
                try db.execute(sql: "UPDATE outline_nodes SET parent_id = NULL WHERE id = ?", arguments: [id])
                for nodeID in sub {
                    try db.execute(sql: "UPDATE outline_nodes SET document_id = ? WHERE id = ?", arguments: [documentID, nodeID])
                }
                node.documentID = documentID
            }
            node.parentID = parentID
            node.sortOrder = order
            node.updatedAt = now
            try node.update(db)
        }
    }

    /// Deletes a node with its subtree (cards cascade; review logs keep history).
    public func deleteNode(_ id: RowID) throws {
        try writer.write { db in _ = try OutlineNode.deleteOne(db, key: id) }
    }

    /// Deletes ONLY `id` while promoting its direct children (and their subtrees) into `id`'s parent at `id`'s position (`仅删除当前节点`).
    @discardableResult
    public func deleteSingleNodePromotingChildren(_ id: RowID, now: Date = .now) throws -> [RowID] {
        try writer.write { db in
            let target = try Self.require(db, id)
            let children = try OutlineNode
                .filter(Column("document_id") == target.documentID && Column("parent_id") == id)
                .order(Column("sort_order"), Column("id"))
                .fetchAll(db)
            var promotedIDs: [RowID] = []
            for var child in children {
                guard let cid = child.id else { continue }
                let (newParent, newOrder) = try Self.slot(db, documentID: target.documentID, .before(id), excluding: cid)
                child.parentID = newParent
                child.sortOrder = newOrder
                child.updatedAt = now
                try child.update(db)
                promotedIDs.append(cid)
            }
            _ = try OutlineNode.deleteOne(db, key: id)
            if let pid = target.parentID, let parentNode = try OutlineNode.fetchOne(db, key: pid) {
                try CardSync.sync(db, node: parentNode, now: now)
            }
            return promotedIDs
        }
    }

    /// Deletes several nodes (e.g. a multi-selection).
    public func deleteNodes(_ ids: [RowID]) throws {
        try writer.write { db in _ = try OutlineNode.deleteAll(db, keys: ids) }
    }

    /// Duplicates a subtree right after the original (cards start fresh).
    @discardableResult
    public func duplicate(_ id: RowID, now: Date = .now) throws -> OutlineNode {
        try writer.write { db in
            let root = try Self.require(db, id)
            let tree = OutlineTree(nodes: try Self.nodes(db, documentID: root.documentID))
            func copy(_ source: RowID, placement: Placement) throws -> OutlineNode {
                guard let n = tree[source] else { throw OutlineError.nodeNotFound(source) }
                var clone = try Self.insertNode(db, documentID: n.documentID, placement, content: n.content, note: n.note,
                                                qaMode: n.qaCardMode, isCollapsed: n.isCollapsed, now: now)
                if n.heading != 0 || !n.textStyle.isEmpty || n.textColor != nil || n.highlight != nil || n.isDone
                    || n.customWidth != nil || n.numbering != .none || !n.markers.isEmpty {
                    clone.heading = n.heading
                    clone.textStyle = n.textStyle
                    clone.textColor = n.textColor
                    clone.highlight = n.highlight
                    clone.isDone = n.isDone
                    clone.customWidth = n.customWidth
                    clone.numbering = n.numbering
                    clone.markers = n.markers
                    try clone.update(db)
                }
                for child in tree.children(of: source) {
                    _ = try copy(child, placement: .lastChild(of: clone.id))
                }
                return clone
            }
            return try copy(id, placement: .after(id))
        }
    }

    // MARK: - Helpers

    static func require(_ db: Database, _ id: RowID) throws -> OutlineNode {
        guard let node = try OutlineNode.fetchOne(db, key: id) else { throw OutlineError.nodeNotFound(id) }
        return node
    }

    private func nextOrder(_ db: Database, sql: String, _ arg: RowID?) throws -> Double {
        try Self.nextOrder(db, sql: sql, arg)
    }

    static func nextOrder(_ db: Database, sql: String, _ arg: RowID?) throws -> Double {
        ((try Double.fetchOne(db, sql: sql, arguments: [arg])) ?? 0) + 1
    }

    /// Resolves a placement into `(parentID, sortOrder)`, renormalising sibling
    /// order when fractional gaps become too small.
    static func slot(_ db: Database, documentID: RowID, _ placement: Placement, excluding: RowID? = nil) throws -> (RowID?, Double) {
        func siblings(_ parent: RowID?) throws -> [(RowID, Double)] {
            let rows = try Row.fetchAll(db, sql: """
                SELECT id, sort_order FROM outline_nodes
                WHERE document_id = ? AND parent_id IS ? AND id IS NOT ?
                ORDER BY sort_order, id
                """, arguments: [documentID, parent, excluding])
            return rows.map { ($0["id"], $0["sort_order"]) }
        }
        func between(_ parent: RowID?, _ index: Int) throws -> Double {
            var list = try siblings(parent)
            func value(_ i: Int) -> Double? { (0..<list.count).contains(i) ? list[i].1 : nil }
            var lo = value(index - 1), hi = value(index)
            if let l = lo, let h = hi, h - l < 1e-9 {
                // Renormalise to 1, 2, 3, …
                for (i, item) in list.enumerated() {
                    try db.execute(sql: "UPDATE outline_nodes SET sort_order = ? WHERE id = ?", arguments: [Double(i + 1), item.0])
                }
                list = try siblings(parent)
                lo = value(index - 1); hi = value(index)
            }
            switch (lo, hi) {
            case (nil, nil): return 1
            case (let l?, nil): return l + 1
            case (nil, let h?): return h - 1
            case (let l?, let h?): return (l + h) / 2
            }
        }

        switch placement {
        case .firstChild(let parent):
            return (parent, try between(parent, 0))
        case .lastChild(let parent):
            return (parent, try between(parent, try siblings(parent).count))
        case .after(let sibling), .before(let sibling):
            let ref = try require(db, sibling)
            let list = try siblings(ref.parentID)
            guard let i = list.firstIndex(where: { $0.0 == sibling }) else { throw OutlineError.invalidMove }
            if case .after = placement {
                return (ref.parentID, try between(ref.parentID, i + 1))
            }
            return (ref.parentID, try between(ref.parentID, i))
        }
    }

    static func cleanName(_ s: String, fallback: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : t
    }

    // MARK: - Multi-Step Undo / Redo Snapshot (Preserves Node IDs & Flashcard FSRS Progress)

    public struct DocumentUndoSnapshot: Sendable, Equatable {
        public var documentID: RowID
        public var title: String
        public var mapStructure: MapStructure
        public var mapTheme: MapTheme
        public var mapEdge: MapEdgeStyle
        public var mapNodeShape: MapNodeShape
        public var mapBackgroundHex: String?
        public var mapShowNotes: Bool
        public var mapUniformWidth: Bool
        public var mapCompact: Bool
        public var mapRainbowScheme: MapRainbowScheme
        public var mapBranchColorMode: MapBranchColorMode
        public var mapLayoutMode: MapLayoutMode
        public var mapLineFinish: MapLineFinishStyle
        public var mapRelationsJson: String
        public var mapGroupsJson: String
        public var nodes: [OutlineNode]
        public var cards: [Flashcard]

        public init(
            documentID: RowID,
            title: String,
            mapStructure: MapStructure,
            mapTheme: MapTheme,
            mapEdge: MapEdgeStyle,
            mapNodeShape: MapNodeShape = .roundedRect,
            mapBackgroundHex: String? = nil,
            mapShowNotes: Bool = true,
            mapUniformWidth: Bool = false,
            mapCompact: Bool = false,
            mapRainbowScheme: MapRainbowScheme = .none,
            mapBranchColorMode: MapBranchColorMode = .tinted,
            mapLayoutMode: MapLayoutMode = .tidy,
            mapLineFinish: MapLineFinishStyle = .none,
            mapRelationsJson: String,
            mapGroupsJson: String,
            nodes: [OutlineNode],
            cards: [Flashcard]
        ) {
            self.documentID = documentID
            self.title = title
            self.mapStructure = mapStructure
            self.mapTheme = mapTheme
            self.mapEdge = mapEdge
            self.mapNodeShape = mapNodeShape
            self.mapBackgroundHex = mapBackgroundHex
            self.mapShowNotes = mapShowNotes
            self.mapUniformWidth = mapUniformWidth
            self.mapCompact = mapCompact
            self.mapRainbowScheme = mapRainbowScheme
            self.mapBranchColorMode = mapBranchColorMode
            self.mapLayoutMode = mapLayoutMode
            self.mapLineFinish = mapLineFinish
            self.mapRelationsJson = mapRelationsJson
            self.mapGroupsJson = mapGroupsJson
            self.nodes = nodes
            self.cards = cards
        }
    }

    public func captureUndoSnapshot(_ documentID: RowID) throws -> DocumentUndoSnapshot {
        try database.reader.read { db in
            guard let doc = try Document.fetchOne(db, key: documentID) else {
                throw OutlineError.documentNotFound(documentID)
            }
            let nodes = try Self.nodes(db, documentID: documentID)
            let cards = try Flashcard.filter(Column("document_id") == documentID).order(Column("id")).fetchAll(db)
            return DocumentUndoSnapshot(
                documentID: documentID,
                title: doc.title,
                mapStructure: doc.mapStructure,
                mapTheme: doc.mapTheme,
                mapEdge: doc.mapEdge,
                mapNodeShape: doc.mapNodeShape,
                mapBackgroundHex: doc.mapBackgroundHex,
                mapShowNotes: doc.mapShowNotes,
                mapUniformWidth: doc.mapUniformWidth,
                mapCompact: doc.mapCompact,
                mapRainbowScheme: doc.mapRainbowScheme,
                mapBranchColorMode: doc.mapBranchColorMode,
                mapLayoutMode: doc.mapLayoutMode,
                mapLineFinish: doc.mapLineFinish,
                mapRelationsJson: doc.mapRelationsJson,
                mapGroupsJson: doc.mapGroupsJson,
                nodes: nodes,
                cards: cards
            )
        }
    }

    /// Atomically restores a document's entire outline tree, formatting, XMind annotations,
    /// AND flashcard FSRS scheduling history (even if an entire branch was previously deleted).
    public func restoreUndoSnapshot(_ snapshot: DocumentUndoSnapshot, now: Date = .now) throws {
        try writer.write { db in
            guard var doc = try Document.fetchOne(db, key: snapshot.documentID) else {
                throw OutlineError.documentNotFound(snapshot.documentID)
            }
            doc.title = snapshot.title
            doc.mapStructure = snapshot.mapStructure
            doc.mapTheme = snapshot.mapTheme
            doc.mapEdge = snapshot.mapEdge
            doc.mapNodeShape = snapshot.mapNodeShape
            doc.mapBackgroundHex = snapshot.mapBackgroundHex
            doc.mapShowNotes = snapshot.mapShowNotes
            doc.mapUniformWidth = snapshot.mapUniformWidth
            doc.mapCompact = snapshot.mapCompact
            doc.mapRainbowScheme = snapshot.mapRainbowScheme
            doc.mapBranchColorMode = snapshot.mapBranchColorMode
            doc.mapLayoutMode = snapshot.mapLayoutMode
            doc.mapLineFinish = snapshot.mapLineFinish
            doc.mapRelationsJson = snapshot.mapRelationsJson
            doc.mapGroupsJson = snapshot.mapGroupsJson
            doc.updatedAt = now
            try doc.update(db)

            let targetNodeIDs = Set(snapshot.nodes.compactMap(\.id))
            let existingIDs = Set(try RowID.fetchAll(db, sql: "SELECT id FROM outline_nodes WHERE document_id = ?", arguments: [snapshot.documentID]))

            // 1. Detach parent links on existing nodes first so re-parenting or out-of-order deletes never violate FKs.
            try db.execute(sql: "UPDATE outline_nodes SET parent_id = NULL WHERE document_id = ?", arguments: [snapshot.documentID])

            // 2. Remove nodes that didn't exist in this snapshot.
            let toDelete = existingIDs.subtracting(targetNodeIDs)
            if !toDelete.isEmpty {
                _ = try OutlineNode.deleteAll(db, keys: Array(toDelete))
            }

            // 3. Sort snapshot nodes topologically (parents before children) and upsert preserving exact IDs.
            let tree = OutlineTree(nodes: snapshot.nodes)
            var orderedIDs: [RowID] = []
            func visit(_ parent: RowID?) {
                for childID in tree.children(of: parent) {
                    orderedIDs.append(childID)
                    visit(childID)
                }
            }
            visit(nil)
            // Append any orphan fallback nodes just in case.
            for n in snapshot.nodes {
                if let id = n.id, !orderedIDs.contains(id) { orderedIDs.append(id) }
            }

            let byID = Dictionary(uniqueKeysWithValues: snapshot.nodes.compactMap { n in n.id.map { ($0, n) } })
            for id in orderedIDs {
                guard var node = byID[id] else { continue }
                node.updatedAt = now
                if existingIDs.contains(id) {
                    try node.update(db)
                } else {
                    try node.insert(db)
                }
                try CardSync.rebuildTags(db, node: node)
                _ = try CardSync.sync(db, node: node, now: now)
            }

            // 4. Restore FSRS scheduling state, stars, flags, and familiar status onto reconciled cards.
            for saved in snapshot.cards {
                guard targetNodeIDs.contains(saved.nodeID) else { continue }
                if var current = try Flashcard
                    .filter(Column("node_id") == saved.nodeID && Column("cloze_index") == saved.clozeIndex)
                    .fetchOne(db) {
                    current.cardType = saved.cardType
                    current.isSuspended = saved.isSuspended
                    current.isStarred = saved.isStarred
                    current.flag = saved.flag
                    current.isFamiliar = saved.isFamiliar
                    current.lastGrade = saved.lastGrade
                    current.state = saved.state
                    current.dueAt = saved.dueAt
                    current.stability = saved.stability
                    current.difficulty = saved.difficulty
                    current.elapsedDays = saved.elapsedDays
                    current.scheduledDays = saved.scheduledDays
                    current.learningSteps = saved.learningSteps
                    current.reps = saved.reps
                    current.lapses = saved.lapses
                    current.lastReviewAt = saved.lastReviewAt
                    try current.update(db)
                }
            }
        }
    }

    // MARK: - Smart Batch Card Creation

    /// Batch-enables flashcards across a document (or `rootNodeID` subtree, or explicit `nodeIDs` from marquee box selection):
    /// - Non-empty nodes with children become branch cards (`.children`)
    /// - Non-empty leaf nodes that carry a note become Q&A note cards (`.note`)
    /// Nodes that already have `qaCardMode != .none` are preserved untouched.
    /// Returns the number of newly card-enabled nodes.
    @discardableResult
    public func batchMakeCards(
        documentID: RowID,
        rootNodeID: RowID? = nil,
        nodeIDs: [RowID]? = nil,
        now: Date = .now
    ) throws -> Int {
        try writer.write { db in
            let allNodes = try Self.nodes(db, documentID: documentID)
            let tree = OutlineTree(nodes: allNodes)
            let candidateIDs: [RowID]
            if let nodeIDs, !nodeIDs.isEmpty {
                candidateIDs = nodeIDs
            } else if let rootNodeID {
                candidateIDs = tree.subtree(of: rootNodeID)
            } else {
                var all: [RowID] = []
                for r in tree.roots { all.append(contentsOf: tree.subtree(of: r)) }
                candidateIDs = all
            }

            var enabledCount = 0
            for id in candidateIDs {
                guard var node = tree[id],
                      node.qaCardMode == .none,
                      !node.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if tree.hasChildren(id) {
                    node.qaCardMode = .children
                } else if node.hasNote {
                    node.qaCardMode = .note
                } else {
                    continue
                }
                node.updatedAt = now
                try node.update(db)
                _ = try CardSync.sync(db, node: node, now: now)
                enabledCount += 1
            }
            return enabledCount
        }
    }

    // MARK: - Markdown & OPML Multi-Format Export

    /// Exports a document (or hoisted subtree) as clean, portable Markdown outline
    /// preserving hierarchy, task completion checkboxes, headings, and blockquote notes.
    public func exportMarkdown(documentID: RowID, rootNodeID: RowID? = nil) throws -> String {
        try database.reader.read { db in
            guard let doc = try Document.fetchOne(db, key: documentID) else {
                throw OutlineError.documentNotFound(documentID)
            }
            let tree = OutlineTree(nodes: try Self.nodes(db, documentID: documentID))
            var lines: [String] = []
            let topTitle: String
            let topChildren: [RowID]
            if let rootNodeID, let rootNode = tree[rootNodeID] {
                topTitle = rootNode.content.isEmpty ? doc.title : rootNode.content
                topChildren = tree.children(of: rootNodeID)
            } else {
                topTitle = doc.title
                topChildren = tree.roots
            }
            lines.append("# \(topTitle)")
            lines.append("")

            func emit(_ id: RowID, depth: Int) {
                guard let node = tree[id] else { return }
                let indent = String(repeating: "  ", count: depth)
                let check = node.isDone ? "[x] " : ""
                let text = node.content.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append("\(indent)- \(check)\(text.isEmpty ? "（空白节点）" : text)")
                if let note = node.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    for noteLine in note.split(separator: "\n", omittingEmptySubsequences: false) {
                        lines.append("\(indent)  > \(noteLine)")
                    }
                }
                for child in tree.children(of: id) {
                    emit(child, depth: depth + 1)
                }
            }

            for child in topChildren {
                emit(child, depth: 0)
            }
            return lines.joined(separator: "\n") + "\n"
        }
    }

    /// Exports a document (or hoisted subtree) as standard OPML 2.0 XML compatible with XMind, MindNode, OmniOutliner, etc.
    public func exportOPML(documentID: RowID, rootNodeID: RowID? = nil) throws -> String {
        try database.reader.read { db in
            guard let doc = try Document.fetchOne(db, key: documentID) else {
                throw OutlineError.documentNotFound(documentID)
            }
            let tree = OutlineTree(nodes: try Self.nodes(db, documentID: documentID))
            let topTitle: String
            let topChildren: [RowID]
            if let rootNodeID, let rootNode = tree[rootNodeID] {
                topTitle = rootNode.content.isEmpty ? doc.title : rootNode.content
                topChildren = tree.children(of: rootNodeID)
            } else {
                topTitle = doc.title
                topChildren = tree.roots
            }

            func xmlEscape(_ s: String) -> String {
                s.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                    .replacingOccurrences(of: "\"", with: "&quot;")
                    .replacingOccurrences(of: "\n", with: "&#10;")
            }

            var out: [String] = [
                #"<?xml version="1.0" encoding="UTF-8"?>"#,
                #"<opml version="2.0">"#,
                "  <head><title>\(xmlEscape(topTitle))</title></head>",
                "  <body>",
            ]

            func emit(_ id: RowID, depth: Int) {
                guard let node = tree[id] else { return }
                let pad = String(repeating: "  ", count: depth + 2)
                var attrs = #"text="\#(xmlEscape(node.content))""#
                if let note = node.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    attrs += #" _note="\#(xmlEscape(note))""#
                }
                let kids = tree.children(of: id)
                if kids.isEmpty {
                    out.append("\(pad)<outline \(attrs)/>")
                } else {
                    out.append("\(pad)<outline \(attrs)>")
                    for k in kids { emit(k, depth: depth + 1) }
                    out.append("\(pad)</outline>")
                }
            }

            for child in topChildren {
                emit(child, depth: 0)
            }
            out.append("  </body>")
            out.append("</opml>\n")
            return out.joined(separator: "\n")
        }
    }

    // MARK: - Read-Only Lock, Node Todo, Link & Inline Table (Schema v12)

    public func setDocumentLocked(_ documentID: RowID, locked: Bool, now: Date = .now) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE documents SET is_locked = ?, updated_at = ? WHERE id = ?",
                arguments: [locked, now.timeIntervalSince1970, documentID]
            )
        }
    }

    public func setNodeTodo(_ id: RowID, isTodo: Bool, isDone: Bool? = nil, now: Date = .now) throws {
        try writer.write { db in
            var node = try Self.require(db, id)
            node.isTodo = isTodo
            if let isDone {
                node.isDone = isDone
            } else if !isTodo {
                node.isDone = false
            }
            node.updatedAt = now
            try node.update(db)
        }
    }

    public func setNodeLink(_ id: RowID, url: String?, title: String?, now: Date = .now) throws {
        try writer.write { db in
            var node = try Self.require(db, id)
            let cleanedURL = url?.trimmingCharacters(in: .whitespacesAndNewlines)
            node.linkURL = (cleanedURL?.isEmpty == false) ? cleanedURL : nil
            let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
            node.linkTitle = (cleanedTitle?.isEmpty == false) ? cleanedTitle : nil
            node.updatedAt = now
            try node.update(db)
        }
    }

    public func setNodeTable(_ id: RowID, table: MindMapNodeTable?, now: Date = .now) throws {
        try writer.write { db in
            var node = try Self.require(db, id)
            node.nodeTable = table
            node.updatedAt = now
            try node.update(db)
        }
    }
}

