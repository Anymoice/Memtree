import MindAnkiCore
import SwiftUI

/// Apple-native focused flashcard review screen with 3-tier options ("困难", "一般", "简单"),
/// quick star ("收藏"), category flags ("分类旗标"), and permanent familiar ("熟悉 · 不再安排复习").
struct ReviewSessionView: View {
    @Bindable var session: ReviewSession
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editContent = ""
    @State private var editNote = ""
    @State private var prevEditContent = ""
    @State private var prevEditNote = ""
    @State private var editTypedChars = 0

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if session.finished {
                finishedView
            } else if let projection = session.projection {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        breadcrumbRow(projection)
                        CardFace(projection: projection, revealed: session.revealed)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                if session.showContext {
                    contextDrawer
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                bottomBar
            }
        }
        .background(Theme.groupedBackground)
        .animation(.spring(duration: 0.28), value: session.revealed)
        .animation(.spring(duration: 0.28), value: session.showContext)
        .sensoryFeedback(trigger: session.gradeTick) { _, _ in
            app.preferences.enableHaptics ? session.lastGrade?.sensoryFeedback : nil
        }
        .sheet(isPresented: $session.isEditing) { editSheet }
        #if os(macOS)
        .frame(minWidth: 660, minHeight: 560)
        #endif
    }

    // MARK: Top Bar

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .nativeGlassButton()
                .buttonBorderShape(.circle)
                .keyboardShortcut(.cancelAction)
                .help("结束复习 (Esc)")

                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(min(session.position + 1, max(session.total, 1))) / \(session.total)" + (session.updatesSchedule ? "" : " · 专项模式"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                if let card = session.card, !session.finished {
                    // 1. 收藏 (Star)
                    Button {
                        session.toggleStar()
                    } label: {
                        Image(systemName: card.isStarred ? "star.fill" : "star")
                            .foregroundStyle(card.isStarred ? .yellow : .primary)
                            .font(.body.weight(.medium))
                    }
                    .keyboardShortcut("s", modifiers: [])
                    .help(card.isStarred ? "取消收藏 (S)" : "收藏卡片 (S)")

                    // 2. 分类旗标 (Multi-color Category Flag)
                    Menu {
                        FlagPickerMenuContent(selected: card.flag) { flag in
                            session.setFlag(flag)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: card.flag == .none ? "flag" : "flag.fill")
                                .foregroundStyle(card.flag == .none ? .primary : card.flag.color)
                            if card.flag != .none {
                                Text(app.preferences.flagName(card.flag))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(card.flag.color)
                            }
                        }
                        .padding(.horizontal, card.flag == .none ? 4 : 9)
                        .padding(.vertical, 4)
                        .background {
                            if card.flag != .none {
                                Capsule().fill(card.flag.color.opacity(0.15))
                            }
                        }
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("设置多色分类旗标")

                    // 3. 熟悉（不需要再后续安排复习）
                    Button {
                        session.markCurrentFamiliar()
                    } label: {
                        Label("熟悉", systemImage: "checkmark.seal")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(.green)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("f", modifiers: [])
                    .help("标记为已熟悉，后续不再安排复习 (F)")
                }

                Button { session.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .foregroundStyle(.primary)
                }
                .disabled(!session.canUndo)
                .keyboardShortcut("z", modifiers: .command)
                .help("撤销上一步 (⌘Z)")

                if !session.finished {
                    Menu {
                        Button { session.showContext.toggle() } label: {
                            Label(session.showContext ? "隐藏导图脉络" : "导图脉络定位", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        Button { beginEdit() } label: {
                            Label("编辑节点内容", systemImage: "pencil")
                        }
                        if let card = session.card {
                            Button {
                                app.open(card.documentID, revealing: card.nodeID)
                                close()
                            } label: {
                                Label("在思维导图中打开", systemImage: "arrow.up.forward.app")
                            }
                        }
                        Divider()
                        Button { session.skip() } label: {
                            Label("跳过此卡", systemImage: "forward")
                        }
                        Button { session.suspendCurrent() } label: {
                            Label("暂停此卡", systemImage: "pause.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.primary)
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .buttonStyle(.borderless)
            .tint(.primary)

            ProgressView(value: session.progress)
                .progressViewStyle(.linear)
                .tint(.primary)
                .animation(.easeInOut, value: session.progress)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(.bar)
    }

    private func breadcrumbRow(_ p: CardProjection) -> some View {
        let path = [session.documentTitle] + p.breadcrumb
        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(path.enumerated()), id: \.offset) { i, item in
                        if i > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        Text(item.isEmpty ? "未命名" : item)
                            .font(.caption.weight(i == path.count - 1 ? .semibold : .regular))
                            .foregroundStyle(i == path.count - 1 ? .primary : .secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            if let card = session.card {
                Pill(text: card.cardType.label, tint: card.cardType == .cloze ? Theme.clozeOrange : .primary)
            }
        }
    }

    // MARK: Bottom Bar (3-Option Grading: 困难 / 一般 / 简单)

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 10) {
            if session.revealed {
                HStack(spacing: 12) {
                    Button { session.showContext.toggle() } label: {
                        Label("导图定位", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .keyboardShortcut("m", modifiers: [])
                    .help("查看局部思维导图脉络 (M)")

                    Button { beginEdit() } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .keyboardShortcut("e", modifiers: [])
                    .help("原地修改节点内容 (E)")

                    Spacer()
                }
                .buttonStyle(.borderless)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)

                // Exact 3 grading tabs/buttons: 困难 · 一般 · 简单
                HStack(spacing: 12) {
                    ForEach(Array(CardGrade.allCases.enumerated()), id: \.element) { index, grade in
                        GradeOptionButton(
                            grade: grade,
                            interval: app.preferences.showIntervalPreview && session.updatesSchedule ? session.intervalLabel(grade) : nil
                        ) {
                            session.grade(grade)
                        }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                    }
                }
                // Space = 一般 (normal) once answer is revealed
                Button("") { session.grade(.normal) }
                    .keyboardShortcut(.space, modifiers: [])
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            } else {
                Button { session.reveal() } label: {
                    Text("显示答案")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .nativeGlassButton(prominent: true)
                .controlSize(.large)
                .keyboardShortcut(.space, modifiers: [])
                .help("显示答案 (Space)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    // MARK: Context Drawer

    private var contextDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("思维导图脉络", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button { session.showContext = false } label: {
                    Image(systemName: "chevron.down.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if let tree = session.tree, let card = session.card {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        MindMapCanvas(
                            tree: tree,
                            root: session.contextRoot,
                            rootTitle: session.contextRoot.flatMap { tree[$0].map { ClozeRenderer.plainText($0.content) } } ?? session.documentTitle,
                            selected: card.nodeID,
                            highlight: session.lineage,
                            zoomScale: 0.82
                        )
                    }
                    .onAppear { proxy.scrollTo("n\(card.nodeID)", anchor: .center) }
                }
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
    }

    // MARK: Finished

    private var finishedView: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 60))
                .foregroundStyle(.green)
            Text("本轮卡片学习完成")
                .font(.title2.weight(.semibold))
            HStack(spacing: 28) {
                stat("已学习", "\(session.reviewedCount)")
                stat("困难", "\(session.hardCount)")
                if session.familiarMarkedCount > 0 {
                    stat("标为熟悉", "\(session.familiarMarkedCount)")
                }
            }
            Button {
                close()
            } label: {
                Text("完成")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 3)
            }
            .nativeGlassButton(prominent: true)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title.weight(.semibold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Edit Sheet

    private func beginEdit() {
        guard let node = session.currentNode else { return }
        editContent = node.content
        editNote = node.note ?? ""
        prevEditContent = editContent
        prevEditNote = editNote
        editTypedChars = 0
        session.isEditing = true
    }

    private var editSheet: some View {
        NavigationStack {
            Form {
                Section("节点正文（支持 {{c1::挖空}} 与 #标签）") {
                    TextField("内容", text: $editContent, axis: .vertical)
                        .lineLimit(2...8)
                        .onChange(of: editContent) { _, newValue in
                            editTypedChars += EditCharacterCounter.typedDelta(from: prevEditContent, to: newValue)
                            prevEditContent = newValue
                        }
                }
                Section("节点备注（在导图及卡片中与正文区分显示）") {
                    TextField("备注", text: $editNote, axis: .vertical)
                        .lineLimit(2...10)
                        .onChange(of: editNote) { _, newValue in
                            editTypedChars += EditCharacterCounter.typedDelta(from: prevEditNote, to: newValue)
                            prevEditNote = newValue
                        }
                }
                Section {
                    Text("修改会直接同步回思维导图节点。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑节点")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { session.isEditing = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        session.saveEdit(content: editContent, note: editNote, typedCount: editTypedChars)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 360)
        #endif
    }

    private func close() {
        app.session = nil
        dismiss()
    }
}

/// Shared menu items for picking one of the 7 coloured category flags (or clearing).
/// Uses non-template `flag.swatchImage` so UIMenu / NSMenu displays real vivid colours.
struct FlagPickerMenuContent: View {
    @Environment(AppModel.self) private var app
    let selected: CardFlag
    let onSelect: (CardFlag) -> Void

    var body: some View {
        Button {
            onSelect(.none)
        } label: {
            if selected == .none {
                Label("无旗标", systemImage: "checkmark")
            } else {
                Label("清除旗标", systemImage: "flag.slash")
            }
        }
        Divider()
        ForEach(CardFlag.palette, id: \.self) { flag in
            Button {
                onSelect(flag)
            } label: {
                let title = "\(app.preferences.flagName(flag))（\(flag.colorName)）"
                Label {
                    Text(selected == flag ? "✓ \(title)" : title)
                } icon: {
                    flag.swatchImage
                }
            }
        }
    }
}

/// Question / answer rendering for Q&A, Branch, and Cloze cards, visually
/// separating primary topic body text (`正文`) from supplementary notes (`备注`).
struct CardFace: View {
    let projection: CardProjection
    let revealed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("正文")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                front
            }
            if revealed {
                Divider()
                back.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
        .textSelection(.enabled)
    }

    @ViewBuilder
    private var front: some View {
        switch projection.cardType {
        case .cloze:
            ClozeText(
                source: projection.source,
                activeIndex: projection.clozeIndex,
                side: revealed ? .back : .front,
                font: .title3
            )
            .lineSpacing(6)
        case .qaNote, .qaChildren:
            RichLine(text: ClozeRenderer.plainText(projection.source), font: .title3.weight(.semibold))
                .lineSpacing(5)
        }
    }

    @ViewBuilder
    private var back: some View {
        switch projection.cardType {
        case .cloze:
            if let note = projection.note, !note.isEmpty {
                NoteCalloutBox(note: note)
            } else {
                Text("已揭晓挖空答案")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .qaNote:
            if let note = projection.note, !note.isEmpty {
                NoteCalloutBox(note: note)
            } else {
                Text("（备注为空——按 E 编辑补充备注答案）")
                    .foregroundStyle(.secondary)
            }
        case .qaChildren:
            VStack(alignment: .leading, spacing: 10) {
                if let note = projection.note, !note.isEmpty {
                    NoteCalloutBox(note: note)
                }
                if !projection.branch.isEmpty {
                    Text("下属分支")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, projection.note == nil ? 0 : 2)
                }
                ForEach(Array(projection.branch.enumerated()), id: \.offset) { _, item in
                    BranchLine(item: item)
                }
                if projection.branchTruncated {
                    Text("…（分支过长，仅显示前 \(CardProjection.maxBranchItems) 行）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if projection.branch.isEmpty && (projection.note ?? "").isEmpty {
                    Text("（该分支下还没有内容）")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// One line of a branch card's answer, indented by depth with a guide rail and distinct note callout.
struct BranchLine: View {
    let item: BranchItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(0..<item.depth, id: \.self) { _ in
                Rectangle()
                    .fill(Color.secondary.opacity(0.18))
                    .frame(width: 1.5)
                    .padding(.trailing, 16)
                    .frame(maxHeight: .infinity)
                    .alignmentGuide(.firstTextBaseline) { $0.height * 0.75 }
            }
            Group {
                if item.isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: item.depth == 0 ? 13 : 11))
                } else {
                    Circle()
                        .fill(item.depth == 0 ? Color.primary : Color.secondary.opacity(0.6))
                        .frame(width: item.depth == 0 ? 6 : 5, height: item.depth == 0 ? 6 : 5)
                }
            }
            .frame(width: 14)
            .padding(.trailing, 8)
            VStack(alignment: .leading, spacing: 4) {
                RichLine(text: item.text, font: item.depth == 0 ? .body.weight(.medium) : .callout)
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                if let note = item.note, !note.isEmpty {
                    NoteCalloutBox(note: note, compact: true)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One of the 3 Apple-native review options: 困难 · 一般 · 简单.
private struct GradeOptionButton: View {
    let grade: CardGrade
    let interval: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                if let interval, !interval.isEmpty {
                    Text(interval)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(grade.tint.opacity(0.9))
                }
                Text(grade.title)
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(grade.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(grade.tint.opacity(0.22), lineWidth: 0.5)
            )
            .foregroundStyle(grade.tint)
        }
        .buttonStyle(.plain)
    }
}
