import MindAnkiCore
import SwiftUI

/// Anymo-style focused review screen.
struct ReviewSessionView: View {
    @Bindable var session: ReviewSession
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editContent = ""
    @State private var editNote = ""

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if session.finished {
                finishedView
            } else if let projection = session.projection {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        breadcrumb(projection)
                        CardFace(projection: projection, revealed: session.revealed)
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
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
        .animation(.spring(duration: 0.3), value: session.revealed)
        .animation(.spring(duration: 0.3), value: session.showContext)
        #if os(iOS)
        .sensoryFeedback(trigger: session.gradeTick) { _, _ in session.lastRating?.sensoryFeedback }
        #endif
        .sheet(isPresented: $session.isEditing) { editSheet }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 560)
        #endif
    }

    // MARK: Top

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button { close() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                    .keyboardShortcut(.cancelAction)
                    .help("结束复习 (Esc)")
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title).font(.headline).lineLimit(1)
                    Text(session.updatesSchedule ? "FSRS 排期" : "突击模式 · 不影响排期")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(session.position)/\(session.total)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!session.canUndo)
                    .keyboardShortcut("z", modifiers: .command)
                    .help("撤销上一次评分 (⌘Z)")
                Menu {
                    Button("跳过此卡") { session.skip() }
                    Button("暂停此卡") { session.suspendCurrent() }
                    if let card = session.card {
                        Button("在大纲中打开") {
                            app.open(card.documentID, revealing: card.nodeID)
                            close()
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .buttonStyle(.borderless)
            ProgressView(value: session.progress)
                .progressViewStyle(.linear)
                .tint(.accentColor)
                .animation(.easeInOut, value: session.progress)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private func breadcrumb(_ p: CardProjection) -> some View {
        let path = [session.documentTitle] + p.breadcrumb
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(path.enumerated()), id: \.offset) { i, item in
                    if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary) }
                    Text(item.isEmpty ? "未命名" : item)
                        .font(.caption.weight(i == path.count - 1 ? .semibold : .regular))
                        .foregroundStyle(i == path.count - 1 ? .primary : .secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: Bottom

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { session.showContext.toggle() } label: {
                    Label("导图定位", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .keyboardShortcut("m", modifiers: [])
                .help("局部思维导图 (M)")
                Button { beginEdit() } label: { Label("编辑", systemImage: "pencil") }
                    .keyboardShortcut("e", modifiers: [])
                    .help("原地编辑节点 (E)")
                Spacer()
                if let card = session.card {
                    Pill(text: card.cardType.label, tint: card.cardType == .cloze ? Theme.clozeOrange : .accentColor)
                    Pill(text: card.state.label, tint: .secondary)
                }
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .opacity(session.revealed ? 1 : 0.0)
            .disabled(!session.revealed)

            if session.revealed {
                HStack(spacing: 10) {
                    ForEach(Rating.allCases, id: \.self) { rating in
                        RatingButton(rating: rating, interval: session.intervalLabel(rating)) {
                            session.grade(rating)
                        }
                        .keyboardShortcut(KeyEquivalent(Character("\(rating.rawValue)")), modifiers: [])
                    }
                }
                // Space = Good once the answer is visible.
                Button("") { session.grade(.good) }
                    .keyboardShortcut(.space, modifiers: [])
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            } else {
                Button { session.reveal() } label: {
                    Text("显示答案")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.space, modifiers: [])
                .help("显示答案 (Space)")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    // MARK: Context drawer

    private var contextDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("知识脉络", systemImage: "point.3.connected.trianglepath.dotted").font(.subheadline.weight(.semibold))
                Spacer()
                Button { session.showContext = false } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless)
            }
            if let tree = session.tree, let card = session.card {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        MindMapCanvas(
                            tree: tree, root: session.contextRoot,
                            rootTitle: session.contextRoot.flatMap { tree[$0].map { ClozeRenderer.plainText($0.content) } } ?? session.documentTitle,
                            selected: card.nodeID, highlight: session.lineage, editText: .constant("")
                        )
                        .scaleEffect(0.8, anchor: .topLeading)
                    }
                    .onAppear { proxy.scrollTo("n\(card.nodeID)", anchor: .center) }
                }
                .frame(height: 230)
                .background(Theme.windowBackground, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
    }

    // MARK: Finished

    private var finishedView: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(.green)
            Text("本轮复习完成").font(.title2.bold())
            HStack(spacing: 28) {
                stat("复习", "\(session.reviewedCount)")
                stat("重来", "\(session.againCount)")
                stat("正确率", session.reviewedCount == 0 ? "—" :
                        (Double(session.reviewedCount - session.againCount) / Double(session.reviewedCount)).formatted(.percent.precision(.fractionLength(0))))
            }
            Button("完成") { close() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title.bold().monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Edit

    private func beginEdit() {
        guard let node = session.currentNode else { return }
        editContent = node.content
        editNote = node.note ?? ""
        session.isEditing = true
    }

    private var editSheet: some View {
        NavigationStack {
            Form {
                Section("节点内容（支持 {{c1::挖空}} 与 #标签）") {
                    TextField("内容", text: $editContent, axis: .vertical).lineLimit(2...8)
                }
                Section("备注") {
                    TextField("备注", text: $editNote, axis: .vertical).lineLimit(2...10)
                }
                Section {
                    Text("修改会直接写回大纲节点，所有相关卡片同步更新。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑节点")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { session.isEditing = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { session.saveEdit(content: editContent, note: editNote) }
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

/// Question / answer rendering for both card families.
struct CardFace: View {
    let projection: CardProjection
    let revealed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            front
            if revealed {
                Divider()
                back.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(26)
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private var front: some View {
        switch projection.cardType {
        case .cloze:
            ClozeText(source: projection.source, activeIndex: projection.clozeIndex,
                      side: revealed ? .back : .front, font: .title2)
                .lineSpacing(6)
        case .qaNote, .qaChildren:
            RichLine(text: ClozeRenderer.plainText(projection.source), font: .title2.weight(.semibold))
                .lineSpacing(5)
        }
    }

    @ViewBuilder
    private var back: some View {
        switch projection.cardType {
        case .cloze:
            if let note = projection.note {
                noteView(note)
            }
        case .qaNote:
            if let note = projection.note {
                RichLine(text: note, font: .title3).lineSpacing(5)
            } else {
                Text("（备注为空——按 E 编辑补充答案）").foregroundStyle(.secondary)
            }
        case .qaChildren:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(projection.branch.enumerated()), id: \.offset) { _, item in
                    BranchLine(item: item)
                }
                if projection.branchTruncated {
                    Text("…（分支过长，仅显示前 \(CardProjection.maxBranchItems) 行）")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if projection.branch.isEmpty {
                    Text("（该分支下还没有内容）").foregroundStyle(.secondary)
                }
                if let note = projection.note { noteView(note) }
            }
        }
    }

    private func noteView(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "note.text").foregroundStyle(.secondary)
            RichLine(text: note, font: .body).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// One line of a branch card's answer, indented by depth with a guide rail.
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
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .font(.system(size: item.depth == 0 ? 13 : 11))
                } else {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(item.depth == 0 ? Color.accentColor : Color.secondary.opacity(0.6))
                        .frame(width: item.depth == 0 ? 7 : 5, height: item.depth == 0 ? 7 : 5)
                        .rotationEffect(.degrees(45))
                }
            }
            .frame(width: 14)
            .padding(.trailing, 8)
            VStack(alignment: .leading, spacing: 3) {
                RichLine(text: item.text, font: item.depth == 0 ? .title3.weight(.medium) : .body)
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                if let note = item.note {
                    RichLine(text: note, font: .callout).foregroundStyle(.secondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct RatingButton: View {
    let rating: Rating
    let interval: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(interval).font(.caption.monospacedDigit()).foregroundStyle(rating.tint.opacity(0.9))
                Text(rating.title).font(.headline)
                Text("\(rating.rawValue)").font(.system(size: 9).monospacedDigit()).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(rating.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(rating.tint)
        }
        .buttonStyle(.plain)
        .help("\(rating.title) (\(rating.rawValue))")
    }
}
