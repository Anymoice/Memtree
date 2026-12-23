#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("v0.12.0 Overhaul — Structures, Palettes, Notes, Standalone Preset Cards & Sync")
struct V0120OverhaulTests {
    @Test("All 54 structure presets, 15 Light/Dark themes, and legacy raw values resolve cleanly")
    func presetsThemesAndLegacyCompatibility() {
        #expect(MapStructureCategory.allCases.count == 5)
        #expect(MapStructurePreset.allPresets.count == 54)
        #expect(MapStructurePreset.presets(in: .mindMap).count == 6)
        #expect(MapStructurePreset.presets(in: .logicChart).count == 12)
        #expect(MapStructurePreset.presets(in: .orgChart).count == 12)
        #expect(MapStructurePreset.presets(in: .timeline).count == 12)
        #expect(MapStructurePreset.presets(in: .treeChart).count == 12)

        #expect(MapTheme.allCases.count == 15)
        #expect(MapTheme.themes(in: .minimal).count == 3)
        #expect(MapTheme.themes(in: .light).count == 6)
        #expect(MapTheme.themes(in: .dark).count == 6)

        // Legacy compatibility
        #expect(MapTheme.compatible(rawValue: "ocean") == .voyageBlue)
        #expect(MapTheme.compatible(rawValue: "dusk") == .deepDive)
        #expect(MapTheme.compatible(rawValue: "underline") == .pureLine)
        #expect(MapEdgeStyle.compatible(rawValue: "straight") == .orthogonal)
        #expect(MapEdgeStyle.compatible(rawValue: "tapered") == .curve)
        #expect(MapStructure.compatible(rawValue: "treeRight") == .tree)

        // HexColorValidator
        #expect(HexColorValidator.normalize("#1a2b3c") == "#1A2B3C")
        #expect(HexColorValidator.normalize("f8f9fb") == "#F8F9FB")
        #expect(HexColorValidator.normalize("invalid") == nil)
        #expect(HexColorValidator.isDark("#151618") == true)
        #expect(HexColorValidator.isDark("#FFFFFF") == false)
    }

    @Test("All 9 MapStructure layouts place multi-level trees without overlapping node frames")
    func allNineMapStructuresAreOverlapFree() throws {
        let db = try AppDatabase.inMemory()
        let repo = OutlineRepository(db)
        let doc = try repo.createDocument(title: "九向布局碰撞测试")
        let docID = try #require(doc.id)

        for i in 1...4 {
            let p = try repo.insertNode(documentID: docID, .lastChild(of: nil), content: "一级分支 \(i)")
            for j in 1...3 {
                let c = try repo.insertNode(documentID: docID, .lastChild(of: p.id), content: "二级主题 \(i).\(j)")
                _ = try repo.insertNode(documentID: docID, .lastChild(of: c.id), content: "三级细节 \(i).\(j).1")
            }
        }
        let tree = try repo.tree(for: docID)

        for structure in MapStructure.allCases {
            let result = MindMapLayout.layout(
                tree: tree,
                root: nil,
                rootSize: CGSize(width: 120, height: 42),
                config: MindMapLayout.Config(structure: structure)
            ) { _ in
                CGSize(width: 104, height: 32)
            }
            #expect(result.frames.count == tree.nodes.count + 1)
            let rects = Array(result.frames.values.map(\.rect))
            for a in 0..<rects.count {
                for b in (a + 1)..<rects.count {
                    let inter = rects[a].insetBy(dx: 0.5, dy: 0.5).intersection(rects[b].insetBy(dx: 0.5, dy: 0.5))
                    #expect(inter.isNull || inter.width <= 0 || inter.height <= 0, "Overlap detected in \(structure.rawValue)")
                }
            }
        }
    }

    @Test("Schema v9 persists mapNodeShape, mapBackgroundHex, mapShowNotes and syncs them cleanly")
    func mapPresentationV9PersistenceAndSync() throws {
        let db1 = try AppDatabase.inMemory()
        let outline1 = OutlineRepository(db1)
        let sync1 = SyncRepository(db1)

        let doc = try outline1.createDocument(
            title: "V9 样式测试",
            mapStructure: .timelineHorizontal,
            mapTheme: .deepDive,
            mapEdge: .orthogonal,
            mapNodeShape: .capsule,
            mapBackgroundHex: "#101824",
            mapShowNotes: false
        )
        let docID = try #require(doc.id)

        let loadedOpt = try outline1.document(docID)
        let loaded = try #require(loadedOpt)
        #expect(loaded.mapStructure == .timelineHorizontal)
        #expect(loaded.mapTheme == .deepDive)
        #expect(loaded.mapEdge == .orthogonal)
        #expect(loaded.mapNodeShape == .capsule)
        #expect(loaded.mapBackgroundHex == "#101824")
        #expect(loaded.mapShowNotes == false)

        try outline1.setMapPresentation(
            docID,
            nodeShape: .roundedRect,
            backgroundHex: .some("#FAFAFC"),
            showNotes: true
        )
        let updatedOpt = try outline1.document(docID)
        let updated = try #require(updatedOpt)
        #expect(updated.mapNodeShape == .roundedRect)
        #expect(updated.mapBackgroundHex == "#FAFAFC")
        #expect(updated.mapShowNotes == true)

        let snapshot = try sync1.exportSnapshot()
        let db2 = try AppDatabase.inMemory()
        let sync2 = SyncRepository(db2)
        _ = try sync2.mergeSnapshot(snapshot)

        let syncedDocs = try db2.reader.read(OutlineRepository.allDocuments)
        let syncedDoc = try #require(syncedDocs.first)
        #expect(syncedDoc.mapStructure == .timelineHorizontal)
        #expect(syncedDoc.mapTheme == .deepDive)
        #expect(syncedDoc.mapEdge == .orthogonal)
        #expect(syncedDoc.mapNodeShape == .roundedRect)
        #expect(syncedDoc.mapBackgroundHex == "#FAFAFC")
        #expect(syncedDoc.mapShowNotes == true)
    }

    @Test("Standalone preset cards (5 kinds) stay strictly in card decks without generating mind maps")
    func standalonePresetCardsStayInCardDecksAndSync() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let review = ReviewRepository(db)
        let sync = SyncRepository(db)

        // 1. QA Card creates a pure standalone card deck (`isCardDeck == true`)
        let qaPayload = StandaloneCardPayload(
            kind: .qa,
            prompt: "什么是间隔重复？",
            answer: "在遗忘临界点进行主动回忆的记忆策略。",
            explanation: "FSRS-5 核心原理",
            tags: ["记忆法", "高频"]
        )
        let r1 = try outline.createStandaloneCard(newDeckTitle: "认知科学题库", payload: qaPayload)
        #expect(r1.deck.isCardDeck == true)
        let deckID = try #require(r1.deck.id)

        // 2. Cloze Card (with two clozes -> generates 2 Flashcard rows)
        let clozePayload = StandaloneCardPayload(
            kind: .cloze,
            prompt: "FSRS 通过 {{c1::稳定性 S}} 与 {{c2::难度 D}} 建模记忆状态。",
            explanation: "双核心状态变量"
        )
        _ = try outline.createStandaloneCard(deckID: deckID, payload: clozePayload)

        // 3. Multiple Choice Card
        let mcPayload = StandaloneCardPayload(
            kind: .multipleChoice,
            prompt: "以下哪些属于主动回忆练习？",
            explanation: "闪卡自测与闭卷默写均属于高强度主动提取。",
            options: [
                StandaloneChoiceOption(text: "闪卡自测", isCorrect: true),
                StandaloneChoiceOption(text: "反复划线重读", isCorrect: false),
                StandaloneChoiceOption(text: "闭卷默写", isCorrect: true),
            ],
            allowsMultipleSelection: true
        )
        let r3 = try outline.createStandaloneCard(deckID: deckID, payload: mcPayload)

        // 4. Single-Sided Card
        let singlePayload = StandaloneCardPayload(
            kind: .singleSided,
            prompt: "费曼学习法四步",
            answer: "选择概念 → 教给他人 → 查漏补缺 → 简化语言"
        )
        _ = try outline.createStandaloneCard(deckID: deckID, payload: singlePayload)

        // 5. Vocabulary Card
        var vocabPayload = StandaloneCardPayload(
            kind: .vocabulary,
            prompt: "serendipity",
            answer: "n. 意外发现珍奇事物的本领；机缘巧合",
            explanation: "源自《锡兰三王子》童话",
            phonetic: "/ˌser.ənˈdɪp.ə.ti/",
            exampleSentence: "They found each other by pure serendipity.",
            exampleTranslation: "他们纯属机缘巧合而相遇。"
        )
        let r5 = try outline.createStandaloneCard(deckID: deckID, payload: vocabPayload)

        // Update vocabulary card and verify CardProjection carries standalonePayload
        vocabPayload.answer = "n. 机缘凑巧；意外收获"
        let r5NodeID = try #require(r5.node.id)
        let updatedVocabNode = try outline.updateStandaloneCard(nodeID: r5NodeID, payload: vocabPayload)
        #expect(updatedVocabNode.standaloneCardPayload?.answer == "n. 机缘凑巧；意外收获")

        // Verify strict boundary: only 1 document exists and it is strictly `isCardDeck == true`
        let allDocs = try db.reader.read(OutlineRepository.allDocuments)
        #expect(allDocs.count == 1)
        #expect(allDocs[0].isCardDeck == true)

        // Total generated flashcards = 1 (QA) + 2 (Cloze c1,c2) + 1 (MC) + 1 (Single) + 1 (Vocab) = 6
        let tree = try outline.tree(for: deckID)
        let dueCards = try review.queue(.document(deckID))
        #expect(dueCards.count == 6)

        let mcCard = try #require(dueCards.first { $0.nodeID == r3.node.id })
        let mcProj = try #require(CardProjection(card: mcCard, tree: tree))
        #expect(mcProj.standalonePayload?.kind == .multipleChoice)
        #expect(mcProj.standalonePayload?.allowsMultipleSelection == true)
        #expect(mcProj.standalonePayload?.options.count == 3)

        // Sync round-trip preserves cardTemplateJson across peers
        let snap = try sync.exportSnapshot()
        let peerDB = try AppDatabase.inMemory()
        _ = try SyncRepository(peerDB).mergeSnapshot(snap)
        let peerOutline = OutlineRepository(peerDB)
        let peerDocs = try peerDB.reader.read(OutlineRepository.allDocuments)
        let peerDeck = try #require(peerDocs.first)
        #expect(peerDeck.isCardDeck == true)
        let peerDeckID = try #require(peerDeck.id)
        let peerTree = try peerOutline.tree(for: peerDeckID)
        let kinds = Set(peerTree.nodes.values.compactMap { $0.standaloneCardPayload?.kind })
        #expect(kinds == Set([.qa, .cloze, .multipleChoice, .singleSided, .vocabulary]))
    }
}
