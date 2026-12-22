import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("Memtree v0.11.0 Mind Map Engine — Cubic Control-Point Relations & Legacy JSON Compatibility")
struct V0110MindMapEngineTests {
    @Test("MindMapRelation decodes legacy pre-v0.11 JSON and round-trips custom 2D cubic Bézier control points")
    func relationLegacyDecodeAndCubicControlPointRoundTrip() throws {
        // Legacy pre-v0.11 JSON without control1DX/DY or control2DX/DY keys
        let legacyJSON = """
        [{"id":"rel-legacy","fromNodeID":10,"toNodeID":20,"label":"前置依赖","color":"blue","curvature":0.3}]
        """
        let legacyDoc = Document(title: "旧版导图", mapRelationsJson: legacyJSON)
        let decodedLegacy = legacyDoc.mapRelations
        #expect(decodedLegacy.count == 1)
        let first = try #require(decodedLegacy.first)
        #expect(first.id == "rel-legacy")
        #expect(first.label == "前置依赖")
        #expect(first.color == NodeColor.blue)
        #expect(first.hasCustomControl1 == false)
        #expect(first.hasCustomControl2 == false)
        #expect(first.hasCustomControlPoints == false)

        // Custom cubic control points P1 & P2 + reset
        var custom = MindMapRelation(
            id: "rel-cubic",
            fromNodeID: 10,
            toNodeID: 20,
            label: "因果推导",
            color: .orange,
            curvature: 0.25,
            control1DX: 120.5,
            control1DY: -84.0,
            control2DX: -96.25,
            control2DY: -72.5
        )
        #expect(custom.hasCustomControl1 == true)
        #expect(custom.hasCustomControl2 == true)
        #expect(custom.hasCustomControlPoints == true)

        var holder = Document(title: "新版导图")
        holder.mapRelations = [custom]
        let roundTripped = try #require(holder.mapRelations.first)
        #expect(roundTripped == custom)
        #expect(roundTripped.control1DX == 120.5)
        #expect(roundTripped.control1DY == -84.0)
        #expect(roundTripped.control2DX == -96.25)
        #expect(roundTripped.control2DY == -72.5)
        #expect(roundTripped.label == "因果推导")

        custom.resetControlPoints()
        #expect(custom.hasCustomControlPoints == false)
        #expect(custom.control1DX == nil)
        #expect(custom.control2DY == nil)
    }

    @Test("OutlineRepository persists cubic control-point relations across undo/redo and SyncSnapshot merge")
    func cubicRelationPersistenceUndoRedoAndSync() throws {
        let dbA = try AppDatabase.inMemory()
        let outlineA = OutlineRepository(dbA)
        let doc = try outlineA.createDocument(title: "v0.11 控制点箭头测试")
        let docID = try #require(doc.id)

        let n1 = try outlineA.insertNode(documentID: docID, .lastChild(of: nil), content: "起点主题")
        let n2 = try outlineA.insertNode(documentID: docID, .lastChild(of: nil), content: "终点主题")
        let id1 = try #require(n1.id)
        let id2 = try #require(n2.id)

        let initialRel = MindMapRelation(
            id: "r1",
            fromNodeID: id1,
            toNodeID: id2,
            label: "初始关联",
            color: .orange
        )
        try outlineA.upsertRelation(docID, initialRel)

        let undoBeforeDrag = try outlineA.captureUndoSnapshot(docID)

        var draggedRel = initialRel
        draggedRel.label = "核心制约关系"
        draggedRel.color = .purple
        draggedRel.control1DX = 140
        draggedRel.control1DY = -110
        draggedRel.control2DX = -135
        draggedRel.control2DY = -95
        try outlineA.upsertRelation(docID, draggedRel)

        let savedDoc = try #require(try outlineA.document(docID))
        let savedRel = try #require(savedDoc.mapRelations.first)
        #expect(savedRel.label == "核心制约关系")
        #expect(savedRel.color == NodeColor.purple)
        #expect(savedRel.control1DX == 140)
        #expect(savedRel.control2DY == -95)

        // SyncSnapshot merge into second database preserves cubic control handles & label
        let snapshot = try SyncRepository(dbA).exportSnapshot()
        let dbB = try AppDatabase.inMemory()
        _ = try SyncRepository(dbB).mergeSnapshot(snapshot)
        let syncedDoc = try #require(try OutlineRepository(dbB).documents().first(where: { $0.title == "v0.11 控制点箭头测试" }))
        let syncedRel = try #require(syncedDoc.mapRelations.first)
        #expect(syncedRel == draggedRel)

        // Undo restores pre-drag state cleanly
        try outlineA.restoreUndoSnapshot(undoBeforeDrag)
        let undoneDoc = try #require(try outlineA.document(docID))
        let undoneRel = try #require(undoneDoc.mapRelations.first)
        #expect(undoneRel.label == "初始关联")
        #expect(undoneRel.hasCustomControlPoints == false)
    }
}
