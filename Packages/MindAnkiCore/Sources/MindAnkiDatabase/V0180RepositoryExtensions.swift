import Foundation
import GRDB
import MindAnkiModels

// MARK: - Cross-Document Bidirectional Wiki-Links (`v0.18.0`)

public struct WikiLinkCandidate: Sendable, Hashable, Identifiable {
    public var id: RowID { nodeID }
    public var nodeID: RowID
    public var documentID: RowID
    public var documentTitle: String
    public var nodeTitle: String

    public init(nodeID: RowID, documentID: RowID, documentTitle: String, nodeTitle: String) {
        self.nodeID = nodeID
        self.documentID = documentID
        self.documentTitle = documentTitle
        self.nodeTitle = nodeTitle
    }
}

public struct BacklinkReference: Sendable, Hashable, Identifiable {
    public var id: RowID { sourceNodeID }
    public var sourceNodeID: RowID
    public var sourceDocumentID: RowID
    public var sourceDocumentTitle: String
    public var snippet: String

    public init(
        sourceNodeID: RowID,
        sourceDocumentID: RowID,
        sourceDocumentTitle: String,
        snippet: String
    ) {
        self.sourceNodeID = sourceNodeID
        self.sourceDocumentID = sourceDocumentID
        self.sourceDocumentTitle = sourceDocumentTitle
        self.snippet = snippet
    }
}

extension OutlineRepository {

    /// Searches active (non-trashed) mind map nodes across all documents for `[[...]]` autocomplete.
    public func searchNodesForWikiLink(
        query: String,
        excludeNodeID: RowID? = nil,
        limit: Int = 20
    ) throws -> [WikiLinkCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return try database.reader.read { db in
            let rows: [Row]
            if trimmed.isEmpty {
                rows = try Row.fetchAll(db, sql: """
                    SELECT n.id AS node_id, n.document_id, d.title AS doc_title, n.content
                    FROM outline_nodes n
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL
                      AND length(trim(n.content)) > 0
                      AND (? IS NULL OR n.id != ?)
                    ORDER BY n.updated_at DESC
                    LIMIT ?
                    """, arguments: [excludeNodeID, excludeNodeID, limit])
            } else {
                let pattern = "%\(trimmed)%"
                rows = try Row.fetchAll(db, sql: """
                    SELECT n.id AS node_id, n.document_id, d.title AS doc_title, n.content
                    FROM outline_nodes n
                    JOIN documents d ON d.id = n.document_id
                    WHERE d.deleted_at IS NULL
                      AND (n.content LIKE ? OR d.title LIKE ?)
                      AND (? IS NULL OR n.id != ?)
                    ORDER BY
                      CASE WHEN n.content LIKE ? THEN 0 ELSE 1 END,
                      n.updated_at DESC
                    LIMIT ?
                    """, arguments: [pattern, pattern, excludeNodeID, excludeNodeID, "\(trimmed)%", limit])
            }
            return rows.map { row in
                let rawContent: String = row["content"] ?? ""
                return WikiLinkCandidate(
                    nodeID: row["node_id"],
                    documentID: row["document_id"],
                    documentTitle: row["doc_title"] ?? "未命名文档",
                    nodeTitle: InlineRichText.plainDisplayText(rawContent)
                )
            }
        }
    }

    /// Returns all active nodes across all documents that contain a `[[...|targetNodeID]]` link to `targetNodeID`.
    public func backlinks(toNodeID targetNodeID: RowID) throws -> [BacklinkReference] {
        let tokenPattern = "%|\(targetNodeID)]]%"
        return try database.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT n.id AS node_id, n.document_id, d.title AS doc_title, n.content, n.note
                FROM outline_nodes n
                JOIN documents d ON d.id = n.document_id
                WHERE d.deleted_at IS NULL
                  AND n.id != ?
                  AND (n.content LIKE ? OR n.note LIKE ?)
                ORDER BY n.updated_at DESC
                LIMIT 60
                """, arguments: [targetNodeID, tokenPattern, tokenPattern])
            return rows.map { row in
                let content: String = row["content"] ?? ""
                let note: String = row["note"] ?? ""
                let display = InlineRichText.plainDisplayText(content.isEmpty ? note : content)
                return BacklinkReference(
                    sourceNodeID: row["node_id"],
                    sourceDocumentID: row["document_id"],
                    sourceDocumentTitle: row["doc_title"] ?? "未命名文档",
                    snippet: String(display.prefix(80))
                )
            }
        }
    }

    /// Resolves the document owning `nodeID` (ignoring soft-deleted documents).
    public func nodeLocation(nodeID: RowID) throws -> (documentID: RowID, documentTitle: String)? {
        try database.reader.read { db -> (documentID: RowID, documentTitle: String)? in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT n.document_id, d.title AS doc_title
                FROM outline_nodes n
                JOIN documents d ON d.id = n.document_id
                WHERE n.id = ? AND d.deleted_at IS NULL
                """, arguments: [nodeID]) else {
                return nil
            }
            return (row["document_id"], row["doc_title"] ?? "未命名文档")
        }
    }

    // MARK: - Box-Select Batch Operations (`v0.18.0`)

    public func batchSetStyle(
        nodeIDs: [RowID],
        textColor: NodeColor? = nil,
        highlightColor: NodeColor? = nil,
        addMarker: NodeMarker? = nil,
        now: Date = .now
    ) throws {
        guard !nodeIDs.isEmpty else { return }
        try database.writer.write { db in
            for id in nodeIDs {
                guard var node = try OutlineNode.fetchOne(db, key: id) else { continue }
                if let textColor { node.textColor = textColor }
                if let highlightColor { node.highlight = highlightColor }
                if let addMarker {
                    var list = node.markerList
                    if !list.contains(addMarker) {
                        list.append(addMarker)
                        node.markerList = list
                    }
                }
                node.updatedAt = now
                try node.update(db)
            }
        }
    }

    public func batchMoveNodes(
        nodeIDs: [RowID],
        toParentID targetParentID: RowID?,
        now: Date = .now
    ) throws {
        let unique = Set(nodeIDs)
        guard !unique.isEmpty else { return }
        // Filter out nodes whose ancestor is also in `unique` to avoid redundant/broken moves.
        let allDocNodes: [OutlineNode] = try database.reader.read { db in
            guard let first = try OutlineNode.fetchOne(db, key: nodeIDs[0]) else { return [] }
            return try Self.nodes(db, documentID: first.documentID)
        }
        let byID = Dictionary(uniqueKeysWithValues: allDocNodes.compactMap { n in n.id.map { ($0, n) } })
        func hasSelectedAncestor(_ id: RowID) -> Bool {
            var cur = byID[id]?.parentID
            while let p = cur {
                if unique.contains(p) { return true }
                cur = byID[p]?.parentID
            }
            return false
        }
        let topLevelSelected = nodeIDs.filter { !hasSelectedAncestor($0) }
        for id in topLevelSelected {
            if let targetParentID, id == targetParentID { continue }
            try? move(id, to: .lastChild(of: targetParentID), now: now)
        }
    }
}
