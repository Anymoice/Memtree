import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("v0.16.0 Features & Schema V12")
struct V0160FeatureTests {

    @Test("12-level check-in uses fresh 12-step palette with unique valid hex colors")
    func checkInFreshColorPalette() {
        let levels = CheckInLevel.ladder
        #expect(levels.count == 12)
        #expect(levels.first?.level == 1)
        #expect(levels.first?.title == "Lv.1")
        #expect(levels.first?.hexColor == 0x5BB5F0)

        #expect(levels[10].level == 11)
        #expect(levels[10].title == "Lv.11")
        #expect(levels[10].hexColor == 0x8A76F5)

        #expect(levels.last?.level == 12)
        #expect(levels.last?.title == "Lv.12")
        #expect(levels.last?.requiredDays == 356)
        #expect(levels.last?.hexColor == 0x5B6BF5)

        let uniqueTitles = Set(levels.map(\.title))
        let uniqueHexes = Set(levels.map(\.hexColor))
        #expect(uniqueTitles.count == 12)
        #expect(uniqueHexes.count == 12)
    }

    @Test("Schema V12 persists document lock, node todo, node link, and inline node table")
    func schemaV12PersistenceAndSyncRoundTrip() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let sync = SyncRepository(db)

        let doc = try outline.createDocument(title: "v0.16.0 Test Map")
        let docID = try #require(doc.id)
        try outline.setDocumentLocked(docID, locked: true)

        let node = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "Review Physics")
        let nodeID = try #require(node.id)

        try outline.setNodeTodo(nodeID, isTodo: true, isDone: true)
        try outline.setNodeLink(nodeID, url: "https://example.org/physics", title: "Physics Ref")
        let table = MindMapNodeTable(rows: [
            ["Symbol", "Meaning"],
            ["F", "Force"],
            ["m", "Mass"],
        ])
        try outline.setNodeTable(nodeID, table: table)

        let reloadedDoc = try #require(try db.reader.read { try OutlineRepository.document($0, id: docID) })
        #expect(reloadedDoc.isLocked == true)

        let nodes = try db.reader.read { try OutlineRepository.nodes($0, documentID: docID) }
        let reloadedNode = try #require(nodes.first(where: { $0.id == nodeID }))
        #expect(reloadedNode.isTodo == true)
        #expect(reloadedNode.isDone == true)
        #expect(reloadedNode.linkURL == "https://example.org/physics")
        #expect(reloadedNode.linkTitle == "Physics Ref")
        #expect(reloadedNode.nodeTable == table)

        // Verify SyncRepository export/apply round-trip preserves all V12 fields
        let payload = try sync.exportSnapshot()
        let db2 = try AppDatabase.inMemory()
        let sync2 = SyncRepository(db2)
        _ = try sync2.mergeSnapshot(payload)

        let syncedDocs = try db2.reader.read { try OutlineRepository.allDocuments($0) }
        let syncedDoc = try #require(syncedDocs.first(where: { $0.title == "v0.16.0 Test Map" }))
        #expect(syncedDoc.isLocked == true)

        let syncedNodes = try db2.reader.read { try OutlineRepository.nodes($0, documentID: syncedDoc.id!) }
        let syncedNode = try #require(syncedNodes.first(where: { $0.content == "Review Physics" }))
        #expect(syncedNode.isTodo == true)
        #expect(syncedNode.isDone == true)
        #expect(syncedNode.linkURL == "https://example.org/physics")
        #expect(syncedNode.linkTitle == "Physics Ref")
        #expect(syncedNode.nodeTable == table)
    }

    @Test("HomeTodoItem preserves linked mind map document & node IDs across JSON round-trip")
    func homeTodoMindMapLinkRoundTrip() throws {
        let item = HomeTodoItem(
            title: "Complete Chapter 4",
            isCompleted: false,
            linkedDocumentID: 42,
            linkedNodeID: 99
        )
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(HomeTodoItem.self, from: data)
        #expect(decoded.linkedDocumentID == 42)
        #expect(decoded.linkedNodeID == 99)
        #expect(decoded.title == "Complete Chapter 4")
    }

    @Test("MindMapLayout reserves generous top clearance for boundary groups in both standard and compact modes")
    func boundaryTopClearancePreventsOverlap() {
        let n1 = OutlineNode(id: 1, documentID: 1, parentID: nil, sortOrder: 0, content: "Top")
        let n2 = OutlineNode(id: 2, documentID: 1, parentID: nil, sortOrder: 1, content: "Grouped")
        let n3 = OutlineNode(id: 3, documentID: 1, parentID: nil, sortOrder: 2, content: "Bottom")
        let tree = OutlineTree(nodes: [n1, n2, n3])

        let stdCfg = MindMapLayout.Config(structure: .right, compact: false, boundaryAnchoredNodeIDs: [2])
        let standard = MindMapLayout.layout(
            tree: tree,
            root: nil,
            rootSize: CGSize(width: 120, height: 40),
            config: stdCfg,
            size: { _ in CGSize(width: 100, height: 34) }
        )

        let cmpCfg = MindMapLayout.Config(structure: .right, compact: true, boundaryAnchoredNodeIDs: [2])
        let compact = MindMapLayout.layout(
            tree: tree,
            root: nil,
            rootSize: CGSize(width: 120, height: 40),
            config: cmpCfg,
            size: { _ in CGSize(width: 100, height: 34) }
        )

        let stdGap = standard.frames[2]!.rect.minY - standard.frames[1]!.rect.maxY
        let cmpGap = compact.frames[2]!.rect.minY - compact.frames[1]!.rect.maxY
        #expect(stdGap >= 44)
        #expect(cmpGap >= 44)
    }
}
