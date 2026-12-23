import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("Memtree v0.10.0 Overhaul — Templates, Layout, 64 Markers, Home Todos & Safe Folder Deletion")
struct V0100OverhaulTests {
    @Test("Schema v8 persists mapUniformWidth & mapCompact with undo/redo and SyncSnapshot round-trip")
    func schemaV8DocumentOptionsPersistenceAndSync() throws {
        let dbA = try AppDatabase.inMemory()
        let outlineA = OutlineRepository(dbA)
        let doc = try outlineA.createDocument(
            title: "v0.10 导图模板测试",
            mapStructure: .right,
            mapTheme: .pureLine,
            mapEdge: .elbow,
            mapUniformWidth: true,
            mapCompact: true
        )
        let docID = try #require(doc.id)

        let loaded = try #require(try outlineA.document(docID))
        #expect(loaded.mapTheme == .pureLine)
        #expect(loaded.mapEdge == .elbow)
        #expect(loaded.mapUniformWidth == true)
        #expect(loaded.mapCompact == true)

        let snapBefore = try outlineA.captureUndoSnapshot(docID)
        try outlineA.setMapPresentation(docID, theme: .plainPage, uniformWidth: false, compact: false)
        let toggled = try #require(try outlineA.document(docID))
        #expect(toggled.mapTheme == .plainPage)
        #expect(toggled.mapUniformWidth == false)
        #expect(toggled.mapCompact == false)

        try outlineA.restoreUndoSnapshot(snapBefore)
        let restored = try #require(try outlineA.document(docID))
        #expect(restored.mapTheme == .pureLine)
        #expect(restored.mapUniformWidth == true)
        #expect(restored.mapCompact == true)

        // SyncSnapshot round-trip to second database
        let settingsA = SettingsRepository(dbA)
        let todo = HomeTodoItem(title: "完成导图复习 30 张", isCompleted: false)
        let goal = HomeCountdownGoal(title: "期末大考", targetDate: Date(timeIntervalSince1970: 1_800_000_000))
        try settingsA.setHomeTodos([todo])
        try settingsA.setCountdownGoal(goal)

        let exported = try SyncRepository(dbA).exportSnapshot()
        let dbB = try AppDatabase.inMemory()
        _ = try SyncRepository(dbB).mergeSnapshot(exported)

        let docsB = try OutlineRepository(dbB).documents()
        let docB = try #require(docsB.first(where: { $0.title == "v0.10 导图模板测试" }))
        #expect(docB.mapTheme == .pureLine)
        #expect(docB.mapUniformWidth == true)
        #expect(docB.mapCompact == true)

        let settingsB = SettingsRepository(dbB)
        #expect(settingsB.homeTodos() == [todo])
        #expect(settingsB.countdownGoal()?.title == "期末大考")
    }

    @Test("MapTheme includes 15 light/dark palettes and NodeMarker provides 64 categorized symbols & stickers")
    func templatesAndSixtyFourMarkers() {
        #expect(MapTheme.allCases.count == 15)
        #expect(MapTheme.themes(in: .minimal).count == 3)
        #expect(MapTheme.themes(in: .light).count == 6)
        #expect(MapTheme.themes(in: .dark).count == 6)
        #expect(MapTheme.compatible(rawValue: "underline") == .pureLine)
        #expect(MapTheme.compatible(rawValue: "capsule") == .plainPage)

        #expect(NodeMarker.allCases.count == 72)
        let groupedCount = NodeMarker.Category.allCases.reduce(0) { $0 + NodeMarker.markers(in: $1).count }
        #expect(groupedCount == 72)
        #expect(NodeMarker.markers(in: .colorDot).count == 9)
        #expect(NodeMarker.markers(in: .priority).count == 9)
        #expect(NodeMarker.markers(in: .progress).count == 9)
        #expect(NodeMarker.markers(in: .symbol).count == 29)
        #expect(NodeMarker.markers(in: .sticker).count == 16)
    }

    @Test("MindMapLayout applies uniformSiblingWidth and compact spacing accurately")
    func layoutUniformSiblingWidthAndCompactMode() {
        let shortChild = OutlineNode(id: 2, documentID: 1, parentID: nil, sortOrder: 0, content: "短")
        let longChild = OutlineNode(id: 3, documentID: 1, parentID: nil, sortOrder: 1, content: "这是一个非常长的同级兄弟主题文本")
        let subA = OutlineNode(id: 4, documentID: 1, parentID: 2, sortOrder: 0, content: "子项A")
        let subB = OutlineNode(id: 5, documentID: 1, parentID: 2, sortOrder: 1, content: "子项B")
        let tree = OutlineTree(nodes: [shortChild, longChild, subA, subB])

        let sizeFn: (RowID) -> CGSize = { id in
            let len = tree[id]?.content.count ?? 4
            return CGSize(width: CGFloat(max(60, len * 16)), height: 36)
        }

        let standardConfig = MindMapLayout.Config(structure: .right, uniformSiblingWidth: false, compact: false)
        let uniformCompactConfig = MindMapLayout.Config(structure: .right, uniformSiblingWidth: true, compact: true)

        let standard = MindMapLayout.layout(tree: tree, root: nil, config: standardConfig, size: sizeFn)
        let uniformCompact = MindMapLayout.layout(tree: tree, root: nil, config: uniformCompactConfig, size: sizeFn)

        let stdW2 = standard.frame(2)?.rect.width ?? 0
        let stdW3 = standard.frame(3)?.rect.width ?? 0
        #expect(stdW2 < stdW3)

        let uniW2 = uniformCompact.frame(2)?.rect.width ?? 0
        let uniW3 = uniformCompact.frame(3)?.rect.width ?? 0
        #expect(uniW2 == uniW3)
        #expect(uniW2 == stdW3)
        #expect(uniformCompact.bounds.height < standard.bounds.height)
    }

    @Test("Marquee batchMakeCards generates QA cards for selected node subset and BrowserRow precomputes plain text")
    func batchMakeCardsAndPrecomputedBrowserRows() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let doc = try outline.createDocument(title: "框选批量制卡")
        let docID = try #require(doc.id)

        let parent = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "操作系统")
        _ = try outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "进程管理")
        _ = try outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "内存管理")

        let noted = try outline.insertNode(
            documentID: docID,
            .lastChild(of: nil),
            content: "虚拟内存的核心机制是 {{c1::分页与缺页中断}}",
            note: "<b>按需调页</b> + 页面置换算法"
        )
        let untouched = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: "未框选节点", note: "不应制卡")

        let created = try outline.batchMakeCards(
            documentID: docID,
            nodeIDs: [parent.id!, noted.id!]
        )
        #expect(created >= 2)

        let rows = try BrowserRepository(db).rows(BrowserFilter(documentID: docID))
        #expect(rows.contains(where: { $0.card.nodeID == parent.id && $0.card.cardType == .qaChildren }))
        #expect(!rows.contains(where: { $0.card.nodeID == untouched.id }))

        let notedRow = try #require(rows.first(where: { $0.card.nodeID == noted.id }))
        #expect(!notedRow.displayTitle.contains("{{c1::"))
        #expect(notedRow.displayTitle.contains("分页与缺页中断"))
        #expect(!notedRow.displayNote.contains("<b>"))
        #expect(notedRow.displayNote.contains("按需调页"))
    }

    @Test("HomeCountdownGoal computes remaining calendar days accurately and folder deletion cascades cleanly")
    func countdownMathAndRecursiveFolderCascade() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = Date(timeIntervalSince1970: 1_766_361_600) // 2025-12-22 00:00:00 UTC
        let future = today.addingTimeInterval(15 * 86_400 + 3600)
        let goal = HomeCountdownGoal(title: "考研初试", targetDate: future)
        #expect(goal.remainingDays(from: today, calendar: cal) == 15)

        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let rootFolder = try outline.createFolder(name: "待删根文件夹", parentID: nil, color: .blue)
        let childFolder = try outline.createFolder(name: "子文件夹", parentID: rootFolder.id, color: .green)
        let d1 = try outline.createDocument(title: "导图1", folderID: rootFolder.id)
        let d2 = try outline.createDocument(title: "导图2", folderID: childFolder.id)
        let n1 = try outline.insertNode(documentID: d1.id!, .lastChild(of: nil), content: "考点1", note: "答案1")
        try outline.setQAMode(n1.id!, .note)
        _ = try outline.insertNode(documentID: d2.id!, .lastChild(of: nil), content: "{{c1::挖空考点}}")

        try outline.deleteFolder(rootFolder.id!)
        #expect(try outline.folders().isEmpty)
        #expect(try outline.documents().isEmpty)
        #expect(try BrowserRepository(db).rows(BrowserFilter()).isEmpty)
    }
}
