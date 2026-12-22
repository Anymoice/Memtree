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
                                .foregroundStyle(.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("从文件导入思维导图…")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("原生支持 XMind (.xmind)、通用大纲 (.opml)、FreeMind (.mm)、Markdown (.md)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("多格式导图文件导入")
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
                                    .font(.caption.weight(.semibold))
                            }
                            .nativeGlassButton()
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
                                        .foregroundStyle(.primary)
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
            .tint(.primary)
            .navigationTitle("导入思维导图")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(.primary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appendToCurrentDocument ? "插入分支" : "生成导图") {
                        commitTextImport()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(parsed == nil ? .secondary : .primary)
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

// MARK: - Contextual Anki .apkg Import & Export Prompt Sheets

/// Presented when the user triggers "导入 Anki 牌组": surfaces `.apkg` compatibility tips
/// and scheduling/subdeck/duplicate options right at import time instead of cluttering Settings.
struct ApkgImportPromptSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var transfer = app.transfer
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "square.and.arrow.down.on.square")
                            .font(.title3)
                            .foregroundStyle(.primary)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("原生兼容 Anki 全部版本牌组")
                                .font(.subheadline.weight(.semibold))
                            Text("支持 Anki 2.0 / 2.1 / 2.1.50+（含 zstd 压缩）标准 .apkg 与 .colpkg 文件，自动将多级牌组还原为思维导图节点树、问答卡、挖空卡与本地媒体。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("导入选项") {
                    Toggle(isOn: $transfer.importOptions.resetScheduling) {
                        SettingsRowLabel(title: "重置原有学习进度为新卡", systemImage: "arrow.counterclockwise")
                    }
                    Toggle(isOn: $transfer.importOptions.groupSubdecksAsChapters) {
                        SettingsRowLabel(title: "子牌组转为导图内章节", systemImage: "list.bullet.indent")
                    }
                    Picker(selection: $transfer.importOptions.duplicatePolicy) {
                        Text("更新已有节点").tag(ApkgImportOptions.DuplicatePolicy.update)
                        Text("跳过").tag(ApkgImportOptions.DuplicatePolicy.skip)
                    } label: {
                        SettingsRowLabel(title: "重复笔记处理", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .tint(Theme.monoToggleTint(colorScheme))

                Section {
                    Button {
                        transfer.proceedToPickImportFile()
                    } label: {
                        Label("选择 .apkg 牌组文件…", systemImage: "folder")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .nativeGlassButton(prominent: true)
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("导入 Anki 牌组")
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
        .frame(width: 480, height: 420)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}

/// Presented when the user triggers "导出 Anki 牌组…" or full-library local backup:
/// surfaces Anki interop & backup tips alongside scheduling/media inclusion options.
struct ApkgExportPromptSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var transfer = app.transfer
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "externaldrive.badge.checkmark")
                            .font(.title3)
                            .foregroundStyle(.primary)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("准备导出：\(transfer.pendingExportSummaryTitle)")
                                .font(.subheadline.weight(.semibold))
                            Text("打包为标准 Anki 2.1 `.apkg` 格式，可在官方 Anki 桌面端与移动端直接打开刷卡（自动附带知识树面包屑路径）；全库导出亦可作为完整离线本地备份。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("导出选项") {
                    Toggle(isOn: $transfer.exportOptions.includeScheduling) {
                        SettingsRowLabel(title: "包含复习排期与分类旗标", systemImage: "calendar.badge.clock")
                    }
                    Toggle(isOn: $transfer.exportOptions.includeMedia) {
                        SettingsRowLabel(title: "包含本地媒体文件", systemImage: "photo.on.rectangle")
                    }
                }
                .tint(Theme.monoToggleTint(colorScheme))

                Section {
                    Button {
                        transfer.executePendingExport()
                    } label: {
                        Label("导出 .apkg 文件…", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .nativeGlassButton(prominent: true)
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("导出 Anki 牌组")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(.primary)
                }
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 390)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}
