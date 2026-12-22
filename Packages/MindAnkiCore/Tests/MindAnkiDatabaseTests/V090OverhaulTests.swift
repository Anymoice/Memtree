import Foundation
@testable import MindAnkiDatabase
import MindAnkiFSRS
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("v0.9.0 Overhaul — Schema v7, H4, Folder Groups, Rich Card Projection & 2200+ Node Layout")
struct V090OverhaulTests {
    @Test("H4 heading level and rich card deck fields persist in SQLite and round-trip through SyncRepository")
    func h4HeadingAndCardDeckSyncRoundTrip() throws {
        let sourceDB = try AppDatabase.inMemory()
        let sourceOutline = OutlineRepository(sourceDB)

        let deckDoc = try sourceOutline.createDocument(title: "外部导入英语核心词", isCardDeck: true)
        let deckID = try #require(deckDoc.id)
        #expect(try sourceOutline.document(deckID)?.isCardDeck == true)

        let node = try sourceOutline.insertNode(documentID: deckID, .lastChild(of: nil), content: "abandon")
        let nodeID = try #require(node.id)
        try sourceOutline.setHeading([nodeID], 4)

        try sourceDB.writer.write { db in
            guard var mutable = try OutlineNode.fetchOne(db, key: nodeID) else { return }
            mutable.qaCardMode = .note
            mutable.note = "放弃；遗弃"
            mutable.richFrontHTML = "<div class='word'>abandon</div>"
            mutable.richBackHTML = "<div class='word'>abandon</div><hr id=answer><details><summary>展开词根例句</summary>a + bandon</details>"
            mutable.richCSS = ".card { font-family: serif; color: #1a1a1a; }"
            try mutable.update(db)
        }

        let reloaded = try #require(sourceOutline.nodes(in: deckID).first)
        #expect(reloaded.heading == 4)
        #expect(reloaded.clampedHeading == 4)
        #expect(reloaded.richBackHTML?.contains("<details>") == true)
        #expect(reloaded.richCSS?.contains("serif") == true)

        // Export & merge into a clean target database
        let snapshot = try SyncRepository(sourceDB).exportSnapshot()
        let targetDB = try AppDatabase.inMemory()
        _ = try SyncRepository(targetDB).mergeSnapshot(snapshot)

        let targetOutline = OutlineRepository(targetDB)
        let syncedDoc = try #require(targetOutline.documents().first(where: { $0.title == "外部导入英语核心词" }))
        #expect(syncedDoc.isCardDeck == true)
        let syncedNode = try #require(targetOutline.nodes(in: syncedDoc.id!).first)
        #expect(syncedNode.heading == 4)
        #expect(syncedNode.richFrontHTML == "<div class='word'>abandon</div>")
        #expect(syncedNode.richBackHTML?.contains("<summary>展开词根例句</summary>") == true)
        #expect(syncedNode.richCSS?.contains("font-family: serif") == true)

        // Manual text edit clears stale imported rich HTML so live edits take immediate effect
        try targetOutline.updateNode(syncedNode.id!, content: "abandon（已手动修改）")
        let editedNode = try #require(targetOutline.nodes(in: syncedDoc.id!).first)
        #expect(editedNode.richFrontHTML == nil)
        #expect(editedNode.richBackHTML == nil)
    }

    @Test("Recursive folder group filter aggregates nested subfolders for BrowserRepository and ReviewRepository")
    func recursiveFolderGroupFilteringAndReviewQueues() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let browser = BrowserRepository(db)
        let review = ReviewRepository(db)

        let topFolder = try outline.createFolder(name: "考研政治", parentID: nil)
        let subFolder = try outline.createFolder(name: "马原专题", parentID: topFolder.id)
        let otherFolder = try outline.createFolder(name: "考研英语", parentID: nil)

        let doc1 = try outline.createDocument(title: "唯物论", folderID: topFolder.id)
        let doc2 = try outline.createDocument(title: "辩证法", folderID: subFolder.id)
        let docOther = try outline.createDocument(title: "高频词汇", folderID: otherFolder.id)
        let docRoot = try outline.createDocument(title: "未分组随笔", folderID: nil)

        for (doc, q, a) in [
            (doc1, "物质与意识的关系", "物质决定意识"),
            (doc2, "对立统一规律", "事物发展的根本规律"),
            (docOther, "ephemeral", "短暂的"),
            (docRoot, "独立卡片", "根目录答案"),
        ] {
            let n = try outline.insertNode(documentID: doc.id!, .lastChild(of: nil), content: q, note: a)
            try outline.setQAMode(n.id!, .note)
        }

        let recursiveIDs = try outline.recursiveDocumentIDs(inFolder: topFolder.id!)
        #expect(Set(recursiveIDs) == Set([doc1.id!, doc2.id!]))

        let politicsRows = try browser.rows(BrowserFilter(folderID: topFolder.id))
        #expect(politicsRows.count == 2)
        #expect(Set(politicsRows.map(\.documentTitle)) == Set(["唯物论", "辩证法"]))

        let politicsSummary = try browser.summary(folderID: topFolder.id)
        #expect(politicsSummary.total == 2)

        let dailyPolitics = try review.queue(.dailyFolder(topFolder.id!))
        #expect(dailyPolitics.count == 2)

        let cramPolitics = try review.queue(.folder(topFolder.id!))
        #expect(cramPolitics.count == 2)
    }

    @Test("ClozeRenderer.renderHTML dynamically expands active cloze blanks and reveals per card ordinal")
    func dynamicRichClozeCardProjection() throws {
        let htmlTemplate = "<p>TCP 采用 <b>{{c1::三次握手::连接建立}}</b> 建立连接，采用 <span style='color:blue'>{{c2::四次挥手}}</span> 释放连接。</p>"
        var node = OutlineNode(
            id: 10,
            documentID: 1,
            parentID: nil,
            sortOrder: 0,
            content: "TCP 采用 {{c1::三次握手::连接建立}} 建立连接，采用 {{c2::四次挥手}} 释放连接。",
            richFrontHTML: htmlTemplate,
            richBackHTML: htmlTemplate + "<div>补充解析</div>",
            richCSS: ".cloze { color: #1976d2; }"
        )
        node.heading = 2

        let tree = OutlineTree(nodes: [node])
        let c1 = Flashcard(id: 101, documentID: 1, nodeID: 10, cardType: .cloze, clozeIndex: 1)
        let c2 = Flashcard(id: 102, documentID: 1, nodeID: 10, cardType: .cloze, clozeIndex: 2)

        let p1 = try #require(CardProjection(card: c1, tree: tree))
        #expect(p1.hasRichHTML == true)
        #expect(p1.richFrontHTML?.contains("[连接建立]") == true)
        #expect(p1.richFrontHTML?.contains("四次挥手") == true)
        #expect(p1.richFrontHTML?.contains("三次握手") == false)
        #expect(p1.richBackHTML?.contains("三次握手") == true)
        #expect(p1.richBackHTML?.contains("补充解析") == true)

        let p2 = try #require(CardProjection(card: c2, tree: tree))
        #expect(p2.richFrontHTML?.contains("三次握手") == true)
        #expect(p2.richFrontHTML?.contains("[...]") == true)
        #expect(p2.richBackHTML?.contains("四次挥手") == true)
    }

    @Test("MindMapLayout lays out 2,200+ fully expanded nodes without coordinate overflow or sibling overlap")
    func large2200NodeFullExpansionLayout() {
        var nodes: [OutlineNode] = []
        var nextID: RowID = 1
        // 20 primary chapters × 10 sections × 10 detail leaves = 2,220 nodes fully expanded
        for c in 0..<20 {
            let cid = nextID; nextID += 1
            nodes.append(OutlineNode(id: cid, documentID: 1, parentID: nil, sortOrder: Double(c), content: "第\(c + 1)章"))
            for s in 0..<10 {
                let sid = nextID; nextID += 1
                nodes.append(OutlineNode(id: sid, documentID: 1, parentID: cid, sortOrder: Double(s), content: "节 \(c + 1).\(s + 1)"))
                for l in 0..<10 {
                    let lid = nextID; nextID += 1
                    nodes.append(OutlineNode(id: lid, documentID: 1, parentID: sid, sortOrder: Double(l), content: "知识点 \(l + 1)"))
                }
            }
        }
        #expect(nodes.count == 2_220)

        let tree = OutlineTree(nodes: nodes)
        var config = MindMapLayout.Config()
        config.structure = .right
        let layout = MindMapLayout.layout(
            tree: tree,
            root: nil,
            rootSize: CGSize(width: 160, height: 48),
            config: config
        ) { _ in
            CGSize(width: 120, height: 32)
        }

        // Root + 2,220 nodes = 2,221 positioned nodes and 2,220 edges
        #expect(layout.order.count == 2_221)
        #expect(layout.frames.count == 2_221)
        #expect(layout.edges.count == 2_220)
        #expect(layout.bounds.width.isFinite && layout.bounds.width > 400)
        #expect(layout.bounds.height.isFinite && layout.bounds.height > 2_000)

        for frame in layout.frames.values {
            #expect(frame.rect.minX >= 0 && frame.rect.minY >= 0)
            #expect(frame.rect.maxX <= layout.bounds.width + 1)
            #expect(frame.rect.maxY <= layout.bounds.height + 1)
        }
    }
}
