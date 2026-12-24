import Foundation
import MindAnkiCore
import PDFKit
import SwiftUI

// MARK: - 1. Global Knowledge Graph View (全局双向链接知识图谱)

struct KnowledgeGraphSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    struct GraphNode: Identifiable {
        let id: RowID
        let documentID: RowID
        let title: String
        let documentTitle: String
        var position: CGPoint
        var degree: Int
    }

    struct GraphEdge: Identifiable {
        let id = UUID()
        let from: RowID
        let to: RowID
    }

    @State private var nodes: [GraphNode] = []
    @State private var edges: [GraphEdge] = []
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var dragAccum: CGSize = .zero
    @State private var selectedNode: GraphNode?

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.windowBackground.ignoresSafeArea()
                if nodes.isEmpty {
                    ContentUnavailableView(
                        "暂无双向链接星图",
                        systemImage: "network",
                        description: Text("在任意导图节点中输入 [[ 链接到其他导图节点，即可在此自动生成跨文档知识图谱。")
                    )
                } else {
                    GeometryReader { geo in
                        let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                        ZStack {
                            Canvas { ctx, _ in
                                let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
                                for edge in edges {
                                    guard let a = byID[edge.from], let b = byID[edge.to] else { continue }
                                    let pa = screenPoint(a.position, center: center)
                                    let pb = screenPoint(b.position, center: center)
                                    var path = Path()
                                    path.move(to: pa)
                                    path.addLine(to: pb)
                                    ctx.stroke(path, with: .color(Color(hex: 0x6366F1).opacity(0.42)), lineWidth: 1.4)
                                }
                            }

                            ForEach(nodes) { node in
                                let pt = screenPoint(node.position, center: center)
                                let radius = min(28, max(12, 11 + CGFloat(node.degree) * 3.2))
                                VStack(spacing: 3) {
                                    Circle()
                                        .fill(node.degree >= 2 ? Color(hex: 0x4F46E5) : Color(hex: 0x0EA5E9))
                                        .frame(width: radius * 2, height: radius * 2)
                                        .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
                                        .shadow(color: Color(hex: 0x4F46E5).opacity(0.28), radius: 6, y: 2)
                                    Text(String(node.title.prefix(14)))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(.ultraThinMaterial, in: Capsule())
                                }
                                .position(pt)
                                .onTapGesture {
                                    selectedNode = node
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture()
                                .onChanged { val in dragAccum = val.translation }
                                .onEnded { val in
                                    offset.width += val.translation.width
                                    offset.height += val.translation.height
                                    dragAccum = .zero
                                }
                        )
                        .gesture(
                            MagnifyGesture()
                                .onChanged { val in
                                    scale = min(max(scale * (1 + (val.magnification - 1) * 0.12), 0.4), 2.5)
                                }
                        )
                    }
                }

                if let sel = selectedNode {
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sel.title)
                                    .font(.subheadline.weight(.bold))
                                Text("所属导图：\(sel.documentTitle) · 关联度 \(sel.degree)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("跳转定位") {
                                dismiss()
                                app.open(sel.documentID, revealing: sel.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(16)
                    }
                }
            }
            .navigationTitle("全局知识图谱（\(nodes.count) 节点）")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 680, minHeight: 520)
        #endif
        .onAppear { buildGraph() }
    }

    private func screenPoint(_ p: CGPoint, center: CGPoint) -> CGPoint {
        CGPoint(
            x: center.x + (p.x * scale) + offset.width + dragAccum.width,
            y: center.y + (p.y * scale) + offset.height + dragAccum.height
        )
    }

    private func buildGraph() {
        guard let db = app.database else { return }
        var nodeMap: [RowID: GraphNode] = [:]
        var edgeList: [GraphEdge] = []
        var degrees: [RowID: Int] = [:]

        for doc in app.library.documents where !doc.isCardDeck {
            guard let docID = doc.id else { continue }
            let docNodes = (try? db.reader.read { try OutlineRepository.nodes($0, documentID: docID) }) ?? []
            for n in docNodes {
                guard let nid = n.id else { continue }
                let links = InlineRichText.extractWikiLinks(n.content + "\n" + (n.note ?? ""))
                for link in links {
                    guard let tid = link.targetNodeID, tid != nid else { continue }
                    edgeList.append(GraphEdge(from: nid, to: tid))
                    degrees[nid, default: 0] += 1
                    degrees[tid, default: 0] += 1
                    if nodeMap[nid] == nil {
                        nodeMap[nid] = GraphNode(
                            id: nid,
                            documentID: docID,
                            title: InlineRichText.plainDisplayText(n.content),
                            documentTitle: doc.title,
                            position: .zero,
                            degree: 0
                        )
                    }
                    if nodeMap[tid] == nil, let loc = try? app.outline.nodeLocation(nodeID: tid) {
                        nodeMap[tid] = GraphNode(
                            id: tid,
                            documentID: loc.documentID,
                            title: link.title,
                            documentTitle: loc.documentTitle,
                            position: .zero,
                            degree: 0
                        )
                    }
                }
            }
        }

        // Arrange nodes on concentric rings sorted by connectivity degree
        var sorted = nodeMap.values.map { n -> GraphNode in
            var copy = n
            copy.degree = degrees[n.id] ?? 1
            return copy
        }.sorted { $0.degree > $1.degree }

        let count = sorted.count
        for i in 0..<count {
            let ring = i < 6 ? 0 : (i < 18 ? 1 : 2)
            let radius: CGFloat = ring == 0 ? 95 : (ring == 1 ? 185 : 270)
            let ringStart = ring == 0 ? 0 : (ring == 1 ? 6 : 18)
            let ringCount = max(1, ring == 0 ? min(6, count) : (ring == 1 ? min(12, count - 6) : max(1, count - 18)))
            let angle = (CGFloat(i - ringStart) / CGFloat(ringCount)) * (.pi * 2) - (.pi / 2)
            sorted[i].position = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        }

        nodes = sorted
        edges = edgeList
    }
}

// MARK: - 2. PDF Table-of-Contents (Outline) -> Mind Map Importer

enum PDFOutlineMindMapImporter {
    struct Entry {
        let title: String
        let children: [Entry]
    }

    static func importPDF(at url: URL, into outline: OutlineRepository, folderID: RowID?) throws -> Document {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let pdf = PDFDocument(url: url) else {
            throw NSError(domain: "PDFOutlineImporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取该 PDF 文件"])
        }
        let docTitle = url.deletingPathExtension().lastPathComponent
        let doc = try outline.createDocument(title: docTitle.isEmpty ? "PDF 目录导图" : docTitle, folderID: folderID)
        guard let docID = doc.id else { return doc }

        func extract(_ node: PDFOutline, depth: Int) -> [Entry] {
            guard depth < 6 else { return [] }
            var result: [Entry] = []
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let sub = extract(child, depth: depth + 1)
                if !label.isEmpty || !sub.isEmpty {
                    result.append(Entry(title: label.isEmpty ? "章节 \(i + 1)" : label, children: sub))
                }
            }
            return result
        }

        let entries: [Entry]
        if let rootOutline = pdf.outlineRoot {
            entries = extract(rootOutline, depth: 0)
        } else {
            entries = (0..<min(pdf.pageCount, 30)).map { i in
                Entry(title: "第 \(i + 1) 页", children: [])
            }
        }

        func insertEntries(_ list: [Entry], parentID: RowID?) throws {
            for item in list {
                let inserted = try outline.insertNode(documentID: docID, .lastChild(of: parentID), content: item.title)
                if let nid = inserted.id, !item.children.isEmpty {
                    try insertEntries(item.children, parentID: nid)
                }
            }
        }

        try insertEntries(entries, parentID: nil)
        return doc
    }
}

// MARK: - 3. Indented Text / Markdown Clipboard -> Nested Mind Map Nodes

enum ClipboardTreeBuilder {
    struct ParsedLine {
        let indent: Int
        let text: String
    }

    static func parseIndentedLines(_ raw: String) -> [ParsedLine] {
        raw.components(separatedBy: .newlines).compactMap { line -> ParsedLine? in
            var spaces = 0
            for ch in line {
                if ch == " " { spaces += 1 }
                else if ch == "\t" { spaces += 2 }
                else { break }
            }
            var body = line.trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { return nil }
            for prefix in ["- ", "* ", "• ", "+ "] {
                if body.hasPrefix(prefix) {
                    body = String(body.dropFirst(prefix.count))
                    break
                }
            }
            if body.hasPrefix("#") {
                let hashes = body.prefix(while: { $0 == "#" }).count
                let stripped = body.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                if !stripped.isEmpty {
                    return ParsedLine(indent: max(0, (hashes - 1) * 2), text: stripped)
                }
            }
            return ParsedLine(indent: spaces, text: body)
        }
    }

    @discardableResult
    static func insertParsedText(
        _ raw: String,
        into outline: OutlineRepository,
        documentID: RowID,
        parentID: RowID?
    ) throws -> Int {
        let lines = parseIndentedLines(raw)
        guard !lines.isEmpty else { return 0 }
        var stack: [(indent: Int, id: RowID)] = []
        var count = 0
        for line in lines {
            while let last = stack.last, last.indent >= line.indent {
                stack.removeLast()
            }
            let targetParent = stack.last?.id ?? parentID
            let inserted = try outline.insertNode(documentID: documentID, .lastChild(of: targetParent), content: line.text)
            if let nid = inserted.id {
                stack.append((line.indent, nid))
                count += 1
            }
        }
        return count
    }
}

// MARK: - 4. LaTeX Formula & Syntax-Highlighted Code Preview Sheet

struct RichNodeMathCodeSheet: View {
    let title: String
    let rawText: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let formattedMath = MathAndMediaFormatter.formatInlineMath(rawText)
                    if rawText.contains("$") || rawText.contains("\\frac") || rawText.contains("\\int") || rawText.contains("\\sum") {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("公式渲染预览", systemImage: "function")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(formattedMath)
                                .font(.system(size: 20, weight: .medium, design: .serif))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Label("代码 / 源码高亮视图", systemImage: "chevron.left.forwardslash.chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(syntaxHighlightedCode(rawText))
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(16)
            }
            .navigationTitle(title.isEmpty ? "公式与代码预览" : title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 380)
        #endif
    }

    private func syntaxHighlightedCode(_ code: String) -> AttributedString {
        var attr = AttributedString(code)
        let keywords = ["func", "struct", "class", "let", "var", "if", "else", "for", "while", "return", "import", "def", "async", "await", "guard", "enum", "public", "private"]
        for kw in keywords {
            let pattern = "\\b\(kw)\\b"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let ns = code as NSString
                for m in regex.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
                    if let r = Range(m.range, in: code),
                       let lower = AttributedString.Index(r.lowerBound, within: attr),
                       let upper = AttributedString.Index(r.upperBound, within: attr) {
                        attr[lower..<upper].foregroundColor = Color(hex: 0x7C3AED)
                        attr[lower..<upper].font = .system(.callout, design: .monospaced).bold()
                    }
                }
            }
        }
        return attr
    }
}
