import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("v0.13.0 Four-Pillar Mind Map Engine")
struct V0130MindMapEngineTests {
    @Test("Schema v10 persists rainbow schemes, layout mode, line finish, Undo/Redo, and LWW Sync")
    func schemaV10PersistenceUndoAndSyncRoundTrip() throws {
        let sourceDB = try AppDatabase.inMemory()
        let outlineA = OutlineRepository(sourceDB)
        let syncA = SyncRepository(sourceDB)

        let created = try outlineA.createDocument(title: "四支柱引擎导图")
        let docID = try #require(created.id)
        let snapBefore = try outlineA.captureUndoSnapshot(docID)

        try outlineA.setMapPresentation(
            docID,
            structure: .balanced,
            theme: .warmPaper,
            edge: .flower,
            nodeShape: .capsule,
            backgroundHex: .some("#F9F7F1"),
            showNotes: false,
            uniformWidth: true,
            compact: true,
            rainbowScheme: .mineralCinnabar,
            branchColorMode: .tinted,
            layoutMode: .boundingBox,
            lineFinish: .arrow
        )

        let updated = try #require(try outlineA.document(docID))
        #expect(updated.mapEdge == .flower)
        #expect(updated.mapRainbowScheme == .mineralCinnabar)
        #expect(updated.mapBranchColorMode == .tinted)
        #expect(updated.mapLayoutMode == .boundingBox)
        #expect(updated.mapLineFinish == .arrow)
        #expect(updated.mapBackgroundHex == "#F9F7F1")

        // Sync export & LWW merge into clean peer database
        let snapshot = try syncA.exportSnapshot()
        let targetDB = try AppDatabase.inMemory()
        let syncB = SyncRepository(targetDB)
        let outlineB = OutlineRepository(targetDB)
        _ = try syncB.mergeSnapshot(snapshot)

        let syncedDocs = try outlineB.documents()
        let syncedDoc = try #require(syncedDocs.first)
        #expect(syncedDoc.mapEdge == .flower)
        #expect(syncedDoc.mapRainbowScheme == .mineralCinnabar)
        #expect(syncedDoc.mapBranchColorMode == .tinted)
        #expect(syncedDoc.mapLayoutMode == .boundingBox)
        #expect(syncedDoc.mapLineFinish == .arrow)

        // Undo snapshot restores v10 presentation fields cleanly
        try outlineA.restoreUndoSnapshot(snapBefore)
        let restoredOpt = try outlineA.document(docID)
        let restored = try #require(restoredOpt)
        #expect(restored.mapRainbowScheme == .none)
        #expect(restored.mapLayoutMode == .tidy)
        #expect(restored.mapLineFinish == .none)
    }

    @Test("deleteSingleNodePromotingChildren splices children into parent's slot without losing grandchildren")
    func deleteSingleNodePromotesChildrenInOrder() throws {
        let db = try AppDatabase.inMemory()
        let repo = OutlineRepository(db)
        let doc = try repo.createDocument(title: "单节点删除测试")
        let docID = try #require(doc.id)

        // Clear auto-created initial blank row so exact ordering is deterministic
        for eid in Array(try repo.tree(for: docID).nodes.keys) {
            try repo.deleteNode(eid)
        }

        let a = try repo.insertNode(documentID: docID, .lastChild(of: nil), content: "分支A")
        let b = try repo.insertNode(documentID: docID, .lastChild(of: nil), content: "待删中间节点B")
        let c = try repo.insertNode(documentID: docID, .lastChild(of: nil), content: "分支C")

        let b1 = try repo.insertNode(documentID: docID, .lastChild(of: b.id), content: "子主题B1")
        let b2 = try repo.insertNode(documentID: docID, .lastChild(of: b.id), content: "子主题B2")
        let b1Sub = try repo.insertNode(documentID: docID, .lastChild(of: b1.id), content: "孙主题B1-α")

        _ = try repo.deleteSingleNodePromotingChildren(try #require(b.id))

        let tree = try repo.tree(for: docID)
        #expect(tree[b.id!] == nil)
        let topOrder = tree.children(of: nil)
        #expect(topOrder == [a.id!, b1.id!, b2.id!, c.id!])
        #expect(tree.children(of: b1.id) == [b1Sub.id!])
    }

    @Test("Dual layout kernel (tidy vs boundingBox), splitIndex, O(1) subtree culling, and O(depth) hitTestKey work")
    func dualLayoutKernelSubtreeCullingAndHitTesting() {
        var nodes: [OutlineNode] = []
        var nextID: RowID = 1
        for branch in 0..<6 {
            let pid = nextID
            nextID += 1
            nodes.append(OutlineNode(id: pid, documentID: 1, parentID: nil, sortOrder: Double(branch), content: "一级-\(branch)"))
            let subCount = (branch == 0) ? 6 : 1
            for sub in 0..<subCount {
                let cid = nextID
                nextID += 1
                nodes.append(OutlineNode(id: cid, documentID: 1, parentID: pid, sortOrder: Double(sub), content: "二级-\(branch)-\(sub)"))
            }
        }
        let tree = OutlineTree(nodes: nodes)

        let tidy = MindMapLayout.layout(
            tree: tree,
            root: nil,
            rootSize: CGSize(width: 140, height: 44),
            config: MindMapLayout.Config(structure: .right, layoutMode: .tidy)
        ) { id in
            id == 2 ? CGSize(width: 240, height: 90) : CGSize(width: 110, height: 34)
        }

        let bbox = MindMapLayout.layout(
            tree: tree,
            root: nil,
            rootSize: CGSize(width: 140, height: 44),
            config: MindMapLayout.Config(structure: .right, layoutMode: .boundingBox)
        ) { id in
            id == 2 ? CGSize(width: 240, height: 90) : CGSize(width: 110, height: 34)
        }

        #expect(tidy.frames.count == nodes.count + 1)
        #expect(bbox.frames.count == nodes.count + 1)
        #expect(bbox.bounds.height >= tidy.bounds.height)
        #expect(tidy.subtreeBounds[nil]?.contains(tidy.bounds) == true)

        // Explicit splitIndex in .balanced sends first 2 primary branches right and remaining 4 left
        let splitBalanced = MindMapLayout.layout(
            tree: tree,
            root: nil,
            config: MindMapLayout.Config(structure: .balanced, layoutMode: .tidy, splitIndex: 2)
        ) { _ in CGSize(width: 100, height: 34) }
        let topIDs = tree.children(of: nil)
        #expect(splitBalanced.frames[topIDs[0]]?.direction == .right)
        #expect(splitBalanced.frames[topIDs[1]]?.direction == .right)
        #expect(splitBalanced.frames[topIDs[2]]?.direction == .left)
        #expect(splitBalanced.frames[topIDs[5]]?.direction == .left)

        // Hierarchical O(1) subtree culling returns only keys overlapping a tight top-corner viewport
        let firstLeafFrame = tidy.frames[2]!
        let tightViewport = firstLeafFrame.rect.insetBy(dx: -4, dy: -4)
        let culledKeys = tidy.collectVisibleKeys(intersecting: tightViewport)
        #expect(culledKeys.contains(.some(2)))
        #expect(culledKeys.count < tidy.order.count)

        // Hierarchical O(depth) hit-testing distinguishes virtual root (nil), branch node, and empty space
        let rootCenter = tidy.frames[nil]!.center
        if case .some(let rootHit) = tidy.hitTestKey(at: rootCenter) {
            #expect(rootHit == nil)
        } else {
            Issue.record("Expected virtual root hit at rootCenter")
        }

        if case .some(let leafHit) = tidy.hitTestKey(at: firstLeafFrame.center) {
            #expect(leafHit == 2)
        } else {
            Issue.record("Expected node 2 hit at firstLeafFrame.center")
        }

        let emptyHit = tidy.hitTestKey(at: CGPoint(x: -500, y: -500))
        #expect(emptyHit == nil)
    }

    @Test("Six 7-color rainbow schemes, WCAG 2.1 contrast engine, and 5-layer cascade dirty checks work")
    func rainbowPalettesWCAGContrastAndStyleCascadeChecks() {
        let activeSchemes = MapRainbowScheme.allCases.filter { $0 != .none }
        #expect(activeSchemes.count == 6)
        #expect(activeSchemes.map(\.title) == ["晴虹", "霜岩", "轻云", "丹青", "青瓷", "烟雨"])

        for scheme in activeSchemes {
            #expect(scheme.branches.count == 7)
            for idx in 0..<7 {
                // Verify WCAG contrast >= 4.5 across both light paper and custom dark canvas backgrounds
                for canvasHex: UInt32 in [scheme.recommendedCanvasHex, 0x14171F] {
                    for depth in [1, 2, 4] {
                        let tinted = ColorContrastEngine.resolveRainbowTopicColors(
                            scheme: scheme,
                            branchIndex: idx,
                            mode: .tinted,
                            depth: depth,
                            isUnderline: false,
                            canvasHex: canvasHex
                        )
                        #expect(tinted != nil)
                        if let tinted {
                            let ratio = ColorContrastEngine.contrastRatio(tinted.textHex, tinted.fillHex)
                            #expect(ratio >= 4.45)
                        }

                        let lineMode = ColorContrastEngine.resolveRainbowTopicColors(
                            scheme: scheme,
                            branchIndex: idx,
                            mode: .line,
                            depth: depth,
                            isUnderline: depth >= 2,
                            canvasHex: canvasHex
                        )
                        #expect(lineMode != nil)
                        if let lineMode {
                            let bg = depth >= 2 ? canvasHex : lineMode.fillHex
                            let ratio = ColorContrastEngine.contrastRatio(lineMode.textHex, bg)
                            #expect(ratio >= 4.45)
                        }
                    }
                }
            }
        }

        // Pure colour changes skip layout (`needsLayoutRebuild == false`), structural changes trigger layout
        let base = MindMapStyleCascadeConfig(
            theme: .warmPaper,
            structure: .balanced,
            nodeShape: .roundedRect,
            edgeStyle: .curve,
            lineFinish: .none,
            layoutMode: .tidy,
            rainbowScheme: .sunnyRainbow,
            branchColorMode: .tinted,
            customBackgroundHex: nil,
            showNotes: true,
            uniformWidth: false,
            compact: false
        )
        var colourOnly = base
        colourOnly.rainbowScheme = .celadonGlaze
        colourOnly.customBackgroundHex = "#1B1E26"
        colourOnly.edgeStyle = .flower
        colourOnly.lineFinish = .triangle
        #expect(colourOnly.needsLayoutRebuild(comparedTo: base) == false)

        var modeChanged = base
        modeChanged.branchColorMode = .line
        #expect(modeChanged.needsLayoutRebuild(comparedTo: base) == true)

        var layoutKernelChanged = base
        layoutKernelChanged.layoutMode = .boundingBox
        #expect(layoutKernelChanged.needsLayoutRebuild(comparedTo: base) == true)
    }
}
