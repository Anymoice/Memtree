import MindAnkiCore
import SwiftUI

enum MindMapVisualExportFormat: String, CaseIterable, Identifiable {
    case png
    case pdf

    var id: String { rawValue }
    var title: String {
        switch self {
        case .png: "高清 PNG 图片"
        case .pdf: "矢量 PDF 文档"
        }
    }
}

enum MindMapVisualExportScope: String, CaseIterable, Identifiable {
    case fullMap
    case selectedBranch

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fullMap: "整张思维导图"
        case .selectedBranch: "仅当前选中分支"
        }
    }
}

struct MindMapVisualExportConfig: Sendable {
    var format: MindMapVisualExportFormat
    var scope: MindMapVisualExportScope
    var transparentBackground: Bool
    var scale: CGFloat
}

/// Interactive options sheet for exporting high-DPI PNG (solid or transparent) or vector PDF
/// of either the entire mind map or only the currently selected branch subtree.
struct MindMapVisualExportSheet: View {
    let initialFormat: MindMapVisualExportFormat
    let selectedBranchTitle: String?
    let onConfirm: (MindMapVisualExportConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var format: MindMapVisualExportFormat
    @State private var scope: MindMapVisualExportScope = .fullMap
    @State private var transparentBackground = false
    @State private var scaleChoice: Int = 2

    init(
        initialFormat: MindMapVisualExportFormat,
        selectedBranchTitle: String?,
        onConfirm: @escaping (MindMapVisualExportConfig) -> Void
    ) {
        self.initialFormat = initialFormat
        self.selectedBranchTitle = selectedBranchTitle
        self.onConfirm = onConfirm
        _format = State(initialValue: initialFormat)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("导出格式") {
                    Picker("格式", selection: $format) {
                        ForEach(MindMapVisualExportFormat.allCases) { f in
                            Text(f.title).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("导出范围") {
                    Picker("范围", selection: $scope) {
                        Text(MindMapVisualExportScope.fullMap.title).tag(MindMapVisualExportScope.fullMap)
                        if let title = selectedBranchTitle, !title.isEmpty {
                            Text("仅当前分支（\(String(title.prefix(16)))）").tag(MindMapVisualExportScope.selectedBranch)
                        }
                    }
                    if selectedBranchTitle == nil {
                        Text("提示：先在画布上选中任意分支节点，即可单独导出该分支。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if format == .png {
                    Section("画质与背景") {
                        Picker("分辨率倍率", selection: $scaleChoice) {
                            Text("2x 高清 Retina").tag(2)
                            Text("3x 超清印刷级").tag(3)
                        }
                        .pickerStyle(.segmented)

                        Toggle("透明背景（适合插入 PPT / 论文）", isOn: $transparentBackground)
                    }
                } else {
                    Section("矢量特性") {
                        Text("PDF 导出采用矢量图形绘制，任意放大均保持清晰锐利，适合打印与平板批注。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("导出思维导图")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始导出") {
                        let cfg = MindMapVisualExportConfig(
                            format: format,
                            scope: selectedBranchTitle == nil ? .fullMap : scope,
                            transparentBackground: format == .png ? transparentBackground : false,
                            scale: CGFloat(scaleChoice)
                        )
                        dismiss()
                        onConfirm(cfg)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 340)
        #endif
    }
}
