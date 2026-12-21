import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
import MindAnkiModels
@testable import MindAnkiSync

@Suite("Mind map layout & outline tree")
struct MindMapLayoutTests {
    func node(_ id: RowID, _ parent: RowID?, _ order: Double, collapsed: Bool = false) -> OutlineNode {
        OutlineNode(id: id, documentID: 1, parentID: parent, sortOrder: order, content: "n\(id)", isCollapsed: collapsed)
    }

    var sample: OutlineTree {
        OutlineTree(nodes: [
            node(1, nil, 1), node(2, 1, 1), node(3, 1, 2), node(4, 3, 1), node(5, 3, 2),
            node(6, nil, 2), node(7, 6, 1, collapsed: false), node(8, 7, 1),
        ])
    }

    @Test func noOverlapsAndParentsCentered() {
        let r = MindMapLayout.layout(tree: sample, root: nil) { _ in CGSize(width: 80, height: 30) }
        #expect(r.frames.count == 9)
        let rects = Array(r.frames.values.map(\.rect))
        for i in rects.indices {
            for j in rects.indices where j > i {
                #expect(!rects[i].insetBy(dx: 1, dy: 1).intersects(rects[j]))
            }
        }
        // Node 3 is centred between its children 4 and 5.
        let c3 = r.frames[3]!.center.y, c4 = r.frames[4]!.center.y, c5 = r.frames[5]!.center.y
        #expect(abs(c3 - (c4 + c5) / 2) < 0.001)
        // Children are to the right of their parents.
        for e in r.edges { #expect(r.frames[e.to]!.rect.minX > r.frames[e.from]!.rect.maxX) }
        #expect(r.order.first! == nil)
        #expect(r.bounds.minY >= -0.001)
    }

    @Test func collapsedHidesChildren() {
        var nodes = sample.nodes.values.map { $0 }
        if let i = nodes.firstIndex(where: { $0.id == 3 }) { nodes[i].isCollapsed = true }
        let r = MindMapLayout.layout(tree: OutlineTree(nodes: nodes), root: nil) { _ in CGSize(width: 50, height: 20) }
        #expect(r.frames[4] == nil)
        #expect(r.frames[3]?.hasHiddenChildren == true)
    }

    @Test func hoistedRoot() {
        let r = MindMapLayout.layout(tree: sample, root: 3) { _ in CGSize(width: 50, height: 20) }
        #expect(Set(r.frames.keys.compactMap { $0 }) == [3, 4, 5])
    }

    @Test func contourCompaction() {
        // A tall first subtree and a shallow second one: the second should tuck
        // closer than the full height of the first subtree's deep levels.
        var nodes = [node(1, nil, 1), node(2, nil, 2)]
        for k in 0..<6 { nodes.append(node(RowID(10 + k), 1, Double(k))) }
        let r = MindMapLayout.layout(tree: OutlineTree(nodes: nodes), root: nil) { id in
            id == 1 ? CGSize(width: 60, height: 20) : CGSize(width: 60, height: 20)
        }
        let gap = r.frames[2]!.rect.minY - r.frames[1]!.rect.maxY
        #expect(gap >= 14 - 0.001)
        // Without compaction the gap would be ≥ the children block (~6 × 34 / 2).
        #expect(gap < 6 * 34 / 2)
    }

    @Test func treeNavigation() {
        let t = sample
        #expect(t.roots == [1, 6])
        #expect(t.ancestors(of: 5) == [1, 3])
        #expect(t.subtree(of: 1) == [1, 2, 3, 4, 5])
        #expect(t.previousSibling(of: 3) == 2 && t.nextSibling(of: 2) == 3)
        #expect(t.visibleRows().map(\.id) == [1, 2, 3, 4, 5, 6, 7, 8])
        #expect(t.visibleRows(hoisted: 3).map(\.depth) == [0, 0])
        #expect(t.visiblePredecessor(of: 6) == 5)
        #expect(t.breadcrumb(for: 4) == ["n1", "n3"])
    }
}
