import CoreGraphics
import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Isolated Inline Title & Inline Note Editors (Zero-Lag, Bounded Height, Paste-Filtered)

struct InlineNodeEditorView: View {
    let nodeID: RowID
    let initialText: String
    let initialSeed: String?
    let fontSize: CGFloat
    let isBold: Bool
    let isSemibold: Bool
    let isItalic: Bool
    let textColor: Color
    var database: AppDatabase? = nil
    let onCommit: (RowID, String, Int) -> Void
    let onCancel: () -> Void
    let onSwitchToNote: () -> Void
    var onDeleteAtStart: (() -> Void)? = nil

    @State private var draft: String
    @State private var typedCount = 0
    @State private var didFinish = false
    @State private var selectionRange: NSRange? = nil
    @State private var showWikiLinkPicker = false
    @State private var didAutoPromptWikiLink = false

    init(
        nodeID: RowID,
        initialText: String,
        initialSeed: String? = nil,
        fontSize: CGFloat,
        isBold: Bool,
        isSemibold: Bool,
        isItalic: Bool,
        textColor: Color,
        database: AppDatabase? = nil,
        onCommit: @escaping (RowID, String, Int) -> Void,
        onCancel: @escaping () -> Void,
        onSwitchToNote: @escaping () -> Void,
        onDeleteAtStart: (() -> Void)? = nil
    ) {
        self.nodeID = nodeID
        self.initialText = initialText
        self.initialSeed = initialSeed
        self.fontSize = fontSize
        self.isBold = isBold
        self.isSemibold = isSemibold
        self.isItalic = isItalic
        self.textColor = textColor
        self.database = database
        self.onCommit = onCommit
        self.onCancel = onCancel
        self.onSwitchToNote = onSwitchToNote
        self.onDeleteAtStart = onDeleteAtStart
        _draft = State(initialValue: initialText)
    }

    var body: some View {
        MindMapNativeTextEditor(
            text: $draft,
            placeholder: "输入主题…",
            fontSize: fontSize,
            isBold: isBold,
            isSemibold: isSemibold,
            isItalic: isItalic,
            textColor: textColor,
            commitsOnReturn: true,
            initialSeed: initialSeed,
            maxHeight: 112,
            onTypedDelta: { typedCount += $0 },
            onCommit: { finishCommit() },
            onCancel: {
                didFinish = true
                onCancel()
            },
            onSwitchToNote: {
                finishCommit()
                onSwitchToNote()
            },
            onDeleteAtStart: onDeleteAtStart,
            onSelectionChange: { range in
                selectionRange = range
            }
        )
        .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .topLeading) {
            if database != nil {
                MindMapInlineRichFormatStrip(
                    draftText: $draft,
                    selectionRange: selectionRange,
                    onOpenWikiLinkPicker: { showWikiLinkPicker = true },
                    onAppliedCloze: {}
                )
                .fixedSize()
                .offset(y: -38)
            }
        }
        .onChange(of: draft) { oldValue, newValue in
            if database != nil,
               !didAutoPromptWikiLink,
               newValue.hasSuffix("[["),
               !oldValue.hasSuffix("[[") {
                didAutoPromptWikiLink = true
                showWikiLinkPicker = true
            } else if !newValue.hasSuffix("[[") {
                didAutoPromptWikiLink = false
            }
        }
        .sheet(isPresented: $showWikiLinkPicker) {
            if let database {
                WikiLinkPickerSheet(
                    database: database,
                    excludeNodeID: nodeID > 0 ? nodeID : nil
                ) { candidate in
                    let token = InlineRichText.makeWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                    if draft.hasSuffix("[[") {
                        draft = String(draft.dropLast(2)) + token
                    } else if let r = selectionRange,
                              r.location >= 0,
                              r.location + r.length <= (draft as NSString).length {
                        draft = (draft as NSString).replacingCharacters(in: r, with: token)
                    } else {
                        draft += (draft.isEmpty || draft.hasSuffix(" ") ? "" : " ") + token
                    }
                }
            }
        }
        .onDisappear {
            if !didFinish {
                didFinish = true
                onCommit(nodeID, draft, typedCount)
            }
        }
    }

    private func finishCommit() {
        guard !didFinish else { return }
        didFinish = true
        onCommit(nodeID, draft, typedCount)
    }
}

struct InlineNoteEditorView: View {
    let nodeID: RowID
    @Binding var draft: String
    @Binding var selectionRange: NSRange?
    let fontSize: CGFloat
    let maxEditorHeight: CGFloat
    let isRoot: Bool
    let isDark: Bool
    let accentColor: Color
    let textColor: Color
    let onCommit: (RowID, String, Int) -> Void
    let onCancel: () -> Void
    let onSwitchToTitle: () -> Void

    @State private var typedCount = 0
    @State private var didFinish = false

    var body: some View {
        let effectiveAccent = isRoot ? Color.white : accentColor
        let cappedMaxH = max(44, min(maxEditorHeight, 138))
        HStack(alignment: .top, spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(effectiveAccent.opacity(isRoot ? 0.88 : (isDark ? 0.90 : 0.85)))
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("备注")
                        .font(.system(size: max(10, fontSize * 0.85), weight: .bold))
                        .foregroundStyle(effectiveAccent.opacity(isRoot ? 0.92 : 0.95))
                    Spacer(minLength: 4)
                    if !draft.isEmpty {
                        Button {
                            draft = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: max(11, fontSize * 0.95)))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("清空备注")
                    }
                    Button {
                        finishCommit()
                    } label: {
                        Text("完成")
                            .font(.system(size: max(10, fontSize * 0.85), weight: .bold))
                            .foregroundStyle((isRoot || isDark) ? Color.black.opacity(0.88) : Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule().fill((isRoot || isDark) ? Color.white.opacity(0.90) : Color.black.opacity(0.82))
                            )
                    }
                    .buttonStyle(.plain)
                }

                MindMapNativeTextEditor(
                    text: $draft,
                    placeholder: "直接在此输入备注…",
                    fontSize: fontSize,
                    isBold: false,
                    isSemibold: false,
                    isItalic: false,
                    textColor: textColor,
                    commitsOnReturn: false,
                    initialSeed: nil,
                    maxHeight: cappedMaxH,
                    onTypedDelta: { typedCount += $0 },
                    onCommit: { finishCommit() },
                    onCancel: {
                        didFinish = true
                        onCancel()
                    },
                    onSwitchToNote: {
                        finishCommit()
                        onSwitchToTitle()
                    },
                    onSelectionChange: { selectionRange = $0 }
                )
                .frame(minWidth: 140, maxWidth: .infinity, minHeight: max(30, min(cappedMaxH, fontSize * 2.2)), maxHeight: cappedMaxH, alignment: .topLeading)
                .clipped()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isRoot ? Color.white.opacity(0.20) : accentColor.opacity(isDark ? 0.24 : 0.145))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(effectiveAccent.opacity(isRoot ? 0.45 : 0.48), lineWidth: 1)
        )
        .clipped()
        .onDisappear {
            if !didFinish {
                didFinish = true
                onCommit(nodeID, draft, typedCount)
            }
        }
    }

    private func finishCommit() {
        guard !didFinish else { return }
        didFinish = true
        onCommit(nodeID, draft, typedCount)
    }
}

struct InlineNodeTableEditorView: View {
    @Binding var rows: [[String]]
    @Binding var activeCell: (row: Int, col: Int)
    let fontSize: CGFloat
    let isDark: Bool
    let accentColor: Color
    let textColor: Color
    let onLiveChange: () -> Void

    private var colCount: Int {
        max(1, rows.map(\.count).max() ?? 2)
    }

    var body: some View {
        let gridStroke = isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.16)
        let headerBg = accentColor.opacity(isDark ? 0.24 : 0.14)
        VStack(spacing: 0) {
            ForEach(0..<rows.count, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { c in
                        let isSelectedCell = (activeCell.row == r && activeCell.col == c)
                        TextField(
                            r == 0 ? "列 \(c + 1)" : "内容",
                            text: cellBinding(row: r, col: c),
                            onEditingChanged: { editing in
                                if editing { activeCell = (r, c) }
                            }
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: max(10.5, fontSize), weight: r == 0 ? .semibold : .regular))
                        .foregroundStyle(textColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .frame(minWidth: 56, maxWidth: .infinity, alignment: .leading)
                        .background(
                            r == 0
                                ? headerBg
                                : (isSelectedCell ? accentColor.opacity(isDark ? 0.16 : 0.09) : Color.clear)
                        )
                        .overlay(
                            Rectangle()
                                .strokeBorder(
                                    isSelectedCell ? MindMapCanvas.selectionSkyBlue : gridStroke,
                                    lineWidth: isSelectedCell ? 1.5 : 0.6
                                )
                        )
                        .onTapGesture {
                            activeCell = (r, c)
                        }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(gridStroke, lineWidth: 0.9)
        )
    }

    private func cellBinding(row: Int, col: Int) -> Binding<String> {
        Binding(
            get: {
                guard rows.indices.contains(row), rows[row].indices.contains(col) else { return "" }
                return rows[row][col]
            },
            set: { newVal in
                guard rows.indices.contains(row) else { return }
                while rows[row].count <= col { rows[row].append("") }
                rows[row][col] = newVal
                activeCell = (row, col)
                onLiveChange()
            }
        )
    }
}

// MARK: - Connectors & Trunk Stem Geometry

