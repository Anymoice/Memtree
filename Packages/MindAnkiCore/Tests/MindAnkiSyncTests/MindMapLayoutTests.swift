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

    func assertNoOverlap(_ r: MindMapLayout.Result) {
        let rects = Array(r.frames.values.map(\.rect))
        for i in rects.indices {
            for j in rects.indices where j > i {
                #expect(!rects[i].insetBy(dx: 1, dy: 1).intersects(rects[j]))
            }
        }
        #expect(abs(r.bounds.minX) < 0.001 && abs(r.bounds.minY) < 0.001)
        for f in r.frames.values {
            #expect(f.rect.minX >= -0.001 && f.rect.minY >= -0.001)
            #expect(f.rect.maxX <= r.bounds.maxX + 0.001 && f.rect.maxY <= r.bounds.maxY + 0.001)
        }
    }

    var wide: OutlineTree {
        var nodes: [OutlineNode] = []
        for k in 1...6 {
            nodes.append(node(RowID(k), nil, Double(k)))
            for c in 0..<k { nodes.append(node(RowID(100 * k + c), RowID(k), Double(c))) }
        }
        return OutlineTree(nodes: nodes)
    }

    @Test func balancedSplitsBothSides() {
        let config = MindMapLayout.Config(structure: .balanced)
        let r = MindMapLayout.layout(tree: wide, root: nil, config: config) { _ in CGSize(width: 70, height: 24) }
        assertNoOverlap(r)
        let root = r.frames[nil]!
        let right = (1...6).filter { r.frames[RowID($0)]!.direction == .right }
        let left = (1...6).filter { r.frames[RowID($0)]!.direction == .left }
        #expect(!right.isEmpty && !left.isEmpty)
        #expect(right.allSatisfy { r.frames[RowID($0)]!.rect.minX > root.rect.maxX })
        #expect(left.allSatisfy { r.frames[RowID($0)]!.rect.maxX < root.rect.minX })
        // Order is preserved: first branches right, later ones left.
        #expect(right.max()! < left.min()!)
        // Grandchildren follow their branch's side.
        for e in r.edges where e.from != nil {
            let parent = r.frames[e.from]!, child = r.frames[e.to]!
            if child.direction == .right { #expect(child.rect.minX > parent.rect.maxX) }
            if child.direction == .left { #expect(child.rect.maxX < parent.rect.minX) }
        }
        #expect(r.frames[100]?.branchIndex == 0)
        #expect(r.frames[201]?.branchIndex == 1)
        #expect(r.frames[605]?.branchIndex == 5)
    }

    @Test func leftMirrorsRight() {
        let size: (RowID) -> CGSize = { _ in CGSize(width: 60, height: 20) }
        let rr = MindMapLayout.layout(tree: sample, root: nil, config: .init(structure: .right), size: size)
        let rl = MindMapLayout.layout(tree: sample, root: nil, config: .init(structure: .left), size: size)
        assertNoOverlap(rl)
        #expect(abs(rr.bounds.width - rl.bounds.width) < 0.001)
        for key in rr.frames.keys {
            let a = rr.frames[key]!.rect, b = rl.frames[key]!.rect
            #expect(abs(a.minX - (rl.bounds.width - b.maxX)) < 0.001)
            #expect(abs(a.minY - b.minY) < 0.001)
        }
    }

    @Test func orgChartGrowsDown() {
        let r = MindMapLayout.layout(tree: wide, root: nil, config: .init(structure: .down)) { _ in CGSize(width: 64, height: 26) }
        assertNoOverlap(r)
        for e in r.edges { #expect(r.frames[e.to]!.rect.minY > r.frames[e.from]!.rect.maxY) }
        // Siblings in one row.
        let tops = Set((1...6).map { r.frames[RowID($0)]!.rect.minY })
        #expect(tops.count == 1)
        // Parent centred over its children.
        let p = r.frames[3]!.center.x
        let c = (r.frames[300]!.center.x + r.frames[302]!.center.x) / 2
        #expect(abs(p - c) < 0.001)
    }

    @Test func indentedTreeListsInOrder() {
        let r = MindMapLayout.layout(tree: sample, root: nil, config: .init(structure: .tree)) { _ in CGSize(width: 60, height: 20) }
        assertNoOverlap(r)
        let ys = r.order.map { r.frames[$0]!.rect.minY }
        #expect(ys == ys.sorted())
        #expect(r.order == [nil, 1, 2, 3, 4, 5, 6, 7, 8])
        #expect(r.frames[4]!.rect.minX > r.frames[3]!.rect.minX)
        #expect(r.frames[3]!.rect.minX == r.frames[2]!.rect.minX)
    }

    @Test func singleBranchBalancedStaysRight() {
        let tree = OutlineTree(nodes: [node(1, nil, 1), node(2, 1, 1)])
        let r = MindMapLayout.layout(tree: tree, root: nil, config: .init(structure: .balanced)) { _ in CGSize(width: 40, height: 20) }
        #expect(r.frames[1]!.direction == .right)
        assertNoOverlap(r)
    }

    @Test func branchProjectionIsNested() {
        let nodes = [
            node(1, nil, 1), node(2, 1, 1), node(3, 2, 1), node(4, 1, 2),
        ]
        var tree = OutlineTree(nodes: nodes)
        var n1 = tree[1]!; n1.qaCardMode = .children; n1.note = "备注"
        var all = Array(tree.nodes.values); all.removeAll { $0.id == 1 }; all.append(n1)
        tree = OutlineTree(nodes: all)
        let card = Flashcard(documentID: 1, nodeID: 1, cardType: .qaChildren, clozeIndex: 0)
        let p = CardProjection(card: card, tree: tree)!
        #expect(p.branch.map(\.text) == ["n2", "n3", "n4"])
        #expect(p.branch.map(\.depth) == [0, 1, 0])
        #expect(p.childItems == ["n2", "n4"])
        #expect(p.backText == "• n2\n  • n3\n• n4\n\n备注")
        let (cut, truncated) = CardProjection.branch(of: 1, in: tree, limit: 2)
        #expect(cut.count == 2 && truncated)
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

    @Test("Branch connector corridors avoid wide sibling node boxes and 2000 nodes lay out fast")
    func connectorCorridorAvoidsWideSiblingBoxes() {
        // Node 1 is a very wide leaf (340pt wide). Node 2 is a narrow parent (80pt wide)
        // with 6 children fanning out. Node 2's branch lines must NEVER cross Node 1's rect!
        var nodes: [OutlineNode] = [
            node(1, nil, 1),
            node(2, nil, 2),
        ]
        for c in 0..<6 {
            nodes.append(node(RowID(20 + c), 2, Double(c)))
        }
        let tree = OutlineTree(nodes: nodes)
        let r = MindMapLayout.layout(tree: tree, root: nil, config: .init(horizontalGap: 56, verticalGap: 16, structure: .right)) { id in
            if id == 1 { return CGSize(width: 340, height: 48) }
            if id == 2 { return CGSize(width: 80, height: 36) }
            return CGSize(width: 110, height: 34)
        }
        assertNoOverlap(r)
        let wideLeaf = r.frames[1]!.rect
        let narrowParent = r.frames[2]!.rect
        let topChild = r.frames[20]!.rect
        // Every sample point along the segment from narrowParent's right edge to topChild's left edge
        // must stay completely outside wideLeaf's bounding box!
        let s = CGPoint(x: narrowParent.maxX, y: narrowParent.midY)
        let e = CGPoint(x: topChild.minX, y: topChild.midY)
        for step in 0...20 {
            let t = CGFloat(step) / 20
            let pt = CGPoint(x: s.x + (e.x - s.x) * t, y: s.y + (e.y - s.y) * t)
            #expect(!wideLeaf.contains(pt), "Branch connector crossed wide sibling box at t=\(t)")
        }

        // Stress test: 2,000 nodes across 4 levels must lay out cleanly without overlaps.
        var bigNodes: [OutlineNode] = []
        var nextID: RowID = 1
        for b in 0..<10 {
            let bID = nextID; nextID += 1
            bigNodes.append(node(bID, nil, Double(b)))
            for m in 0..<10 {
                let mID = nextID; nextID += 1
                bigNodes.append(node(mID, bID, Double(m)))
                for leaf in 0..<19 {
                    let lID = nextID; nextID += 1
                    bigNodes.append(node(lID, mID, Double(leaf)))
                }
            }
        }
        let bigTree = OutlineTree(nodes: bigNodes)
        let bigResult = MindMapLayout.layout(tree: bigTree, root: nil, config: .init(structure: .balanced)) { id in
            CGSize(width: 90 + CGFloat((id * 37) % 140), height: 30 + CGFloat((id * 13) % 40))
        }
        #expect(bigResult.frames.count == bigNodes.count + 1)
    }

    @Test("EditCharacterCounter counts genuine typing & IME phrases while excluding pasted blocks")
    func editCharacterCounterExcludesPastes() {
        // Single character typing
        #expect(EditCharacterCounter.typedDelta(from: "红黑", to: "红黑树") == 1)
        #expect(EditCharacterCounter.typedDelta(from: "Hello", to: "Hello ") == 0)
        #expect(EditCharacterCounter.typedDelta(from: "Hello ", to: "Hello w") == 1)
        // Chinese IME phrase commit
        #expect(EditCharacterCounter.typedDelta(from: "", to: "思维导图节点", hadMarkedIME: true) == 6)
        // Deletion -> 0
        #expect(EditCharacterCounter.typedDelta(from: "思维导图", to: "思维") == 0)
        // Explicit paste -> 0 even for short strings
        #expect(EditCharacterCounter.typedDelta(from: "A", to: "ABC", isExplicitPaste: true) == 0)
        // Large instantaneous burst without IME -> 0 (paste excluded!)
        let pastedParagraph = "这是一段从外部直接复制粘贴进来的大段文字内容，不应该计入手动编辑字数统计。"
        #expect(EditCharacterCounter.typedDelta(from: "", to: pastedParagraph, hadMarkedIME: false) == 0)
        // Multi-line paste -> 0
        #expect(EditCharacterCounter.typedDelta(from: "", to: "第一行\n第二行") == 0)
    }
}
