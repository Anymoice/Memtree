import CoreGraphics
import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Isolated Inline Title, Full-Height WYSIWYG Note & Table Editors

struct InlineNodeEditorView: View {
    let nodeID: RowID
    let initialText: String
    let initialSeed: String?
    let fontSize: CGFloat
    let isBold: Bool
    let isSemibold: Bool
    let isItalic: Bool
    let textColor: Color
    var isDark: Bool = false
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
        isDark: Bool = false,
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
        self.isDark = isDark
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
            maxHeight: 160,
            lineSpacing: 2,
            isDark: isDark,
            isNoteEditor: false,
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
        .onChange(of: draft) { oldValue, newValue in
            let oldPlain = InlineRichText.plainDisplayText(oldValue)
            let newPlain = InlineRichText.plainDisplayText(newValue)
            if database != nil,
               !didAutoPromptWikiLink,
               newPlain.hasSuffix("[["),
               !oldPlain.hasSuffix("[[") {
                didAutoPromptWikiLink = true
                showWikiLinkPicker = true
            } else if !newPlain.hasSuffix("[[") {
                didAutoPromptWikiLink = false
            }
        }
        .sheet(isPresented: $showWikiLinkPicker) {
            if let database {
                WikiLinkPickerSheet(
                    database: database,
                    excludeNodeID: nodeID > 0 ? nodeID : nil
                ) { candidate in
                    if !ActiveWYSIWYGEditorController.shared.send(
                        .insertWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                    ) {
                        let token = InlineRichText.makeWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                        if draft.hasSuffix("[[") {
                            draft = String(draft.dropLast(2)) + token
                        } else {
                            draft += (draft.isEmpty || draft.hasSuffix(" ") ? "" : " ") + token
                        }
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
        HStack(alignment: .top, spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(effectiveAccent.opacity(isRoot ? 0.88 : (isDark ? 0.90 : 0.85)))
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: 5) {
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

                // Unrestricted height (`maxHeight: nil`) + generous 5pt line spacing so the entire note stays visible while editing.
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
                    maxHeight: nil,
                    lineSpacing: 5.0,
                    isDark: isDark,
                    isNoteEditor: true,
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
                .frame(minWidth: 150, maxWidth: .infinity, minHeight: max(36, fontSize * 2.4), alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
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
                        let rawValue = (rows.indices.contains(r) && rows[r].indices.contains(c)) ? rows[r][c] : ""
                        Group {
                            if isSelectedCell {
                                MindMapNativeTextEditor(
                                    text: cellBinding(row: r, col: c),
                                    placeholder: r == 0 ? "列 \(c + 1)" : "内容",
                                    fontSize: max(10.5, fontSize),
                                    isBold: false,
                                    isSemibold: r == 0,
                                    isItalic: false,
                                    textColor: textColor,
                                    commitsOnReturn: true,
                                    initialSeed: nil,
                                    maxHeight: 68,
                                    lineSpacing: 2,
                                    isDark: isDark,
                                    isNoteEditor: false,
                                    autoFocus: true,
                                    selectsAllOnDoubleTap: false,
                                    onTypedDelta: { _ in },
                                    onCommit: { onLiveChange() },
                                    onCancel: {}
                                )
                            } else {
                                let attr = MindMapAttributedTextCache.shared.attributedString(
                                    for: rawValue.isEmpty ? (r == 0 ? "列 \(c + 1)" : " ") : rawValue,
                                    fontSize: max(10.5, fontSize),
                                    isBold: false,
                                    isSemibold: r == 0,
                                    isItalic: false,
                                    isUnderline: false,
                                    isStrike: false,
                                    baseColor: rawValue.isEmpty ? textColor.opacity(0.4) : textColor,
                                    colorHash: (r == 0 ? 1 : 2) * 31 + (isDark ? 1 : 0),
                                    isDark: isDark
                                )
                                Text(attr)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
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
                        .contentShape(Rectangle())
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
