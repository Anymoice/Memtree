import MindAnkiCore
import SwiftUI
#if canImport(PencilKit) && os(iOS)
import PencilKit
#endif

// MARK: - 1. Node Style Painter (格式刷)

struct MindMapStyleBrush: Sendable, Equatable {
    var textColor: NodeColor?
    var highlight: NodeColor?
    var textStyle: TextStyle
    var markers: [NodeMarker]
    var customWidth: Int?

    init(from node: OutlineNode) {
        self.textColor = node.textColor
        self.highlight = node.highlight
        self.textStyle = node.textStyle
        self.markers = node.markerList
        self.customWidth = node.customWidth
    }
}

// MARK: - 2. Mind Map Presentation / Walkthrough Mode (演说/逐层复盘模式)

struct MindMapPresentationBar: View {
    let orderedNodeIDs: [RowID]
    @Binding var currentIndex: Int
    let currentTitle: String
    let currentNote: String?
    let onFocusIndex: (Int) -> Void
    let onExit: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let note = currentNote, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: 460)
            }

            HStack(spacing: 10) {
                Label("演说模式", systemImage: "play.rectangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)

                Divider().frame(height: 16)

                Button {
                    let prev = max(0, currentIndex - 1)
                    currentIndex = prev
                    onFocusIndex(prev)
                } label: {
                    Image(systemName: "chevron.left.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(currentIndex <= 0)

                VStack(spacing: 1) {
                    Text(currentTitle.isEmpty ? "主题" : currentTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("\(min(currentIndex + 1, max(1, orderedNodeIDs.count))) / \(max(1, orderedNodeIDs.count))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 120, maxWidth: 220)

                Button {
                    let next = min(max(0, orderedNodeIDs.count - 1), currentIndex + 1)
                    currentIndex = next
                    onFocusIndex(next)
                } label: {
                    Image(systemName: "chevron.right.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(currentIndex >= orderedNodeIDs.count - 1)

                Divider().frame(height: 16)

                Button("退出演说") {
                    onExit()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        }
    }
}

// MARK: - 3. Mind Map Chapter Bookmarks (章节书签快速定位)

enum MindMapBookmarkStore {
    private static func key(for documentID: RowID) -> String {
        "memtree.bookmarks.doc.\(documentID)"
    }

    static func load(documentID: RowID) -> [RowID] {
        (UserDefaults.standard.array(forKey: key(for: documentID)) as? [Int64]) ?? []
    }

    static func toggle(nodeID: RowID, documentID: RowID) -> [RowID] {
        var list = load(documentID: documentID)
        if let idx = list.firstIndex(of: nodeID) {
            list.remove(at: idx)
        } else {
            list.append(nodeID)
        }
        UserDefaults.standard.set(list, forKey: key(for: documentID))
        return list
    }
}

struct MindMapBookmarksPopover: View {
    let documentID: RowID
    let tree: OutlineTree
    let selectedNodeID: RowID?
    @Binding var bookmarkedIDs: [RowID]
    let onJumpToNode: (RowID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("章节书签（\(bookmarkedIDs.count)）", systemImage: "bookmark.fill")
                    .font(.caption.weight(.bold))
                Spacer()
                if let sel = selectedNodeID {
                    let isMarked = bookmarkedIDs.contains(sel)
                    Button(isMarked ? "取消收藏" : "收藏当前节点") {
                        bookmarkedIDs = MindMapBookmarkStore.toggle(nodeID: sel, documentID: documentID)
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            Divider()
            let validIDs = bookmarkedIDs.filter { tree[$0] != nil }
            if validIDs.isEmpty {
                Text("选中任意章节节点后点击上方「收藏当前节点」，即可在大导图中一键定位。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(validIDs, id: \.self) { nid in
                            if let node = tree[nid] {
                                HStack(spacing: 6) {
                                    Button {
                                        onJumpToNode(nid)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "bookmark.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.orange)
                                            Text(InlineRichText.plainDisplayText(node.content))
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        bookmarkedIDs = MindMapBookmarkStore.toggle(nodeID: nid, documentID: documentID)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(12)
        .frame(width: 280)
        .background(Theme.cardBackground)
    }
}

// MARK: - 4. Built-in & Custom Learning Templates Gallery (学习模板库)

struct MindMapTemplatePreset: Identifiable, Codable, Sendable {
    struct Branch: Codable, Sendable {
        var title: String
        var note: String?
        var children: [Branch]
    }

    var id: String
    var name: String
    var subtitle: String
    var icon: String
    var structure: MapStructure
    var branches: [Branch]
    var isCustom: Bool

    static let builtIn: [MindMapTemplatePreset] = [
        MindMapTemplatePreset(
            id: "cornell",
            name: "康奈尔笔记法",
            subtitle: "线索提问 + 核心笔记 + 底部总结，高效备考",
            icon: "rectangle.split.2x2",
            structure: .right,
            branches: [
                Branch(title: "核心线索与问题", note: "把本节考点提炼为 3–5 个自测问题", children: [
                    Branch(title: "核心概念是什么？", children: []),
                    Branch(title: "适用条件与易错点？", children: []),
                ]),
                Branch(title: "课堂/阅读笔记区", children: [
                    Branch(title: "关键定义与公式", children: []),
                    Branch(title: "典型例题拆解", children: []),
                ]),
                Branch(title: "一句话总结与复盘", note: "合上书本用自己的话复述", children: []),
            ],
            isCustom: false
        ),
        MindMapTemplatePreset(
            id: "feynman",
            name: "费曼学习复盘",
            subtitle: "概念 → 通俗讲解 → 查漏补缺 → 类比简化",
            icon: "lightbulb.fill",
            structure: .balanced,
            branches: [
                Branch(title: "1. 目标概念", children: [Branch(title: "核心定义", children: [])]),
                Branch(title: "2. 讲给外行听", children: [Branch(title: "生活中的类比案例", children: [])]),
                Branch(title: "3. 卡壳与盲区", children: [Branch(title: "回查教材补齐的漏洞", children: [])]),
                Branch(title: "4. 精炼卡片化", children: [Branch(title: "提炼 3 张高频考点卡", children: [])]),
            ],
            isCustom: false
        ),
        MindMapTemplatePreset(
            id: "error-analysis",
            name: "错题归因复盘树",
            subtitle: "定位错因 → 修正思路 → 同类变式",
            icon: "exclamationmark.triangle.fill",
            structure: .right,
            branches: [
                Branch(title: "原题与我的错解", children: [Branch(title: "当时为什么这样选/算？", children: [])]),
                Branch(title: "根因诊断", children: [
                    Branch(title: "概念混淆", children: []),
                    Branch(title: "审题遗漏条件", children: []),
                    Branch(title: "计算/步骤失误", children: []),
                ]),
                Branch(title: "标准解法与防坑口诀", children: []),
                Branch(title: "同类变式题", children: []),
            ],
            isCustom: false
        ),
        MindMapTemplatePreset(
            id: "paper-reading",
            name: "论文精读五步法",
            subtitle: "背景动机 → 核心方法 → 实验结论 → 局限启发",
            icon: "doc.text.magnifyingglass",
            structure: .right,
            branches: [
                Branch(title: "1. 研究背景与痛点", children: [Branch(title: "现有工作缺陷", children: [])]),
                Branch(title: "2. 核心创新点（Contributions）", children: []),
                Branch(title: "3. 方法与架构细节", children: [Branch(title: "关键公式/模块", children: [])]),
                Branch(title: "4. 实验指标与消融分析", children: []),
                Branch(title: "5. 局限性与我的启发", children: []),
            ],
            isCustom: false
        ),
        MindMapTemplatePreset(
            id: "chapter-mastery",
            name: "考研/期末章节总览",
            subtitle: "知识框架 + 高频考点 + 真题规律",
            icon: "graduationcap.fill",
            structure: .balanced,
            branches: [
                Branch(title: "知识体系框架", children: [Branch(title: "节 1：基础概念", children: []), Branch(title: "节 2：核心定理", children: [])]),
                Branch(title: "必背公式与结论", children: []),
                Branch(title: "历年真题高频考法", children: []),
                Branch(title: "考前冲刺易错清单", children: []),
            ],
            isCustom: false
        ),
    ]

    private static let customKey = "memtree.customMindMapTemplates.v1"

    static func loadCustom() -> [MindMapTemplatePreset] {
        guard let data = UserDefaults.standard.data(forKey: customKey),
              let decoded = try? JSONDecoder().decode([MindMapTemplatePreset].self, from: data) else {
            return []
        }
        return decoded
    }

    static func saveCustom(_ templates: [MindMapTemplatePreset]) {
        if let data = try? JSONEncoder().encode(templates) {
            UserDefaults.standard.set(data, forKey: customKey)
        }
    }

    static func captureFromTree(name: String, structure: MapStructure, tree: OutlineTree) -> MindMapTemplatePreset {
        func buildBranch(_ id: RowID, depth: Int) -> Branch {
            let node = tree[id]
            let kids = depth < 5 ? tree.children(of: id).map { buildBranch($0, depth: depth + 1) } : []
            return Branch(
                title: InlineRichText.plainDisplayText(node?.content ?? ""),
                note: node?.note,
                children: kids
            )
        }
        let topBranches = tree.children(of: nil).map { buildBranch($0, depth: 0) }
        return MindMapTemplatePreset(
            id: "custom-\(UUID().uuidString)",
            name: name,
            subtitle: "自定义模板 · \(topBranches.count) 个一级分支",
            icon: "star.square.fill",
            structure: structure,
            branches: topBranches,
            isCustom: true
        )
    }
}

struct MindMapTemplateGallerySheet: View {
    let onPickTemplate: (MindMapTemplatePreset) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var customTemplates: [MindMapTemplatePreset] = MindMapTemplatePreset.loadCustom()

    var body: some View {
        NavigationStack {
            List {
                if !customTemplates.isEmpty {
                    Section("我的自定义模板") {
                        ForEach(customTemplates) { tpl in
                            templateRow(tpl)
                        }
                        .onDelete { offsets in
                            customTemplates.remove(atOffsets: offsets)
                            MindMapTemplatePreset.saveCustom(customTemplates)
                        }
                    }
                }
                Section("内置高效学习模板") {
                    ForEach(MindMapTemplatePreset.builtIn) { tpl in
                        templateRow(tpl)
                    }
                }
            }
            .navigationTitle("从模板新建导图")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }

    private func templateRow(_ tpl: MindMapTemplatePreset) -> some View {
        Button {
            dismiss()
            onPickTemplate(tpl)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: tpl.icon)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tpl.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(tpl.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 5. Apple Pencil / Freehand Mind Map Annotation Layer (手写批注层)

struct MindMapFreehandAnnotationLayer: View {
    let documentID: RowID
    let isDrawingEnabled: Bool

    #if canImport(PencilKit) && os(iOS)
    @State private var canvasView = PKCanvasView()
    @State private var toolPicker = PKToolPicker()

    var body: some View {
        PencilAnnotationRepresentable(
            canvasView: canvasView,
            toolPicker: toolPicker,
            isDrawingEnabled: isDrawingEnabled,
            storageKey: "memtree.pencil.doc.\(documentID)"
        )
        .allowsHitTesting(isDrawingEnabled)
    }
    #else
    @State private var strokes: [[CGPoint]] = []
    @State private var activeStroke: [CGPoint] = []

    var body: some View {
        Canvas { ctx, _ in
            let style = StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
            for stroke in strokes where stroke.count > 1 {
                var p = Path()
                p.addLines(stroke)
                ctx.stroke(p, with: .color(Color(hex: 0xF59E0B).opacity(0.75)), style: style)
            }
            if activeStroke.count > 1 {
                var p = Path()
                p.addLines(activeStroke)
                ctx.stroke(p, with: .color(Color(hex: 0xF59E0B).opacity(0.9)), style: style)
            }
        }
        .allowsHitTesting(isDrawingEnabled)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    guard isDrawingEnabled else { return }
                    activeStroke.append(value.location)
                }
                .onEnded { _ in
                    guard isDrawingEnabled else { return }
                    if activeStroke.count > 1 { strokes.append(activeStroke) }
                    activeStroke.removeAll()
                }
        )
    }
    #endif
}

#if canImport(PencilKit) && os(iOS)
private struct PencilAnnotationRepresentable: UIViewRepresentable {
    let canvasView: PKCanvasView
    let toolPicker: PKToolPicker
    let isDrawingEnabled: Bool
    let storageKey: String

    func makeUIView(context: Context) -> PKCanvasView {
        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.drawingPolicy = .anyInput
        canvasView.delegate = context.coordinator
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let drawing = try? PKDrawing(data: data) {
            canvasView.drawing = drawing
        }
        return canvasView
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {
        uiView.isUserInteractionEnabled = isDrawingEnabled
        toolPicker.setVisible(isDrawingEnabled, forFirstResponder: uiView)
        toolPicker.addObserver(uiView)
        if isDrawingEnabled {
            uiView.becomeFirstResponder()
        } else if uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(storageKey: storageKey)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let storageKey: String
        init(storageKey: String) { self.storageKey = storageKey }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            UserDefaults.standard.set(canvasView.drawing.dataRepresentation(), forKey: storageKey)
        }
    }
}
#endif
