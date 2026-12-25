#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import MindAnkiModels
@testable import MindAnkiSync
import Testing

@Suite("v0.27.0 Regression & Stability Tests")
struct V0270OptimizationRegressionTests {

    @Test("Card back text places parent note first followed by each child and its note in order")
    func cardBackTextOrderingAndMarkers() {
        let nodes: [OutlineNode] = [
            OutlineNode(
                id: 1, documentID: 1, parentID: nil, sortOrder: 0,
                content: "核心概念", note: "总括备注",
                qaCardMode: .children,
                markers: "\(NodeMarker.p1.rawValue),\(NodeMarker.stickerTrophy.rawValue)"
            ),
            OutlineNode(
                id: 2, documentID: 1, parentID: 1, sortOrder: 0,
                content: "要点一", note: "要点一详解",
                markers: NodeMarker.flagGreen.rawValue
            ),
            OutlineNode(
                id: 3, documentID: 1, parentID: 1, sortOrder: 1,
                content: "要点二", note: "要点二详解",
                markers: NodeMarker.star.rawValue
            ),
        ]
        let tree = OutlineTree(nodes: nodes)
        let card = Flashcard(documentID: 1, nodeID: 1, cardType: .qaChildren, clozeIndex: 0)
        let proj = CardProjection(card: card, tree: tree)

        #expect(proj != nil)
        #expect(proj?.frontMarkers == [.p1, .stickerTrophy])
        #expect(proj?.branch.count == 2)
        #expect(proj?.branch[0].markers == [.flagGreen])
        #expect(proj?.branch[1].markers == [.star])

        let back = proj?.backText ?? ""
        let parentNoteIdx = back.range(of: "总括备注")?.lowerBound
        let child1Idx = back.range(of: "要点一")?.lowerBound
        let child1NoteIdx = back.range(of: "要点一详解")?.lowerBound
        let child2Idx = back.range(of: "要点二")?.lowerBound
        let child2NoteIdx = back.range(of: "要点二详解")?.lowerBound

        #expect(parentNoteIdx != nil && child1Idx != nil && child1NoteIdx != nil && child2Idx != nil && child2NoteIdx != nil)
        if let p = parentNoteIdx, let c1 = child1Idx, let c1n = child1NoteIdx, let c2 = child2Idx, let c2n = child2NoteIdx {
            #expect(p < c1)
            #expect(c1 < c1n)
            #expect(c1n < c2)
            #expect(c2 < c2n)
        }
    }

    @Test("Inline node table persists rich-text cell styles across JSON round-trip")
    func inlineNodeTableRichTextRoundTrip() {
        let styled = InlineRichText.applyStyle(.bold, to: "重点列", utf16Range: NSRange(location: 0, length: 3)).newText
        let colored = InlineRichText.applyStyle(.color(0xE5484D), to: "高频", utf16Range: NSRange(location: 0, length: 2)).newText
        let table = MindMapNodeTable(rows: [
            [styled, "说明"],
            [colored, "==高亮值=="],
        ])
        let encoded = table.encodedJSON()
        let decoded = MindMapNodeTable.decode(encoded)
        #expect(decoded == table)
        #expect(decoded?.columnCount == 2)
        #expect(InlineRichText.plainDisplayText(decoded?.rows[0][0] ?? "") == "重点列")
        #expect(InlineRichText.plainDisplayText(decoded?.rows[1][0] ?? "") == "高频")
        #expect(InlineRichText.plainDisplayText(decoded?.rows[1][1] ?? "") == "高亮值")
    }

    @Test("MindMapLayout uniformSiblingWidth allows shrinking below peer widths and respects live overrides")
    func mindMapLayoutUniformWidthShrinkAndGrow() {
        let nodes: [OutlineNode] = [
            OutlineNode(id: 1, documentID: 1, parentID: nil, sortOrder: 0, content: "分支一"),
            OutlineNode(id: 2, documentID: 1, parentID: nil, sortOrder: 1, content: "分支二"),
            OutlineNode(id: 3, documentID: 1, parentID: 1, sortOrder: 0, content: "子节点甲", customWidth: 260),
            OutlineNode(id: 4, documentID: 1, parentID: 1, sortOrder: 1, content: "子节点乙", customWidth: 260),
        ]
        let tree = OutlineTree(nodes: nodes)
        let wideResult = MindMapLayout.layout(
            tree: tree,
            root: nil,
            config: .init(structure: .right, uniformSiblingWidth: true, compact: false)
        ) { id in
            guard let n = tree[id] else { return CGSize(width: 120, height: 36) }
            return CGSize(width: CGFloat(n.customWidth ?? 120), height: 34)
        }
        let shrunkResult = MindMapLayout.layout(
            tree: tree,
            root: nil,
            config: .init(structure: .right, uniformSiblingWidth: true, compact: false)
        ) { id in
            CGSize(width: (id == 3 || id == 4) ? 140 : 120, height: 34)
        }
        let wideW = wideResult.frames[3]?.rect.width ?? 0
        let shrunkW = shrunkResult.frames[3]?.rect.width ?? 0
        #expect(wideW >= 259)
        #expect(shrunkW <= 145)
        #expect(shrunkW < wideW)
    }
}
