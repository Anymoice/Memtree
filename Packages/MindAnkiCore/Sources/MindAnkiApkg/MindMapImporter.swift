import Foundation
import GRDB
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import ZIPFoundation

/// Parsed in-memory mind map tree ready for preview or database insertion.
public struct ParsedMindMap: Sendable, Hashable {
    public struct Topic: Sendable, Hashable {
        public var sourceID: String?
        public var title: String
        public var note: String?
        public var isCollapsed: Bool
        public var isDone: Bool
        public var markers: [NodeMarker]
        public var children: [Topic]

        public init(
            sourceID: String? = nil,
            title: String,
            note: String? = nil,
            isCollapsed: Bool = false,
            isDone: Bool = false,
            markers: [NodeMarker] = [],
            children: [Topic] = []
        ) {
            self.sourceID = sourceID
            self.title = title
            self.note = note
            self.isCollapsed = isCollapsed
            self.isDone = isDone
            self.markers = markers
            self.children = children
        }

        public var totalNodes: Int {
            1 + children.reduce(0) { $0 + $1.totalNodes }
        }

        public var maxDepth: Int {
            children.isEmpty ? 1 : 1 + (children.map(\.maxDepth).max() ?? 0)
        }
    }

    public struct RelationDraft: Sendable, Hashable {
        public var fromSourceID: String
        public var toSourceID: String
        public var label: String
    }

    public var title: String
    public var rootNote: String?
    public var topics: [Topic]
    public var relations: [RelationDraft]

    public init(
        title: String,
        rootNote: String? = nil,
        topics: [Topic],
        relations: [RelationDraft] = []
    ) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "导入的思维导图" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rootNote = rootNote
        self.topics = topics
        self.relations = relations
    }

    public var totalNodes: Int {
        topics.reduce(0) { $0 + $1.totalNodes }
    }

    public var maxDepth: Int {
        topics.map(\.maxDepth).max() ?? 0
    }
}

public enum MindMapImportError: Error, LocalizedError, Sendable {
    case unreadableFile
    case invalidXMindArchive
    case emptyContent

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: "无法读取该文件内容"
        case .invalidXMindArchive: "无法解析该 XMind 文件结构"
        case .emptyContent: "未识别出有效的导图节点内容"
        }
    }
}

/// Multi-format mind map & AI text structure importer:
/// - `.xmind` (XMind Zen / 2020+ `content.json` and XMind 8 `content.xml`)
/// - `.opml` / `.xml` (OPML 1.0 / 2.0 outlines)
/// - `.mm` (FreeMind / FreePlane mind maps)
/// - `.json` (JSON topic hierarchies)
/// - `.md` / `.txt` & pasted AI-generated structures (Markdown headings, nested lists,
///   numbered outlines, ASCII `├── / └──` trees, Mermaid `mindmap` blocks)
public struct MindMapImporter: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    public static let supportedExtensions: Set<String> = [
        "xmind", "opml", "mm", "md", "markdown", "txt", "json", "xml",
    ]

    // MARK: - File Parsing

    public static func parseFile(at url: URL) throws -> [ParsedMindMap] {
        let ext = url.pathExtension.lowercased()
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        if ext == "xmind" {
            return try parseXMind(at: url, fallbackTitle: fallbackTitle)
        }
        guard let data = try? Data(contentsOf: url) else {
            throw MindMapImportError.unreadableFile
        }
        // Check ZIP magic header in case an `.xmind` had a renamed extension.
        if data.count >= 4, data[0] == 0x50, data[1] == 0x4B, data[2] == 0x03, data[3] == 0x04 {
            if let maps = try? parseXMind(at: url, fallbackTitle: fallbackTitle), !maps.isEmpty {
                return maps
            }
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw MindMapImportError.unreadableFile
        }
        switch ext {
        case "opml":
            if let map = parseOPML(text, fallbackTitle: fallbackTitle) { return [map] }
        case "mm":
            if let map = parseFreeMind(text, fallbackTitle: fallbackTitle) { return [map] }
        case "xml":
            if let map = parseOPML(text, fallbackTitle: fallbackTitle) ?? parseFreeMind(text, fallbackTitle: fallbackTitle) {
                return [map]
            }
        case "json":
            if let map = parseJSONTree(data, fallbackTitle: fallbackTitle) { return [map] }
        default:
            break
        }
        // Auto-detect XML / JSON / Markdown / AI text.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<") {
            if let map = parseOPML(trimmed, fallbackTitle: fallbackTitle) ?? parseFreeMind(trimmed, fallbackTitle: fallbackTitle) {
                return [map]
            }
        }
        if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
           let map = parseJSONTree(Data(trimmed.utf8), fallbackTitle: fallbackTitle) {
            return [map]
        }
        let parsed = parseAIStructure(text, suggestedTitle: fallbackTitle)
        guard !parsed.topics.isEmpty else { throw MindMapImportError.emptyContent }
        return [parsed]
    }

    // MARK: - Database Insertion

    /// Creates one or more new Mind Map documents from parsed maps.
    @discardableResult
    public func importDocuments(
        _ maps: [ParsedMindMap],
        into folderID: RowID? = nil,
        dailyNewLimit: Int = Document.defaultDailyNewLimit,
        mapStructure: MapStructure = .balanced,
        mapTheme: MapTheme = .mistSlate,
        mapEdge: MapEdgeStyle = .elbow,
        now: Date = .now
    ) throws -> [Document] {
        guard !maps.isEmpty else { throw MindMapImportError.emptyContent }
        let outline = OutlineRepository(database)
        var created: [Document] = []
        for map in maps {
            let doc = try outline.createDocument(
                title: map.title,
                folderID: folderID,
                dailyNewLimit: dailyNewLimit,
                mapStructure: mapStructure,
                mapTheme: mapTheme,
                mapEdge: mapEdge,
                now: now
            )
            let docID = doc.id!
            try database.writer.write { db in
                // Remove the empty placeholder node created by `createDocument`.
                try db.execute(sql: "DELETE FROM outline_nodes WHERE document_id = ?", arguments: [docID])
                var idMap: [String: RowID] = [:]
                try Self.insertTopics(db, topics: map.topics, documentID: docID, parentID: nil, idMap: &idMap, now: now)
                if map.topics.isEmpty {
                    _ = try OutlineRepository.insertNode(db, documentID: docID, .lastChild(of: nil), content: map.title, note: map.rootNote, now: now)
                }
                if !map.relations.isEmpty {
                    let builtRelations = map.relations.compactMap { draft -> MindMapRelation? in
                        guard let a = idMap[draft.fromSourceID], let b = idMap[draft.toSourceID], a != b else { return nil }
                        return MindMapRelation(fromNodeID: a, toNodeID: b, label: draft.label)
                    }
                    if !builtRelations.isEmpty, var freshDoc = try Document.fetchOne(db, key: docID) {
                        freshDoc.mapRelations = builtRelations
                        try freshDoc.update(db)
                    }
                }
            }
            if let reloaded = try database.reader.read({ try Document.fetchOne($0, key: docID) }) {
                created.append(reloaded)
            } else {
                created.append(doc)
            }
        }
        return created
    }

    /// Appends a parsed structure under an existing node (or top level when `parentID == nil`) of an open document.
    @discardableResult
    public func insertIntoDocument(
        _ map: ParsedMindMap,
        documentID: RowID,
        under parentID: RowID?,
        includeRootAsTopic: Bool = false,
        now: Date = .now
    ) throws -> Int {
        let topicsToInsert: [ParsedMindMap.Topic]
        if includeRootAsTopic {
            topicsToInsert = [ParsedMindMap.Topic(title: map.title, note: map.rootNote, children: map.topics)]
        } else {
            topicsToInsert = map.topics
        }
        guard !topicsToInsert.isEmpty else { throw MindMapImportError.emptyContent }
        return try database.writer.write { db in
            var idMap: [String: RowID] = [:]
            try Self.insertTopics(db, topics: topicsToInsert, documentID: documentID, parentID: parentID, idMap: &idMap, now: now)
            return topicsToInsert.reduce(0) { $0 + $1.totalNodes }
        }
    }

    private static func insertTopics(
        _ db: Database,
        topics: [ParsedMindMap.Topic],
        documentID: RowID,
        parentID: RowID?,
        idMap: inout [String: RowID],
        now: Date
    ) throws {
        for topic in topics {
            var node = try OutlineRepository.insertNode(
                db,
                documentID: documentID,
                .lastChild(of: parentID),
                content: topic.title,
                note: topic.note,
                isCollapsed: topic.isCollapsed,
                now: now
            )
            if topic.isDone || !topic.markers.isEmpty {
                node.isDone = topic.isDone
                node.markerList = topic.markers
                try node.update(db)
            }
            if let sid = topic.sourceID, let nid = node.id {
                idMap[sid] = nid
            }
            if !topic.children.isEmpty {
                try insertTopics(db, topics: topic.children, documentID: documentID, parentID: node.id, idMap: &idMap, now: now)
            }
        }
    }

    // MARK: - 1. XMind (.xmind ZIP: content.json or content.xml)

    public static func parseXMind(at url: URL, fallbackTitle: String = "XMind 导图") throws -> [ParsedMindMap] {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw MindMapImportError.invalidXMindArchive
        }
        if let jsonEntry = archive["content.json"] {
            var data = Data()
            _ = try archive.extract(jsonEntry) { chunk in data.append(chunk) }
            let maps = try parseXMindContentJSON(data, fallbackTitle: fallbackTitle)
            if !maps.isEmpty { return maps }
        }
        if let xmlEntry = archive["content.xml"] {
            var data = Data()
            _ = try archive.extract(xmlEntry) { chunk in data.append(chunk) }
            if let xml = String(data: data, encoding: .utf8) {
                let maps = parseXMindContentXML(xml, fallbackTitle: fallbackTitle)
                if !maps.isEmpty { return maps }
            }
        }
        throw MindMapImportError.invalidXMindArchive
    }

    public static func parseXMindContentJSON(_ data: Data, fallbackTitle: String = "XMind 导图") throws -> [ParsedMindMap] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else {
            throw MindMapImportError.invalidXMindArchive
        }
        let sheets: [[String: Any]]
        if let arr = raw as? [[String: Any]] {
            sheets = arr
        } else if let single = raw as? [String: Any] {
            sheets = [single]
        } else {
            return []
        }

        return sheets.compactMap { sheet -> ParsedMindMap? in
            guard let root = sheet["rootTopic"] as? [String: Any] else { return nil }
            let rootTopic = parseXMindJSONTopic(root)
            let title = rootTopic.title.isEmpty ? ((sheet["title"] as? String) ?? fallbackTitle) : rootTopic.title
            let rels = (sheet["relationships"] as? [[String: Any]] ?? []).compactMap { r -> ParsedMindMap.RelationDraft? in
                guard let a = r["end1Id"] as? String, let b = r["end2Id"] as? String else { return nil }
                let label = (r["title"] as? String) ?? ""
                return ParsedMindMap.RelationDraft(fromSourceID: a, toSourceID: b, label: label)
            }
            return ParsedMindMap(title: title, rootNote: rootTopic.note, topics: rootTopic.children, relations: rels)
        }
    }

    private static func parseXMindJSONTopic(_ dict: [String: Any]) -> ParsedMindMap.Topic {
        var title = (dict["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let labels = dict["labels"] as? [String] {
            for label in labels {
                let clean = label.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "_")
                if !clean.isEmpty { title += " #\(clean)" }
            }
        }
        var note: String?
        if let notes = dict["notes"] as? [String: Any],
           let plain = notes["plain"] as? [String: Any],
           let content = plain["content"] as? String {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { note = trimmed }
        }
        let collapsed = (dict["branch"] as? String) == "folded"
        var markers: [NodeMarker] = []
        if let rawMarkers = dict["markers"] as? [[String: Any]] {
            for m in rawMarkers {
                if let mid = (m["markerId"] as? String)?.lowercased(), let mapped = mapXMindMarker(mid) {
                    markers = NodeMarker.toggled(mapped, in: markers)
                }
            }
        }
        var children: [ParsedMindMap.Topic] = []
        if let childObj = dict["children"] as? [String: Any] {
            if let attached = childObj["attached"] as? [[String: Any]] {
                children += attached.map(parseXMindJSONTopic)
            }
            if let detached = childObj["detached"] as? [[String: Any]] {
                children += detached.map(parseXMindJSONTopic)
            }
        }
        return ParsedMindMap.Topic(
            sourceID: dict["id"] as? String,
            title: title,
            note: note,
            isCollapsed: collapsed,
            isDone: markers.contains(.prog100),
            markers: markers,
            children: children
        )
    }

    private static func mapXMindMarker(_ id: String) -> NodeMarker? {
        if id.contains("priority-1") { return .p1 }
        if id.contains("priority-2") { return .p2 }
        if id.contains("priority-3") { return .p3 }
        if id.contains("priority-4") { return .p4 }
        if id.contains("priority-") { return .p5 }
        if id.contains("task-start") || id.contains("task-oct") { return .prog0 }
        if id.contains("task-quarter") || id.contains("task-3oct") { return .prog25 }
        if id.contains("task-half") { return .prog50 }
        if id.contains("task-3quar") || id.contains("task-7oct") { return .prog75 }
        if id.contains("task-done") { return .prog100 }
        if id.contains("star") { return .star }
        if id.contains("flag-red") { return .flagRed }
        if id.contains("flag") { return .flagBlue }
        if id.contains("heart") { return .heart }
        if id.contains("fire") { return .fire }
        if id.contains("question") || id.contains("help") { return .question }
        if id.contains("exclam") || id.contains("warn") { return .warning }
        if id.contains("idea") || id.contains("bulb") { return .idea }
        return nil
    }

    // MARK: - 2. XMind Classic XML / OPML / FreeMind (Pure-Swift XML Tree)

    private static func parseXMindContentXML(_ xml: String, fallbackTitle: String) -> [ParsedMindMap] {
        guard let root = MiniXML.parse(xml) else { return [] }
        let sheets = root.descendants(named: "sheet")
        let targets = sheets.isEmpty ? [root] : sheets
        return targets.compactMap { sheet -> ParsedMindMap? in
            guard let topTopic = sheet.firstChild(named: "topic") else { return nil }
            let parsed = convertXMindXMLTopic(topTopic)
            let title = parsed.title.isEmpty ? fallbackTitle : parsed.title
            return ParsedMindMap(title: title, rootNote: parsed.note, topics: parsed.children)
        }
    }

    private static func convertXMindXMLTopic(_ el: MiniXML.Element) -> ParsedMindMap.Topic {
        let title = el.firstChild(named: "title")?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = el.firstChild(named: "notes")?.descendants(named: "plain").first?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var kids: [ParsedMindMap.Topic] = []
        if let childrenEl = el.firstChild(named: "children") {
            for topicsEl in childrenEl.children(named: "topics") {
                for t in topicsEl.children(named: "topic") {
                    kids.append(convertXMindXMLTopic(t))
                }
            }
        }
        return ParsedMindMap.Topic(
            sourceID: el.attributes["id"],
            title: title,
            note: (note?.isEmpty == false) ? note : nil,
            isCollapsed: el.attributes["branch"] == "folded",
            children: kids
        )
    }

    public static func parseOPML(_ xml: String, fallbackTitle: String = "OPML 导图") -> ParsedMindMap? {
        guard let root = MiniXML.parse(xml) else { return nil }
        let opml = root.name == "opml" ? root : root.descendants(named: "opml").first
        guard let opml, let body = opml.firstChild(named: "body") else { return nil }
        let headTitle = opml.firstChild(named: "head")?.firstChild(named: "title")?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        func convert(_ el: MiniXML.Element) -> ParsedMindMap.Topic {
            let text = (el.attributes["text"] ?? el.attributes["title"] ?? el.text).trimmingCharacters(in: .whitespacesAndNewlines)
            let note = (el.attributes["_note"] ?? el.attributes["note"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            let kids = el.children(named: "outline").map(convert)
            return ParsedMindMap.Topic(
                title: text,
                note: (note?.isEmpty == false) ? note : nil,
                children: kids
            )
        }
        let outlines = body.children(named: "outline").map(convert)
        guard !outlines.isEmpty else { return nil }
        // Single root outline becomes the document title if head has no distinct title.
        if outlines.count == 1, !outlines[0].children.isEmpty, (headTitle == nil || headTitle!.isEmpty) {
            return ParsedMindMap(title: outlines[0].title, rootNote: outlines[0].note, topics: outlines[0].children)
        }
        return ParsedMindMap(title: (headTitle?.isEmpty == false) ? headTitle! : fallbackTitle, topics: outlines)
    }

    public static func parseFreeMind(_ xml: String, fallbackTitle: String = "FreeMind 导图") -> ParsedMindMap? {
        guard let root = MiniXML.parse(xml) else { return nil }
        let mapEl = root.name == "map" ? root : root.descendants(named: "map").first
        guard let mapEl, let topNode = mapEl.firstChild(named: "node") else { return nil }
        var relations: [ParsedMindMap.RelationDraft] = []
        func convert(_ el: MiniXML.Element) -> ParsedMindMap.Topic {
            let text = (el.attributes["TEXT"] ?? el.attributes["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let id = el.attributes["ID"] ?? el.attributes["id"]
            var note: String?
            for rc in el.children(named: "richcontent") where (rc.attributes["TYPE"] ?? "").uppercased() == "NOTE" {
                let plain = rc.allText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !plain.isEmpty { note = plain }
            }
            if let id {
                for link in el.children(named: "arrowlink") {
                    if let dest = link.attributes["DESTINATION"] {
                        relations.append(.init(fromSourceID: id, toSourceID: dest, label: ""))
                    }
                }
            }
            let kids = el.children(named: "node").map(convert)
            return ParsedMindMap.Topic(
                sourceID: id,
                title: text,
                note: note,
                isCollapsed: el.attributes["FOLDED"] == "true",
                children: kids
            )
        }
        let top = convert(topNode)
        return ParsedMindMap(
            title: top.title.isEmpty ? fallbackTitle : top.title,
            rootNote: top.note,
            topics: top.children,
            relations: relations
        )
    }

    // MARK: - 3. Generic / AI JSON Tree

    public static func parseJSONTree(_ data: Data, fallbackTitle: String = "导入的导图") -> ParsedMindMap? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return nil }
        func convert(_ dict: [String: Any]) -> ParsedMindMap.Topic? {
            let titleKeys = ["title", "text", "topic", "name", "content", "label"]
            let title = titleKeys.lazy.compactMap { dict[$0] as? String }.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let noteKeys = ["note", "notes", "description", "summary", "detail"]
            let note = noteKeys.lazy.compactMap { dict[$0] as? String }.first?.trimmingCharacters(in: .whitespacesAndNewlines)
            let childKeys = ["children", "topics", "subtopics", "items", "nodes", "branches"]
            var kids: [ParsedMindMap.Topic] = []
            for key in childKeys {
                if let arr = dict[key] as? [[String: Any]] {
                    kids = arr.compactMap(convert)
                    break
                } else if let strArr = dict[key] as? [String] {
                    kids = strArr.map { ParsedMindMap.Topic(title: $0) }
                    break
                }
            }
            guard !title.isEmpty || !kids.isEmpty else { return nil }
            return ParsedMindMap.Topic(title: title, note: (note?.isEmpty == false) ? note : nil, children: kids)
        }

        if let dict = raw as? [String: Any] {
            if let root = dict["rootTopic"] as? [String: Any] ?? dict["root"] as? [String: Any], let t = convert(root) {
                return ParsedMindMap(title: t.title.isEmpty ? fallbackTitle : t.title, rootNote: t.note, topics: t.children)
            }
            if let t = convert(dict) {
                if !t.children.isEmpty {
                    return ParsedMindMap(title: t.title.isEmpty ? fallbackTitle : t.title, rootNote: t.note, topics: t.children)
                }
            }
        } else if let arr = raw as? [[String: Any]] {
            // Check if it's XMind JSON array first
            if let xmind = try? parseXMindContentJSON(data, fallbackTitle: fallbackTitle), !xmind.isEmpty {
                return xmind.first
            }
            let topics = arr.compactMap(convert)
            if !topics.isEmpty {
                return ParsedMindMap(title: fallbackTitle, topics: topics)
            }
        }
        return nil
    }

    // MARK: - 4. Markdown & AI Structure Recognition

    /// Recognises structured hierarchies produced by AI (ChatGPT / Claude / DeepSeek / Gemini)
    /// or Markdown outlines: headings (`#`..`######`), indented bullets, numbered lists (`1.1`),
    /// task checkboxes (`- [x]`), ASCII trees (`├──`, `└──`), Mermaid `mindmap`, and notes (`> ...`).
    public static func parseAIStructure(_ rawText: String, suggestedTitle: String? = nil) -> ParsedMindMap {
        let stripped = stripOuterCodeFence(rawText)
        let lines = stripped
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        // Detect Mermaid `mindmap`
        let nonEmpty = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = nonEmpty.first, first == "mindmap" || first.hasPrefix("mindmap ") {
            return parseMermaidMindmap(lines, suggestedTitle: suggestedTitle)
        }

        struct Entry {
            var level: Int
            var title: String
            var note: String?
            var isDone: Bool = false
            var children: [Entry] = []
        }

        var flat: [(level: Int, title: String, isDone: Bool, isNoteOnly: Bool)] = []
        var lastHeadingLevel = 0
        var detectedDocTitle: String?

        for rawLine in lines {
            let trimmedRight = rawLine.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let trimmed = trimmedRight.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "---" || trimmed == "***" || trimmed.hasPrefix("```") {
                continue
            }

            // 1. Blockquote / explicit Note line attaches to previous node!
            if trimmed.hasPrefix(">") {
                let noteText = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !noteText.isEmpty {
                    flat.append((0, noteText, false, true))
                }
                continue
            }
            for prefix in ["备注：", "备注:", "说明：", "说明:", "Note:", "NOTE:"] {
                if trimmed.hasPrefix(prefix), !flat.isEmpty {
                    let noteText = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    if !noteText.isEmpty {
                        flat.append((0, noteText, false, true))
                    }
                    continue
                }
            }

            // 2. Markdown Heading: `#` ... `######`
            if let heading = matchHeading(trimmed) {
                lastHeadingLevel = heading.level
                flat.append((heading.level * 100, cleanInline(heading.text), false, false))
                continue
            }

            // 3. ASCII / Unicode Tree (`│   ├── Topic` or `└── Topic`)
            if let treeItem = matchASCIITree(rawLine) {
                let base = lastHeadingLevel * 100
                flat.append((base + (treeItem.depth + 2) * 10, cleanInline(treeItem.text), false, false))
                continue
            }

            // 4. Bulleted / Checkbox / Numbered line
            let indentCols = leadingIndentColumns(rawLine)
            let (body, isDone, dottedDepth) = stripListMarker(trimmed)
            let cleaned = cleanInline(body)
            guard !cleaned.isEmpty else { continue }

            if let dottedDepth, indentCols == 0 {
                // Multi-part numbering like `1.1` (depth 2) or `1.1.1` (depth 3)
                let base = lastHeadingLevel * 100
                flat.append((base + dottedDepth * 10, cleaned, isDone, false))
            } else {
                let indentDepth = (indentCols / 2) + 1
                let base = lastHeadingLevel * 100
                flat.append((base + indentDepth * 10, cleaned, isDone, false))
            }
        }

        // Attach note lines to their immediately preceding item, and fold into a tree via stack.
        var rootChildren: [Entry] = []
        var stack: [Entry] = []

        func flush(downTo minLevel: Int) {
            while stack.count > 1, stack.last!.level >= minLevel {
                let child = stack.removeLast()
                stack[stack.count - 1].children.append(child)
            }
            if stack.count == 1, stack[0].level >= minLevel {
                rootChildren.append(stack.removeLast())
            }
        }

        for item in flat {
            if item.isNoteOnly {
                if !stack.isEmpty {
                    let prev = stack[stack.count - 1].note
                    stack[stack.count - 1].note = prev == nil ? item.title : "\(prev!)\n\(item.title)"
                } else if !rootChildren.isEmpty {
                    let prev = rootChildren[rootChildren.count - 1].note
                    rootChildren[rootChildren.count - 1].note = prev == nil ? item.title : "\(prev!)\n\(item.title)"
                }
                continue
            }
            flush(downTo: item.level)
            stack.append(Entry(level: item.level, title: item.title, note: nil, isDone: item.isDone))
        }
        flush(downTo: Int.min)

        func toTopic(_ e: Entry) -> ParsedMindMap.Topic {
            ParsedMindMap.Topic(
                title: e.title,
                note: e.note,
                isDone: e.isDone,
                children: e.children.map(toTopic)
            )
        }

        var topics = rootChildren.map(toTopic)
        var rootNote: String?
        if topics.count == 1, !topics[0].children.isEmpty, (suggestedTitle == nil || suggestedTitle!.trimmingCharacters(in: .whitespaces).isEmpty) {
            detectedDocTitle = topics[0].title
            rootNote = topics[0].note
            topics = topics[0].children
        } else if topics.count == 1, !topics[0].children.isEmpty, let firstFlat = flat.first(where: { !$0.isNoteOnly }), firstFlat.level == 100 {
            // Single `# H1` title at top of file
            detectedDocTitle = topics[0].title
            rootNote = topics[0].note
            topics = topics[0].children
        }

        let finalTitle = detectedDocTitle
            ?? suggestedTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? topics.first?.title
            ?? "AI 思维导图"
        return ParsedMindMap(title: finalTitle, rootNote: rootNote, topics: topics)
    }

    private static func parseMermaidMindmap(_ lines: [String], suggestedTitle: String?) -> ParsedMindMap {
        var filtered: [(indent: Int, text: String)] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t == "mindmap" || t.hasPrefix("mindmap ") || t.hasPrefix("%%") || t.hasPrefix("::icon") { continue }
            filtered.append((leadingIndentColumns(line), cleanMermaidNode(t)))
        }
        let rewritten = filtered.map { String(repeating: " ", count: $0.indent) + "- " + $0.text }.joined(separator: "\n")
        return parseAIStructure(rewritten, suggestedTitle: suggestedTitle)
    }

    private static func cleanMermaidNode(_ raw: String) -> String {
        var s = raw
        // Strip root((Title)), id[Title], id(Title), id{{Title}}
        for (open, close) in [("((", "))"), ("{{", "}}"), ("([", "])"), ("[", "]"), ("(", ")")] {
            if let r1 = s.range(of: open), let r2 = s.range(of: close, options: .backwards), r1.upperBound <= r2.lowerBound {
                s = String(s[r1.upperBound..<r2.lowerBound])
                break
            }
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    }

    private static func stripOuterCodeFence(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("```"), t.hasSuffix("```") else { return text }
        var lines = t.components(separatedBy: "\n")
        if lines.count >= 3 {
            lines.removeFirst()
            lines.removeLast()
            // Only unwrap if there isn't another closing fence inside
            if !lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) {
                return lines.joined(separator: "\n")
            }
        }
        return text
    }

    private static func matchHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (hashes, text)
    }

    private static func matchASCIITree(_ line: String) -> (depth: Int, text: String)? {
        guard line.contains("├") || line.contains("└") else { return nil }
        guard let branchIdx = line.firstIndex(where: { $0 == "├" || $0 == "└" }) else { return nil }
        let prefix = line[..<branchIdx]
        var cols = 0
        for ch in prefix {
            cols += (ch == "\t") ? 4 : 1
        }
        let depth = cols / 3
        var after = String(line[line.index(after: branchIdx)...])
        while let f = after.first, f == "─" || f == "-" || f == " " {
            after.removeFirst()
        }
        return after.isEmpty ? nil : (depth, after)
    }

    private static func leadingIndentColumns(_ line: String) -> Int {
        var cols = 0
        for ch in line {
            if ch == " " { cols += 1 }
            else if ch == "\t" { cols += 4 }
            else { break }
        }
        return cols
    }

    private static func stripListMarker(_ s: String) -> (text: String, isDone: Bool, dottedDepth: Int?) {
        var cur = s
        // Checkboxes after bullet: `- [x] item` / `* [ ] item`
        for bullet in ["- [x] ", "- [X] ", "* [x] ", "* [X] "] {
            if cur.hasPrefix(bullet) {
                return (String(cur.dropFirst(bullet.count)), true, nil)
            }
        }
        for bullet in ["- [ ] ", "* [ ] ", "- ", "* ", "+ ", "• ", "· ", "▪ ", "▫ "] {
            if cur.hasPrefix(bullet) {
                cur = String(cur.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
                return (cur, false, nil)
            }
        }
        // Dotted / numeric markers: `1. `, `1.2 `, `1.2.3 `, `1) `, `(1) `
        if let match = cur.range(of: #"^(\d+(?:\.\d+)+)[.)、\s]+"#, options: .regularExpression) {
            let token = cur[..<match.upperBound].trimmingCharacters(in: CharacterSet(charactersIn: ".)、 \t"))
            let parts = token.split(separator: ".").count
            let rest = String(cur[match.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return (rest, false, parts) }
        }
        if let match = cur.range(of: #"^(?:\(\d+\)|（\d+）|\d+[.)、]|[一二三四五六七八九十]+[、.]|（[一二三四五六七八九十]+）|[①②③④⑤⑥⑦⑧⑨⑩])\s*"#, options: .regularExpression) {
            let rest = String(cur[match.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return (rest, false, nil) }
        }
        return (cur, false, nil)
    }

    private static func cleanInline(_ s: String) -> String {
        var out = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Unwrap outer `**Title**` if the entire line is bolded by AI
        if out.hasPrefix("**"), out.hasSuffix("**"), out.count > 4 {
            let inner = String(out.dropFirst(2).dropLast(2))
            if !inner.contains("**") { out = inner }
        }
        return out
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Lightweight Cross-Platform XML Tree (macOS / iOS / Linux)

enum MiniXML {
    struct Element {
        var name: String
        var attributes: [String: String] = [:]
        var text: String = ""
        var elements: [Element] = []

        func firstChild(named target: String) -> Element? {
            elements.first { $0.name.caseInsensitiveCompare(target) == .orderedSame }
        }

        func children(named target: String) -> [Element] {
            elements.filter { $0.name.caseInsensitiveCompare(target) == .orderedSame }
        }

        func descendants(named target: String) -> [Element] {
            var out: [Element] = []
            for child in elements {
                if child.name.caseInsensitiveCompare(target) == .orderedSame { out.append(child) }
                out += child.descendants(named: target)
            }
            return out
        }

        var allText: String {
            ([text] + elements.map(\.allText)).joined(separator: " ")
        }
    }

    static func parse(_ xml: String) -> Element? {
        var i = xml.startIndex
        let end = xml.endIndex
        var stack: [Element] = [Element(name: "__root__")]

        while i < end {
            guard let lt = xml[i...].firstIndex(of: "<") else {
                stack[stack.count - 1].text += decodeEntities(String(xml[i..<end]))
                break
            }
            if lt > i {
                stack[stack.count - 1].text += decodeEntities(String(xml[i..<lt]))
            }
            let afterLt = xml.index(after: lt)
            if afterLt >= end { break }

            // Comments `<!-- ... -->`
            if xml[lt...].hasPrefix("<!--") {
                if let close = xml.range(of: "-->", range: afterLt..<end) {
                    i = close.upperBound
                    continue
                } else { break }
            }
            // CDATA `<![CDATA[ ... ]]>`
            if xml[lt...].hasPrefix("<![CDATA[") {
                let start = xml.index(lt, offsetBy: 9)
                if let close = xml.range(of: "]]>", range: start..<end) {
                    stack[stack.count - 1].text += String(xml[start..<close.lowerBound])
                    i = close.upperBound
                    continue
                } else { break }
            }
            // Processing instruction `<? ... ?>` or `<!DOCTYPE ...>`
            if xml[afterLt] == "?" || xml[afterLt] == "!" {
                if let gt = xml[afterLt...].firstIndex(of: ">") {
                    i = xml.index(after: gt)
                    continue
                } else { break }
            }

            guard let gt = findTagClose(in: xml, from: afterLt) else { break }
            let rawTag = String(xml[afterLt..<gt]).trimmingCharacters(in: .whitespacesAndNewlines)
            i = xml.index(after: gt)

            if rawTag.hasPrefix("/") {
                let closeName = rawTag.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
                if stack.count > 1, stack.last!.name.caseInsensitiveCompare(closeName) == .orderedSame {
                    let finished = stack.removeLast()
                    stack[stack.count - 1].elements.append(finished)
                }
            } else {
                let selfClosing = rawTag.hasSuffix("/")
                let body = selfClosing ? String(rawTag.dropLast()) : rawTag
                let (tagName, attrs) = parseTagHeader(body)
                guard !tagName.isEmpty else { continue }
                let el = Element(name: tagName, attributes: attrs)
                if selfClosing {
                    stack[stack.count - 1].elements.append(el)
                } else {
                    stack.append(el)
                }
            }
        }

        while stack.count > 1 {
            let finished = stack.removeLast()
            stack[stack.count - 1].elements.append(finished)
        }
        return stack[0].elements.first
    }

    private static func findTagClose(in s: String, from start: String.Index) -> String.Index? {
        var idx = start
        var quote: Character?
        while idx < s.endIndex {
            let c = s[idx]
            if let q = quote {
                if c == q { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
            } else if c == ">" {
                return idx
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    private static func parseTagHeader(_ body: String) -> (String, [String: String]) {
        var idx = body.startIndex
        let end = body.endIndex
        while idx < end, body[idx].isWhitespace { idx = body.index(after: idx) }
        let nameStart = idx
        while idx < end, !body[idx].isWhitespace, body[idx] != "/" { idx = body.index(after: idx) }
        let name = String(body[nameStart..<idx])
        var attrs: [String: String] = [:]

        while idx < end {
            while idx < end, body[idx].isWhitespace { idx = body.index(after: idx) }
            let keyStart = idx
            while idx < end, body[idx] != "=", !body[idx].isWhitespace { idx = body.index(after: idx) }
            let key = String(body[keyStart..<idx])
            while idx < end, body[idx].isWhitespace { idx = body.index(after: idx) }
            guard !key.isEmpty, idx < end, body[idx] == "=" else { break }
            idx = body.index(after: idx)
            while idx < end, body[idx].isWhitespace { idx = body.index(after: idx) }
            guard idx < end else { break }
            let q = body[idx]
            if q == "\"" || q == "'" {
                idx = body.index(after: idx)
                let valStart = idx
                while idx < end, body[idx] != q { idx = body.index(after: idx) }
                attrs[key] = decodeEntities(String(body[valStart..<idx]))
                if idx < end { idx = body.index(after: idx) }
            } else {
                let valStart = idx
                while idx < end, !body[idx].isWhitespace { idx = body.index(after: idx) }
                attrs[key] = decodeEntities(String(body[valStart..<idx]))
            }
        }
        return (name, attrs)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&#10;", with: "\n")
            .replacingOccurrences(of: "&#13;", with: "")
            .replacingOccurrences(of: "&#xA;", with: "\n")
            .replacingOccurrences(of: "&#xa;", with: "\n")
        // Numeric entities `&#1234;` / `&#x1F4A1;`
        if let regex = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#) {
            let matches = regex.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed()
            for m in matches {
                if let whole = Range(m.range(at: 0), in: out),
                   let inner = Range(m.range(at: 1), in: out) {
                    let token = String(out[inner])
                    let code: UInt32? = token.lowercased().hasPrefix("x")
                        ? UInt32(token.dropFirst(), radix: 16)
                        : UInt32(token, radix: 10)
                    if let code, let scalar = UnicodeScalar(code) {
                        out.replaceSubrange(whole, with: String(Character(scalar)))
                    }
                }
            }
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }
}
