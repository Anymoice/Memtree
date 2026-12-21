import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Sheet for importing XMind / OPML / FreeMind / Markdown files OR intelligently
/// parsing AI-generated content (Markdown headings/bullets, numbered outlines,
/// ASCII `├── / └──` trees, Mermaid `mindmap`) into a new map or existing branch.
struct MindMapImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var titleOverride = ""
    @State private var rawText = ""
    @State private var appendToCurrentDocument = false

    private var canAppendToCurrent: Bool {
        app.transfer.targetDocumentID != nil
    }

    private var parsed: ParsedMindMap? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
           let jsonMap = MindMapImporter.parseJSONTree(Data(trimmed.utf8), fallbackTitle: titleOverride.isEmpty ? "AI 思维导图" : titleOverride) {
            return jsonMap
        }
        if trimmed.hasPrefix("<"),
           let xmlMap = MindMapImporter.parseOPML(trimmed, fallbackTitle: titleOverride) ?? MindMapImporter.parseFreeMind(trimmed, fallbackTitle: titleOverride) {
            return xmlMap
        }
        let map = MindMapImporter.parseAIStructure(rawText, suggestedTitle: titleOverride.isEmpty ? nil : titleOverride)
        return map.topics.isEmpty ? nil : map
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        let folder = app.transfer.importFolderID
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            app.transfer.pickMindMapFiles(intoFolder: folder)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.badge.arrow.up")
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("从文件导入思维导图…")
                                    .font(.body.weight(.semibold))
                                Text("支持 XMind (.xmind)、MindNode/通用大纲 (.opml)、FreeMind (.mm)、Markdown (.md)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("导入导图文件")
                }

                Section {
                    if canAppendToCurrent {
                        Picker("导入方式", selection: $appendToCurrentDocument) {
                            Text("创建新思维导图").tag(false)
                            Text(app.transfer.targetParentNodeID != nil ? "追加到当前选中节点下" : "追加到当前导图根节点").tag(true)
                        }
                    }

                    if !appendToCurrentDocument {
                        TextField("导图标题（留空则从内容自动提取）", text: $titleOverride)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("粘贴 AI 生成内容或大纲结构")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                pasteFromClipboard()
                            } label: {
                                Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        TextEditor(text: $rawText)
                            .font(.callout.monospaced())
                            .frame(minHeight: 170)
                            .overlay(alignment: .topLeading) {
                                if rawText.isEmpty {
                                    Text("""
                                    支持直接粘贴 ChatGPT / DeepSeek / Claude 等 AI 输出：
                                    • Markdown 标题（# / ## / ###）与缩进列表（- / 1.1）
                                    • 树形结构图（├── / └──）
                                    • Mermaid mindmap 代码块
                                    • `> 备注` 会自动识别为对应节点的备注
                                    """)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                                }
                            }
                    }
                } header: {
                    Text("AI 结构识别与文本建图")
                }

                if let parsed {
                    Section("结构实时预览") {
                        LabeledContent("识别标题", value: parsed.title)
                        LabeledContent("节点规模", value: "共 \(parsed.totalNodes) 个节点 · \(parsed.maxDepth) 层深度")
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(parsed.topics.prefix(6).enumerated()), id: \.offset) { _, topic in
                                HStack(spacing: 6) {
                                    Image(systemName: "point.3.connected.trianglepath.dotted")
                                        .font(.caption2)
                                        .foregroundStyle(Color.accentColor)
                                    Text(topic.title)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    if !topic.children.isEmpty {
                                        Text("(\(topic.totalNodes - 1) 子项)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if parsed.topics.count > 6 {
                                Text("…其余 \(parsed.topics.count - 6) 个一级分支")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("导入思维导图")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appendToCurrentDocument ? "插入分支" : "生成导图") {
                        commitTextImport()
                    }
                    .disabled(parsed == nil)
                }
            }
            .onAppear {
                appendToCurrentDocument = canAppendToCurrent && app.transfer.targetParentNodeID != nil
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 540)
        #endif
    }

    private func pasteFromClipboard() {
        #if os(macOS)
        if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
            rawText = str
        }
        #else
        if let str = UIPasteboard.general.string, !str.isEmpty {
            rawText = str
        }
        #endif
    }

    private func commitTextImport() {
        guard let map = parsed, let db = app.database else { return }
        let importer = MindMapImporter(database: db)
        do {
            if appendToCurrentDocument, let docID = app.transfer.targetDocumentID {
                let count = try importer.insertIntoDocument(
                    map,
                    documentID: docID,
                    under: app.transfer.targetParentNodeID,
                    includeRootAsTopic: !titleOverride.trimmingCharacters(in: .whitespaces).isEmpty
                )
                dismiss()
                app.info("已智能识别并插入 \(count) 个导图节点")
            } else {
                let docs = try importer.importDocuments(
                    [map],
                    into: app.transfer.importFolderID,
                    dailyNewLimit: app.preferences.defaultDailyNewLimit,
                    mapStructure: app.preferences.defaultMapStructure,
                    mapTheme: app.preferences.defaultMapTheme,
                    mapEdge: app.preferences.defaultMapEdge
                )
                dismiss()
                if let first = docs.first?.id {
                    app.open(first)
                }
                app.info("已生成思维导图「\(map.title)」（\(map.totalNodes) 个节点）")
            }
        } catch {
            app.show(error)
        }
    }
}
