import MindAnkiCore
import SwiftUI

/// Extracts and updates an optional `【助记】` section stored cleanly inside a node's `note`.
enum MnemonicCodec {
    private static let marker = "【助记】"

    static func extract(from note: String?) -> String {
        guard let note, let range = note.range(of: marker) else { return "" }
        return String(note[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func bodyWithoutMnemonic(from note: String?) -> String? {
        guard let note else { return nil }
        guard let range = note.range(of: marker) else {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let prefix = String(note[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? nil : prefix
    }

    static func updating(note: String?, mnemonic: String) -> String {
        let base = bodyWithoutMnemonic(from: note) ?? ""
        let trimmed = mnemonic.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return base
        }
        if base.isEmpty {
            return "\(marker)\n\(trimmed)"
        }
        return "\(base)\n\n\(marker)\n\(trimmed)"
    }
}

/// Focused sheet to add or edit a card's personal mnemonic ("助记").
struct ReviewMnemonicSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    let onSave: (String) -> Void

    init(initialText: String, onSave: @escaping (String) -> Void) {
        _draft = State(initialValue: initialText)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        "",
                        text: $draft,
                        prompt: Text("输入记忆口诀、联想画面、谐音或易错提示…")
                            .foregroundStyle(Color.secondary.opacity(0.45)),
                        axis: .vertical
                    )
                    .lineLimit(4...12)
                } header: {
                    Label("记忆助记", systemImage: "lightbulb.fill")
                } footer: {
                    Text("保存后会在背诵卡片时展示在卡片下方，帮助你快速提取记忆。")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("卡片助记")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
    }
}

/// Comprehensive review customization sheet launched from the bottom toolbar's "更多 → 复习与外观设置".
struct ReviewSettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var prefs = app.preferences

        NavigationStack {
            Form {
                // 1. 文字样式
                Section("文字样式") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("文字大小")
                            Spacer()
                            Text("\(Int(round(prefs.reviewFontScale * 100)))%")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $prefs.reviewFontScale, in: 0.80...1.45, step: 0.05)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("卡片背景色")
                            .font(.subheadline)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(ReviewCardBgPreset.allCases) { preset in
                                    let selected = prefs.reviewCardBgPreset == preset
                                    Button {
                                        prefs.reviewCardBgPreset = preset
                                    } label: {
                                        VStack(spacing: 5) {
                                            Circle()
                                                .fill(preset.swatchColor)
                                                .frame(width: 30, height: 30)
                                                .overlay(
                                                    Circle()
                                                        .strokeBorder(
                                                            selected ? Color.primary : Color.primary.opacity(0.16),
                                                            lineWidth: selected ? 2.2 : 0.8
                                                        )
                                                )
                                            Text(preset.title)
                                                .font(.caption2.weight(selected ? .bold : .regular))
                                                .foregroundStyle(selected ? .primary : .secondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Picker("文字对齐方式", selection: $prefs.reviewTextAlignment) {
                        ForEach(ReviewTextAlignment.allCases) { align in
                            Text(align.title).tag(align)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // 2. 自定义工具栏
                Section {
                    ForEach(Array(prefs.reviewToolbarOrder.enumerated()), id: \.element) { idx, item in
                        HStack(spacing: 10) {
                            Image(systemName: item.systemImage)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 22)

                            Text(item.title)
                                .font(.subheadline)

                            Spacer()

                            HStack(spacing: 4) {
                                Button {
                                    moveTool(from: idx, by: -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(idx == 0)

                                Button {
                                    moveTool(from: idx, by: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(idx == prefs.reviewToolbarOrder.count - 1)
                            }

                            if item == .more {
                                Text("固定")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 44, alignment: .trailing)
                            } else {
                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { !prefs.reviewHiddenTools.contains(item) },
                                        set: { shown in
                                            if shown {
                                                prefs.reviewHiddenTools.remove(item)
                                            } else {
                                                prefs.reviewHiddenTools.insert(item)
                                            }
                                        }
                                    )
                                )
                                .labelsHidden()
                            }
                        }
                    }

                    Button("恢复默认工具栏排序") {
                        prefs.resetReviewToolbar()
                    }
                    .font(.subheadline)
                } header: {
                    Text("自定义底部工具栏")
                } footer: {
                    Text("控制卡片下方工具栏各按钮的显示与排列顺序，「更多」入口固定保留。")
                }

                // 3. 按钮样式
                Section("评分按钮颜色") {
                    gradeColorRow(title: "困难按钮", selection: $prefs.reviewHardColor)
                    gradeColorRow(title: "一般按钮", selection: $prefs.reviewNormalColor)
                    gradeColorRow(title: "简单按钮", selection: $prefs.reviewEasyColor)

                    Button("恢复默认按钮配色") {
                        prefs.resetReviewGradeColors()
                    }
                    .font(.subheadline)
                }

                // 4. 音频与朗读
                Section("音频与朗读") {
                    Toggle("卡片自带音频自动播放", isOn: $prefs.autoPlayCardAudio)
                    Toggle("翻面后自动语音朗读", isOn: $prefs.autoSpeakOnReveal)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("朗读语速")
                            Spacer()
                            Text(String(format: "%.2fx", prefs.reviewSpeechRate * 2.0))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $prefs.reviewSpeechRate, in: 0.35...0.65, step: 0.05)
                    }
                }

                // 5. 其他复习设置
                Section {
                    Toggle("自动延后同节点兄弟卡（防串联提示）", isOn: $prefs.burySiblingCards)
                    Toggle("多子节点卡默认开启列表顺序遮罩", isOn: $prefs.listOverlapMode)
                    Toggle("显示下次复习间隔", isOn: $prefs.showIntervalPreview)
                    Toggle("允许滑动卡片评分", isOn: $prefs.enableSwipeToGrade)
                    Toggle("多分支卡片逐条揭晓", isOn: $prefs.progressiveBranchReveal)
                    Toggle("显示顶部路径面包屑", isOn: $prefs.showCardBreadcrumb)
                    Toggle("切换卡片时自动收起画板", isOn: $prefs.autoCloseScratchpadOnNextCard)
                    Toggle("「困难」触发重新学习", isOn: $prefs.hardTriggersRelearn)
                } header: {
                    Text("其他复习设置")
                } footer: {
                    Text("开启「兄弟卡延后」后，同一节点的多个填空卡今天只练一张，其余自动延至明天，避免互相提示；「列表顺序遮罩」会在背诵长条列要点时保留上一条作线索、遮住当前条。")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("卡片与复习设置")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 560)
        #endif
    }

    private func gradeColorRow(title: String, selection: Binding<ReviewGradeColorOption>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                    .font(.subheadline)
                Spacer()
                Text(selection.wrappedValue.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ReviewGradeColorOption.allCases) { opt in
                        let active = selection.wrappedValue == opt
                        Button {
                            selection.wrappedValue = opt
                        } label: {
                            Circle()
                                .fill(opt.color)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    if active {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func moveTool(from index: Int, by delta: Int) {
        var order = app.preferences.reviewToolbarOrder
        let target = index + delta
        guard order.indices.contains(index), order.indices.contains(target) else { return }
        order.swapAt(index, target)
        app.preferences.reviewToolbarOrder = order
    }
}
