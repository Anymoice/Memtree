import MindAnkiCore
import SwiftUI

private extension View {
    @ViewBuilder
    func bareReviewShortcut(_ key: KeyEquivalent, enabled: Bool) -> some View {
        if enabled {
            self.keyboardShortcut(key, modifiers: [])
        } else {
            self
        }
    }
}

/// Apple-native focused flashcard review screen with 3-tier options ("困难", "一般", "简单"),
/// quick star ("收藏"), category flags ("分类旗标"), permanent familiar ("熟悉 · 不再安排复习"),
/// progressive branch unveiling, offline TTS, type-in recall check, and swipe-to-grade gestures.
struct ReviewSessionView: View {
    @Bindable var session: ReviewSession
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editContent = ""
    @State private var editNote = ""
    @State private var prevEditContent = ""
    @State private var prevEditNote = ""
    @State private var editTypedChars = 0
    @State private var swipeOffset: CGSize = .zero
    @FocusState private var isScratchpadFocused: Bool

    private var speech: SpeechManager { SpeechManager.shared }

    private var canSwipeToGrade: Bool {
        session.revealed && !session.hasMoreBranchItemsToReveal
    }

    private var swipePreviewGrade: CardGrade? {
        guard canSwipeToGrade else { return nil }
        if swipeOffset.width <= -72 { return .hard }
        if swipeOffset.width >= 72 { return .easy }
        if swipeOffset.height <= -68, abs(swipeOffset.width) < 70 { return .normal }
        return nil
    }

    private func handleDoubleTapReveal() {
        guard !session.finished else { return }
        if !session.revealed {
            isScratchpadFocused = false
            Haptics.softTap(enabled: app.preferences.enableHaptics)
            session.reveal()
        } else if session.hasMoreBranchItemsToReveal {
            Haptics.softTap(enabled: app.preferences.enableHaptics)
            session.stepBranchReveal()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if session.finished {
                finishedView
            } else if let projection = session.projection {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        breadcrumbRow(projection)

                        CardFace(
                            projection: projection,
                            revealed: session.revealed,
                            visibleBranchLimit: session.revealedBranchCount,
                            onDoubleTap: handleDoubleTapReveal
                        )
                        .overlay(alignment: .top) {
                            if let preview = swipePreviewGrade {
                                HStack(spacing: 6) {
                                    Image(systemName: preview == .hard ? "arrow.left" : (preview == .easy ? "arrow.right" : "arrow.up"))
                                    Text("松手评为「\(preview.title)」")
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(preview.tint))
                                .padding(.top, 12)
                                .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .offset(x: swipeOffset.width * 0.58, y: min(0, swipeOffset.height * 0.42))
                        .rotationEffect(.degrees(Double(swipeOffset.width) / 34.0))
                        .gesture(
                            DragGesture(minimumDistance: 22)
                                .onChanged { value in
                                    guard canSwipeToGrade else { return }
                                    swipeOffset = value.translation
                                }
                                .onEnded { value in
                                    guard canSwipeToGrade else {
                                        swipeOffset = .zero
                                        return
                                    }
                                    swipeOffset = value.translation
                                    let chosen = swipePreviewGrade
                                    withAnimation(.spring(duration: 0.24)) {
                                        swipeOffset = .zero
                                    }
                                    if let chosen {
                                        session.grade(chosen)
                                    }
                                }
                        )

                        if !session.revealed && session.isScratchpadEnabled {
                            scratchpadInputCard
                        } else if session.revealed,
                                  !session.scratchpadInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                  !session.expectedAnswerPlainText.isEmpty {
                            RecallDiffResultBox(
                                typed: session.scratchpadInput,
                                expected: session.expectedAnswerPlainText
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        handleDoubleTapReveal()
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    handleDoubleTapReveal()
                }
                if session.showContext {
                    contextDrawer
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                bottomBar
            }
        }
        .background(Theme.groupedBackground)
        .animation(.spring(duration: 0.28), value: session.revealed)
        .animation(.spring(duration: 0.24), value: session.revealedBranchCount)
        .animation(.spring(duration: 0.28), value: session.showContext)
        .sensoryFeedback(trigger: session.gradeTick) { _, _ in
            app.preferences.enableHaptics ? session.lastGrade?.sensoryFeedback : nil
        }
        .onChange(of: session.position) { _, _ in
            swipeOffset = .zero
        }
        .onDisappear {
            SpeechManager.shared.stop()
        }
        .sheet(isPresented: $session.isEditing) { editSheet }
        #if os(macOS)
        .frame(minWidth: 660, minHeight: 560)
        #endif
    }

    // MARK: Scratchpad Input Card ("默写校验")

    private var scratchpadInputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("默写校验", systemImage: "character.textbox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !session.scratchpadInput.isEmpty {
                    Button("清空") {
                        session.scratchpadInput = ""
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            TextField("在此默写答案，按回车或翻面后自动逐字比对…", text: $session.scratchpadInput, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(1...4)
                .focused($isScratchpadFocused)
                .onSubmit {
                    isScratchpadFocused = false
                    session.reveal()
                }
        }
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7)
        )
    }

    // MARK: Top Bar

    private var topBar: some View {
        let shortcutsActive = !isScratchpadFocused
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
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
                    // 0a. 离线语音朗读 (Native Offline TTS)
                    Button {
                        speech.toggleSpeak(session.speechText)
                    } label: {
                        Image(systemName: speech.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2")
                            .foregroundStyle(.primary)
                            .symbolEffect(.bounce, value: speech.isSpeaking)
                    }
                    .bareReviewShortcut("v", enabled: shortcutsActive)
                    .help(speech.isSpeaking ? "停止朗读 (V)" : "离线语音朗读 (V)")

                    // 0b. 默写校验开关 (Type-in Recall Check)
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            session.isScratchpadEnabled.toggle()
                            if session.isScratchpadEnabled && !session.revealed {
                                DispatchQueue.main.async { isScratchpadFocused = true }
                            } else {
                                isScratchpadFocused = false
                            }
                        }
                    } label: {
                        Image(systemName: session.isScratchpadEnabled ? "character.textbox" : "rectangle.and.pencil.and.ellipsis")
                            .foregroundStyle(session.isScratchpadEnabled ? .orange : .primary)
                    }
                    .help(session.isScratchpadEnabled ? "关闭默写校验输入框" : "开启默写校验（输入答案逐字对比）")

                    // 1. 收藏 (Star)
                    Button {
                        session.toggleStar()
                    } label: {
                        Image(systemName: card.isStarred ? "star.fill" : "star")
                            .foregroundStyle(card.isStarred ? .yellow : .primary)
                            .font(.body.weight(.medium))
                    }
                    .bareReviewShortcut("s", enabled: shortcutsActive)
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
                    .bareReviewShortcut("f", enabled: shortcutsActive)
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
                        if !session.isCurrentDocumentCardDeck {
                            Button { session.showContext.toggle() } label: {
                                Label(session.showContext ? "隐藏导图脉络" : "导图脉络定位", systemImage: "point.3.connected.trianglepath.dotted")
                            }
                        }
                        Button { beginEdit() } label: {
                            Label("编辑卡片内容", systemImage: "pencil")
                        }
                        if let card = session.card {
                            Button {
                                app.open(card.documentID, revealing: card.nodeID)
                                close()
                            } label: {
                                Label(
                                    session.isCurrentDocumentCardDeck ? "打开所属牌组" : "在思维导图中打开",
                                    systemImage: session.isCurrentDocumentCardDeck ? "rectangle.stack" : "arrow.up.forward.app"
                                )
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
            if let card = session.card, card.lapses >= 2 {
                Pill(text: "难点 · 遗忘\(card.lapses)次", tint: .red)
            }
            if let card = session.card {
                Pill(text: card.cardType.label, tint: card.cardType == .cloze ? Theme.clozeOrange : .primary)
            }
        }
    }

    // MARK: Floating Liquid Glass Bottom Dock (Progressive Branch Reveal + Sleek 困难 / 一般 / 简单 Pills)

    @ViewBuilder
    private var bottomBar: some View {
        let shortcutsActive = !isScratchpadFocused
        VStack(spacing: 10) {
            if session.revealed {
                HStack(spacing: 14) {
                    if !session.isCurrentDocumentCardDeck {
                        Button { session.showContext.toggle() } label: {
                            Label("导图定位", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        .bareReviewShortcut("m", enabled: shortcutsActive)
                        .help("查看局部思维导图脉络 (M)")
                    }

                    Button { beginEdit() } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .bareReviewShortcut("e", enabled: shortcutsActive)
                    .help("原地修改卡片内容 (E)")

                    Spacer(minLength: 8)

                    if canSwipeToGrade {
                        Text("左滑困难 · 上滑一般 · 右滑简单")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

                if session.hasMoreBranchItemsToReveal {
                    HStack(spacing: 8) {
                        Button {
                            Haptics.softTap(enabled: app.preferences.enableHaptics)
                            session.stepBranchReveal()
                        } label: {
                            Label(
                                "揭晓下一条 (\(session.revealedBranchCount)/\(session.totalBranchItems))",
                                systemImage: "chevron.down.circle.fill"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                        }
                        .nativeGlassButton(prominent: true)
                        .bareReviewShortcut(.space, enabled: shortcutsActive)
                        .help("逐条揭晓下一分支条目 (Space / 双击屏幕)")

                        Button {
                            session.revealAllBranchItems()
                        } label: {
                            Text("全部展开")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                        }
                        .nativeGlassButton()
                    }
                }

                // Redesigned sleek centered 3-option pill dock: 困难 · 一般 · 简单 (`image6.png`)
                HStack(spacing: 10) {
                    ForEach(Array(CardGrade.allCases.enumerated()), id: \.element) { index, grade in
                        GradeOptionButton(
                            grade: grade,
                            shortcutIndex: index + 1,
                            interval: app.preferences.showIntervalPreview && session.updatesSchedule ? session.intervalLabel(grade) : nil
                        ) {
                            session.grade(grade)
                        }
                        .bareReviewShortcut(KeyEquivalent(Character("\(index + 1)")), enabled: shortcutsActive)
                    }
                }

                if !session.hasMoreBranchItemsToReveal && shortcutsActive {
                    // Space = 一般 (normal) once full answer is revealed
                    Button("") { session.grade(.normal) }
                        .keyboardShortcut(.space, modifiers: [])
                        .frame(width: 0, height: 0)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            } else {
                Button {
                    isScratchpadFocused = false
                    session.reveal()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "eye.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("显示答案")
                            .font(.headline.weight(.semibold))
                        Text("· 双击屏幕")
                            .font(.caption.weight(.medium))
                            .opacity(0.72)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                }
                .nativeGlassButton(prominent: true)
                .controlSize(.large)
                .bareReviewShortcut(.space, enabled: shortcutsActive)
                .help("显示答案（按空格或双击卡片区域）")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .nativeGlassSurface(
            in: RoundedRectangle(cornerRadius: 24, style: .continuous),
            interactive: true
        )
        .frame(maxWidth: 490)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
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
                Section("节点正文（支持 {{c1::挖空}}、$公式$ 与 #标签）") {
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
        SpeechManager.shared.stop()
        app.session = nil
        dismiss()
    }
}

// MARK: - Type-in Recall Character Diff Box ("默写校验结果")

private struct RecallDiffResultBox: View {
    let typed: String
    let expected: String

    var body: some View {
        let diff = MathAndMediaFormatter.diffRecall(typed: typed, expected: expected)
        let pct = Int((diff.accuracy * 100).rounded())
        let accent: Color = pct >= 90 ? .green : (pct >= 60 ? .orange : .red)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("默写比对", systemImage: pct >= 90 ? "checkmark.circle.fill" : "character.textbox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
                Text("吻合度 \(pct)%")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(accent.opacity(0.14), in: Capsule())
            }

            diff.segments.reduce(Text("")) { acc, seg in
                switch seg.kind {
                case .matched:
                    return acc + Text(seg.text).foregroundColor(.green).fontWeight(.medium)
                case .missing:
                    return acc + Text(seg.text).foregroundColor(.red).underline().fontWeight(.semibold)
                case .extra:
                    return acc + Text(seg.text).foregroundColor(.secondary).strikethrough()
                }
            }
            .font(.callout)

            HStack(spacing: 12) {
                Label("绿字：正确", systemImage: "circle.fill").foregroundStyle(.green)
                Label("红下划线：漏写", systemImage: "circle.fill").foregroundStyle(.red)
                Label("删除线：多写", systemImage: "circle.fill").foregroundStyle(.secondary)
            }
            .font(.system(size: 10.5))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accent.opacity(0.28), lineWidth: 1)
        )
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
    var visibleBranchLimit: Int? = nil
    var onDoubleTap: (() -> Void)? = nil

    var body: some View {
        Group {
            if projection.hasRichHTML {
                RichAnkiCardContainer(
                    projection: projection,
                    revealed: revealed,
                    onDoubleTap: onDoubleTap
                )
                .padding(20)
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("正文")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !revealed {
                                Text("双击揭晓答案")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        front
                    }
                    if revealed {
                        Divider()
                        back.transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(24)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .onTapGesture(count: 2) {
            onDoubleTap?()
        }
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
            let totalCount = projection.branch.count
            let shownCount = min(visibleBranchLimit ?? totalCount, totalCount)
            let hiddenCount = max(0, totalCount - shownCount)

            VStack(alignment: .leading, spacing: 10) {
                if let note = projection.note, !note.isEmpty {
                    NoteCalloutBox(note: note)
                }
                if !projection.branch.isEmpty {
                    HStack {
                        Text("下属分支")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if hiddenCount > 0 {
                            Text("已展示 \(shownCount)/\(totalCount)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.top, projection.note == nil ? 0 : 2)
                }
                ForEach(Array(projection.branch.prefix(shownCount).enumerated()), id: \.offset) { _, item in
                    BranchLine(item: item)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if hiddenCount > 0 {
                    Text("还有 \(hiddenCount) 条下属分支待揭晓（按空格或双击继续揭晓）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                if projection.branchTruncated && hiddenCount == 0 {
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

/// Redesigned sleek Apple pill card for the 3 review options (`困难` · `一般` · `简单`) on macOS & iOS.
private struct GradeOptionButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let grade: CardGrade
    var shortcutIndex: Int = 1
    let interval: String?
    let action: () -> Void

    private var accent: Color {
        switch grade {
        case .hard: Color(red: 1.0, green: 0.30, blue: 0.28)
        case .normal: Color(red: 0.06, green: 0.54, blue: 1.0)
        case .easy: Color(red: 0.16, green: 0.78, blue: 0.38)
        }
    }

    private var iconName: String {
        switch grade {
        case .hard: "arrow.counterclockwise"
        case .normal: "checkmark"
        case .easy: "sparkles"
        }
    }

    var body: some View {
        let isDark = colorScheme == .dark
        Button(action: action) {
            VStack(spacing: 4) {
                if let interval, !interval.isEmpty {
                    Text(interval)
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 1.5)
                        .background(accent.opacity(isDark ? 0.20 : 0.12), in: Capsule())
                }
                HStack(spacing: 5) {
                    Image(systemName: iconName)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accent)
                    Text(grade.title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(isDark ? Color.white : Color.primary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.065) : Color.white.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(accent.opacity(isDark ? 0.45 : 0.32), lineWidth: 1.2)
            )
            .shadow(color: accent.opacity(isDark ? 0.12 : 0.08), radius: 6, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(GradePillPressStyle())
        .help("\(grade.title)（快捷键 \(shortcutIndex)）")
    }
}

private struct GradePillPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
