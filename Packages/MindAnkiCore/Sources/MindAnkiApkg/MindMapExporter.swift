import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import ZIPFoundation

/// Bidirectional standard mind-map exporter supporting XMind Zen (`.xmind`) ZIP archives
/// and FreeMind (`.mm`) XML files.
public struct MindMapExporter: Sendable {
    public enum ExportError: Error, Sendable, CustomStringConvertible {
        case documentNotFound(RowID)
        case archiveCreationFailed

        public var description: String {
            switch self {
            case .documentNotFound(let id): "找不到要导出的文档 (\(id))"
            case .archiveCreationFailed: "创建 XMind 压缩包失败"
            }
        }
    }

    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    // MARK: - XMind Zen (.xmind)

    /// Exports a document (or hoisted subtree) into a standard XMind Zen `.xmind` ZIP archive
    /// containing `content.json`, `metadata.json`, and `manifest.json`.
    public func exportXMindData(documentID: RowID, rootNodeID: RowID? = nil) throws -> Data {
        let outline = OutlineRepository(database)
        guard let doc = try outline.document(documentID) else {
            throw ExportError.documentNotFound(documentID)
        }
        let tree = try outline.tree(for: documentID)

        let sheetID = "sheet-\(documentID)"
        let rootTopic: [String: Any]
        if let rootNodeID, let rootNode = tree[rootNodeID] {
            rootTopic = buildXMindTopic(node: rootNode, tree: tree, doc: doc)
        } else {
            let topLevel = tree.children(of: nil).compactMap { tree[$0] }
            if topLevel.count == 1, let singleRoot = topLevel.first {
                rootTopic = buildXMindTopic(node: singleRoot, tree: tree, doc: doc)
            } else {
                var root: [String: Any] = [
                    "id": "root-\(documentID)",
                    "class": "topic",
                    "title": doc.title.isEmpty ? "中心主题" : doc.title,
                    "structureClass": xmindStructureClass(for: doc.mapStructure),
                ]
                let attached = topLevel.map { buildXMindTopic(node: $0, tree: tree, doc: doc) }
                if !attached.isEmpty {
                    root["children"] = ["attached": attached]
                }
                rootTopic = root
            }
        }

        var sheet: [String: Any] = [
            "id": sheetID,
            "class": "sheet",
            "title": doc.title.isEmpty ? "思维导图" : doc.title,
            "rootTopic": rootTopic,
        ]

        // Cross-node relationships
        let relationships: [[String: Any]] = doc.mapRelations.map { rel in
            var dict: [String: Any] = [
                "id": rel.id,
                "end1Id": "node-\(rel.fromNodeID)",
                "end2Id": "node-\(rel.toNodeID)",
            ]
            if !rel.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dict["title"] = rel.label
            }
            return dict
        }
        if !relationships.isEmpty {
            sheet["relationships"] = relationships
        }

        let contentData = try JSONSerialization.data(withJSONObject: [sheet], options: [.prettyPrinted, .sortedKeys])
        let metadataObj: [String: Any] = [
            "creator": [
                "name": "Memtree",
                "version": "0.14.0",
            ],
            "activeSheetId": sheetID,
        ]
        let metadataData = try JSONSerialization.data(withJSONObject: metadataObj, options: [.prettyPrinted, .sortedKeys])
        let manifestObj: [String: Any] = [
            "file-entries": [
                "content.json": [:] as [String: Any],
                "metadata.json": [:] as [String: Any],
            ],
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifestObj, options: [.prettyPrinted, .sortedKeys])

        let archive = try Archive(accessMode: .create)
        try addEntry(to: archive, path: "content.json", data: contentData)
        try addEntry(to: archive, path: "metadata.json", data: metadataData)
        try addEntry(to: archive, path: "manifest.json", data: manifestData)

        guard let zipData = archive.data else {
            throw ExportError.archiveCreationFailed
        }
        return zipData
    }

    private func addEntry(to archive: Archive, path: String, data: Data) throws {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: .deflate
        ) { position, size in
            let start = Int(position)
            let end = min(start + size, data.count)
            return data.subdata(in: start..<end)
        }
    }

    private func buildXMindTopic(node: OutlineNode, tree: OutlineTree, doc: Document) -> [String: Any] {
        let nodeID = node.id ?? 0
        let cleanTitle = MathAndMediaFormatter.stripImageMarkdown(node.content)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var topic: [String: Any] = [
            "id": "node-\(nodeID)",
            "class": "topic",
            "title": cleanTitle.isEmpty ? "主题" : cleanTitle,
        ]
        if node.parentID == nil {
            topic["structureClass"] = xmindStructureClass(for: doc.mapStructure)
        }
        if node.isCollapsed {
            topic["branch"] = "folded"
        }
        if let note = node.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            topic["notes"] = [
                "plain": ["content": note],
            ]
        }
        let markerIDs = node.markers
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !markerIDs.isEmpty {
            topic["markers"] = markerIDs.map { ["markerId": $0] }
        }
        let kids = tree.children(of: nodeID).compactMap { tree[$0] }
        if !kids.isEmpty {
            topic["children"] = [
                "attached": kids.map { buildXMindTopic(node: $0, tree: tree, doc: doc) },
            ]
        }
        return topic
    }

    private func xmindStructureClass(for structure: MapStructure) -> String {
        switch structure.category {
        case .mindMap: return "org.xmind.ui.map.unbalanced"
        case .logicChart: return "org.xmind.ui.logic.right"
        case .orgChart: return "org.xmind.ui.org-chart.down"
        case .treeChart: return "org.xmind.ui.tree.right"
        case .timeline: return "org.xmind.ui.timeline.horizontal"
        default: return "org.xmind.ui.map.unbalanced"
        }
    }

    // MARK: - FreeMind (.mm)

    /// Exports a document (or hoisted subtree) into a standard FreeMind `.mm` XML document.
    public func exportFreeMindText(documentID: RowID, rootNodeID: RowID? = nil) throws -> String {
        let outline = OutlineRepository(database)
        guard let doc = try outline.document(documentID) else {
            throw ExportError.documentNotFound(documentID)
        }
        let tree = try outline.tree(for: documentID)

        let relationsBySource: [RowID: [MindMapRelation]] = Dictionary(grouping: doc.mapRelations, by: { $0.fromNodeID })
        let boundaryNodeIDs = Set(doc.mapGroups.filter { $0.kind == .boundary }.flatMap(\.nodeIDs))

        var lines: [String] = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<map version="1.0.1">"#,
        ]

        if let rootNodeID, let rootNode = tree[rootNodeID] {
            appendFreeMindNode(
                rootNode,
                tree: tree,
                relationsBySource: relationsBySource,
                boundaryNodeIDs: boundaryNodeIDs,
                indent: "  ",
                into: &lines
            )
        } else {
            let topLevel = tree.children(of: nil).compactMap { tree[$0] }
            if topLevel.count == 1, let singleRoot = topLevel.first {
                appendFreeMindNode(
                    singleRoot,
                    tree: tree,
                    relationsBySource: relationsBySource,
                    boundaryNodeIDs: boundaryNodeIDs,
                    indent: "  ",
                    into: &lines
                )
            } else {
                let escapedTitle = xmlEscape(doc.title.isEmpty ? "中心主题" : doc.title)
                lines.append("  <node ID=\"root-\(documentID)\" TEXT=\"\(escapedTitle)\">")
                for child in topLevel {
                    appendFreeMindNode(
                        child,
                        tree: tree,
                        relationsBySource: relationsBySource,
                        boundaryNodeIDs: boundaryNodeIDs,
                        indent: "    ",
                        into: &lines
                    )
                }
                lines.append("  </node>")
            }
        }

        lines.append("</map>")
        return lines.joined(separator: "\n") + "\n"
    }

    private func appendFreeMindNode(
        _ node: OutlineNode,
        tree: OutlineTree,
        relationsBySource: [RowID: [MindMapRelation]],
        boundaryNodeIDs: Set<RowID>,
        indent: String,
        into lines: inout [String]
    ) {
        let nodeID = node.id ?? 0
        let cleanTitle = MathAndMediaFormatter.stripImageMarkdown(node.content)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let text = xmlEscape(cleanTitle.isEmpty ? "主题" : cleanTitle)
        let foldedAttr = node.isCollapsed ? #" FOLDED="true""# : ""
        let kids = tree.children(of: nodeID).compactMap { tree[$0] }
        let note = node.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let outgoing = relationsBySource[nodeID] ?? []
        let hasCloud = boundaryNodeIDs.contains(nodeID)

        if kids.isEmpty && note.isEmpty && outgoing.isEmpty && !hasCloud {
            lines.append("\(indent)<node ID=\"node-\(nodeID)\" TEXT=\"\(text)\"\(foldedAttr)/>")
            return
        }

        lines.append("\(indent)<node ID=\"node-\(nodeID)\" TEXT=\"\(text)\"\(foldedAttr)>")
        if hasCloud {
            lines.append("\(indent)  <cloud/>")
        }
        if !note.isEmpty {
            lines.append("\(indent)  <richcontent TYPE=\"NOTE\"><html><head/><body><p>\(xmlEscape(note))</p></body></html></richcontent>")
        }
        for rel in outgoing {
            let labelAttr = rel.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ""
                : #" MIDDLE_LABEL="\#(xmlEscape(rel.label))""#
            lines.append("\(indent)  <arrowlink DESTINATION=\"node-\(rel.toNodeID)\"\(labelAttr)/>")
        }
        for child in kids {
            appendFreeMindNode(
                child,
                tree: tree,
                relationsBySource: relationsBySource,
                boundaryNodeIDs: boundaryNodeIDs,
                indent: indent + "  ",
                into: &lines
            )
        }
        lines.append("\(indent)</node>")
    }

    private func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
