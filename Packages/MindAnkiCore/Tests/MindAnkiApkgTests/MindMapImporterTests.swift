import Foundation
import GRDB
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing
import ZIPFoundation
@testable import MindAnkiApkg

@Suite("MindMapImporter & XMind v5 features")
struct MindMapImporterTests {
    let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    @Test("XMind .xmind archive imports topics, notes, markers, and relationship arrows")
    func importsXMindArchive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("xmind-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let xmindURL = dir.appendingPathComponent("sample.xmind")
        let archive = try Archive(url: xmindURL, accessMode: .create)
        let contentJSON = """
        [
          {
            "id": "sheet-1",
            "title": "画布 1",
            "rootTopic": {
              "id": "root",
              "title": "操作系统核心",
              "children": {
                "attached": [
                  {
                    "id": "t1",
                    "title": "进程管理",
                    "notes": { "plain": { "content": "进程是资源分配的基本单位" } },
                    "markers": [{ "markerId": "priority-1" }, { "markerId": "star-red" }],
                    "children": {
                      "attached": [
                        { "id": "t1a", "title": "PCB 控制块" },
                        { "id": "t1b", "title": "上下文切换" }
                      ]
                    }
                  },
                  {
                    "id": "t2",
                    "title": "内存管理",
                    "labels": ["重点"],
                    "markers": [{ "markerId": "task-done" }]
                  }
                ]
              }
            },
            "relationships": [
              { "id": "r1", "end1Id": "t1", "end2Id": "t2", "title": "页表切换" }
            ]
          }
        ]
        """
        let bytes = Data(contentJSON.utf8)
        try archive.addEntry(with: "content.json", type: .file, uncompressedSize: Int64(bytes.count)) { pos, size in
            bytes.subdata(in: Int(pos)..<Int(pos) + size)
        }

        let db = try AppDatabase.inMemory()
        let importer = MindMapImporter(database: db)
        let parsed = try MindMapImporter.parseFile(at: xmindURL)
        #expect(parsed.count == 1)
        #expect(parsed[0].title == "操作系统核心")
        #expect(parsed[0].totalNodes == 4)

        let docs = try importer.importDocuments(parsed, now: t0)
        #expect(docs.count == 1)
        let doc = docs[0]
        #expect(doc.mapRelations.count == 1)
        #expect(doc.mapRelations[0].label == "页表切换")

        let tree = try OutlineRepository(db).tree(for: doc.id!)
        #expect(tree.roots.count == 2)
        let pNode = try #require(tree[tree.roots[0]])
        #expect(pNode.content == "进程管理")
        #expect(pNode.note == "进程是资源分配的基本单位")
        #expect(pNode.markerList == [.p1, .star])
        let mNode = try #require(tree[tree.roots[1]])
        #expect(mNode.content == "内存管理 #重点")
        #expect(mNode.isDone)
    }

    @Test("OPML and FreeMind .mm outlines parse hierarchy, notes, and arrow links")
    func parsesOPMLAndFreeMind() throws {
        let opml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>计算机网络</title></head>
          <body>
            <outline text="传输层" _note="端到端通信">
              <outline text="TCP 三次握手" />
              <outline text="UDP 无连接" />
            </outline>
          </body>
        </opml>
        """
        let map1 = try #require(MindMapImporter.parseOPML(opml))
        #expect(map1.title == "计算机网络")
        #expect(map1.topics.first?.note == "端到端通信")
        #expect(map1.totalNodes == 3)

        let mm = """
        <map version="1.0.1">
          <node ID="r" TEXT="机器学习">
            <node ID="n1" TEXT="监督学习">
              <richcontent TYPE="NOTE"><html><body>带标签训练数据</body></html></richcontent>
              <arrowlink DESTINATION="n2"/>
            </node>
            <node ID="n2" TEXT="无监督学习" FOLDED="true"/>
          </node>
        </map>
        """
        let map2 = try #require(MindMapImporter.parseFreeMind(mm))
        #expect(map2.title == "机器学习")
        #expect(map2.topics[0].note == "带标签训练数据")
        #expect(map2.topics[1].isCollapsed == true)
        #expect(map2.relations.count == 1)
    }

    @Test("AI structure parser handles Markdown headings/lists/notes, ASCII trees, and Mermaid mindmap")
    func parsesAIStructures() throws {
        let aiMarkdown = """
        ```markdown
        # 深度学习知识体系
        ## 神经网络基础
        - 感知机与激活函数
          > 常用激活函数包括 ReLU、GELU 与 Sigmoid
          - ReLU
          - [x] GELU
        - 反向传播算法
        ## Transformer 架构
        1. 自注意力机制
        1.1 缩放点积注意力
        1.2 多头注意力
        ```
        """
        let parsedMD = MindMapImporter.parseAIStructure(aiMarkdown)
        #expect(parsedMD.title == "深度学习知识体系")
        #expect(parsedMD.topics.map(\.title) == ["神经网络基础", "Transformer 架构"])
        let firstChild = parsedMD.topics[0].children[0]
        #expect(firstChild.title == "感知机与激活函数")
        #expect(firstChild.note == "常用激活函数包括 ReLU、GELU 与 Sigmoid")
        #expect(firstChild.children[1].isDone == true)
        #expect(parsedMD.topics[1].children[0].children.map(\.title) == ["缩放点积注意力", "多头注意力"])

        let asciiTree = """
        编译原理
        ├── 词法分析
        │   ├── 正则表达式
        │   └── 有限自动机 DFA
        └── 语法分析
            └── LL(1) 与 LR
        """
        let parsedTree = MindMapImporter.parseAIStructure(asciiTree)
        #expect(parsedTree.title == "编译原理")
        #expect(parsedTree.topics.count == 2)
        #expect(parsedTree.topics[0].children.count == 2)

        let mermaid = """
        mindmap
          root((概率论))
            随机变量
              离散型
              连续型
            大数定律
        """
        let parsedMermaid = MindMapImporter.parseAIStructure(mermaid)
        #expect(parsedMermaid.title == "概率论")
        #expect(parsedMermaid.topics.map(\.title) == ["随机变量", "大数定律"])
        #expect(parsedMermaid.topics[0].children.map(\.title) == ["离散型", "连续型"])
    }

    @Test("Custom node width, hierarchical numbering, markers, relations, and group boundaries persist and sync")
    func xmindAnnotationsPersistAndSync() throws {
        let db = try AppDatabase.inMemory()
        let repo = OutlineRepository(db)
        let doc = try repo.createDocument(title: "XMind Map", now: t0)
        let n1 = try repo.nodes(in: doc.id!)[0].id!
        try repo.updateNode(n1, content: "第一章", now: t0)
        let c1 = try repo.insertNode(documentID: doc.id!, .lastChild(of: n1), content: "小节 A", now: t0).id!
        let c2 = try repo.insertNode(documentID: doc.id!, .lastChild(of: n1), content: "小节 B", now: t0).id!

        try repo.setCustomWidth([n1], 320, now: t0)
        try repo.setNumbering([n1], .hierarchical, now: t0)
        try repo.setNumbering([c1, c2], .hierarchical, now: t0)
        // Inserting c3 under n1 inherits hierarchical numbering from siblings!
        let c3 = try repo.insertNode(documentID: doc.id!, .lastChild(of: n1), content: "小节 C", now: t0).id!

        // Priority markers are mutually exclusive; symbols combine.
        try repo.toggleMarker([c1], .p1, now: t0)
        try repo.toggleMarker([c1], .star, now: t0)
        try repo.toggleMarker([c1], .p2, now: t0) // replaces .p1!

        let tree = try repo.tree(for: doc.id!)
        #expect(tree[n1]?.customWidth == 320)
        #expect(tree[c1]?.markerList == [.p2, .star])
        #expect(tree.numberPrefix(for: n1) == "1.")
        #expect(tree.numberPrefix(for: c1) == "1.1")
        #expect(tree.numberPrefix(for: c2) == "1.2")
        #expect(tree.numberPrefix(for: c3) == "1.3")

        try repo.upsertRelation(doc.id!, MindMapRelation(id: "rel1", fromNodeID: c1, toNodeID: c3, label: "递进", color: .red), now: t0)
        try repo.upsertGroup(doc.id!, MindMapGroup(id: "grp1", nodeIDs: [c1, c2], title: "基础部分", color: .teal), now: t0)

        let freshDoc = try #require(try db.reader.read { try Document.fetchOne($0, key: doc.id!) })
        #expect(freshDoc.mapRelations.count == 1 && freshDoc.mapRelations[0].label == "递进")
        #expect(freshDoc.mapGroups.count == 1 && freshDoc.mapGroups[0].title == "基础部分")

        // Sync round-trip
        let sync = SyncRepository(db)
        try sync.resetOutboxForFullUpload()
        let records = try sync.records(for: try sync.pendingChanges(limit: 1000))
        let target = try AppDatabase.inMemory()
        let applied = try SyncRepository(target).apply(records)
        #expect(applied.failed.isEmpty && applied.deferred.isEmpty)
        let syncedNode = try #require(try target.reader.read { try OutlineNode.filter(Column("content") == "第一章").fetchOne($0) })
        #expect(syncedNode.customWidth == 320 && syncedNode.numbering == .hierarchical)
        let syncedDoc = try #require(try target.reader.read { try Document.fetchOne($0, key: syncedNode.documentID) })
        #expect(syncedDoc.mapRelations.count == 1 && syncedDoc.mapGroups.count == 1)
    }
}
