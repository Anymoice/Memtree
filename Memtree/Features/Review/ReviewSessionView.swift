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
    @Environment(\.colorScheme) private var colorScheme
    private enum ReviewEditField {
        case content
        case note
    }

    @State private var editContent = ""
    @State private var editNote = ""
    @State private var prevEditContent = ""
    @State private var prevEditNote = ""
    @State private var editTypedChars = 0
    @State private var activeEditField: ReviewEditField = .content
    @State private var editContentSelection: NSRange? = nil
    @State private var editNoteSelection: NSRange? = nil
    @State private var showEditWikiLinkPicker = false
    @State private var swipeOffset: CGSize = .zero
    @State private var showScratchpad = false
    @State private var showMnemonicSheet = false
    @State private var showReviewSettings = false
    @FocusState private var isScratchpadFocused: Bool

    private var speech: SpeechManager { SpeechManager.shared }
    private var voiceRecall: VoiceRecallRecognizer { VoiceRecallRecognizer.shared }

    // Anti-misfire thresholds (more than 2x horizontal & nearly 3x vertical distance + strict angle lock)
    private static let horizontalSwipeThreshold: CGFloat = 148
    private static let upwardSwipeThreshold: CGFloat = 188

    private var currentMnemonic: String {
        MnemonicCodec.extract(from: session.currentNode?.note)
    }

    private var canSwipeToGrade: Bool {
        app.preferences.enableSwipeToGrade && session.revealed && !session.hasMoreBranchItemsToReveal
    }

    private func evaluatedSwipeGrade(for translation: CGSize, predicted: CGSize? = nil) -> CardGrade? {
        guard canSwipeToGrade else { return nil }
        let dx = translation.width
        let dy = translation.height

        // Left / Right require clear horizontal dominance so diagonal scrolling never triggers
        if abs(dx) >= Self.horizontalSwipeThreshold && abs(dx) > max(36, abs(dy) * 1.95) {
            if let predicted, abs(predicted.width) < 170 {
                return nil
            }
            return dx < 0 ? .hard : .easy
        }

        // Upward requires a long, strictly vertical pull so normal reading scrolls never skip cards
        if dy <= -Self.upwardSwipeThreshold && abs(dx) < 42 && abs(dy) > abs(dx) * 3.0 {
            if let predicted, predicted.height > -230 {
                return nil
            }
            return .normal
        }
        return nil
    }

    private var swipePreviewGrade: CardGrade? {
        evaluatedSwipeGrade(for: swipeOffset)
    }

    private var dampedVisualOffset: CGSize {
        let dx: CGFloat = abs(swipeOffset.width) > abs(swipeOffset.height) * 1.6
            ? swipeOffset.width * 0.34
            : 0
        let dy: CGFloat = (swipeOffset.height < -85 && abs(swipeOffset.width) < 42)
            ? (swipeOffset.height + 85) * 0.24
            : 0
        return CGSize(width: dx, height: min(0, dy))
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
                    VStack(alignment: .leading, spacing: 12) {
                        if app.preferences.showCardBreadcrumb {
                            breadcrumbRow(projection)
                        }

                        CardFace(
                            projection: projection,
                            revealed: session.revealed,
                            visibleBranchLimit: session.revealedBranchCount,
                            isListOverlapMode: session.isOverlapActiveForCurrentCard,
                            overlapFocusIndex: session.overlapFocusIndex,
                            overlapItemRevealed: session.overlapItemRevealed,
                            onTapOverlapSlot: {
                                Haptics.softTap(enabled: app.preferences.enableHaptics)
                                session.stepBranchReveal()
                            },
                            fontScale: app.preferences.reviewFontScale,
                            bgPreset: app.preferences.reviewCardBgPreset,
                            textAlignment: app.preferences.reviewTextAlignment,
                            mnemonic: currentMnemonic,
                            onTapMnemonic: { showMnemonicSheet = true },
                            onDoubleTap: handleDoubleTapReveal,
                            onRequestReveal: {
                                if !session.revealed {
                                    voiceRecall.stop()
                                    isScratchpadFocused = false
                                    Haptics.softTap(enabled: app.preferences.enableHaptics)
                                    session.reveal()
                                }
                            }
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
                                .background(Capsule().fill(app.preferences.gradeColor(for: preview)))
                                .padding(.top, 12)
                                .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .offset(dampedVisualOffset)
                        .rotationEffect(.degrees(Double(dampedVisualOffset.width) / 28.0))
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 36)
                                .onChanged { value in
                                    guard canSwipeToGrade else { return }
                                    swipeOffset = value.translation
                                }
                                .onEnded { value in
                                    guard canSwipeToGrade else {
                                        swipeOffset = .zero
                                        return
                                    }
                                    let chosen = evaluatedSwipeGrade(
                                        for: value.translation,
                                        predicted: value.predictedEndTranslation
                                    )
                                    withAnimation(.spring(duration: 0.22)) {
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
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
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
                if showScratchpad {
                    ReviewScratchpadOverlay(
                        cardIdentity: session.card?.id,
                        onClose: { showScratchpad = false }
                    )
                    .frame(height: 210)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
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
        .animation(.spring(duration: 0.22), value: session.overlapFocusIndex)
        .animation(.spring(duration: 0.22), value: session.overlapItemRevealed)
        .animation(.spring(duration: 0.28), value: session.showContext)
        .sensoryFeedback(trigger: session.gradeTick) { _, _ in
            app.preferences.enableHaptics ? session.lastGrade?.sensoryFeedback : nil
        }
        .onChange(of: session.position) { _, _ in
            voiceRecall.stop()
            swipeOffset = .zero
            if app.preferences.autoCloseScratchpadOnNextCard {
                showScratchpad = false
            }
        }
        .onChange(of: session.revealed) { _, isRev in
            if isRev {
                voiceRecall.stop()
            }
        }
        .onDisappear {
            voiceRecall.stop()
            SpeechManager.shared.stop()
        }
        .sheet(isPresented: $session.isEditing) { editSheet }
        .sheet(isPresented: $showMnemonicSheet) {
            ReviewMnemonicSheet(initialText: currentMnemonic) { updatedMnemonic in
                guard let node = session.currentNode else { return }
                let mergedNote = MnemonicCodec.updating(note: node.note, mnemonic: updatedMnemonic)
                session.saveEdit(content: node.content, note: mergedNote, typedCount: 0)
            }
        }
        .sheet(isPresented: $showReviewSettings) {
            ReviewSettingsSheet()
                .environment(app)
        }
        #if os(macOS)
        .frame(minWidth: 660, minHeight: 560)
        #endif
    }

    // MARK: Scratchpad & Offline Voice Recall Input Card ("默写与口述校验")

    private var scratchpadInputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(voiceRecall.isRecording ? "正在口述识别…" : "默写 / 口述校验", systemImage: voiceRecall.isRecording ? "waveform" : "character.textbox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(voiceRecall.isRecording ? Color.red : Color.secondary)

                if voiceRecall.isRecording && voiceRecall.isOnDevice {
                    Text("离线")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }

                Spacer()

                // Quick Chinese / English speech recognition language toggle
                Button {
                    let next: VoiceRecallRecognizer.LanguageChoice = voiceRecall.language == .chinese ? .english : .chinese
                    let wasRec = voiceRecall.isRecording
                    voiceRecall.stop()
                    voiceRecall.language = next
                    if wasRec {
                        voiceRecall.toggleRecording(existingText: session.scratchpadInput) { updated in
                            session.scratchpadInput = updated
                        }
                    }
                } label: {
                    Text(voiceRecall.language.shortTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("切换口述识别语种（中文 / 英文）")

                Button {
                    isScratchpadFocused = false
                    Haptics.softTap(enabled: app.preferences.enableHaptics)
                    voiceRecall.toggleRecording(existingText: session.scratchpadInput) { updated in
                        session.scratchpadInput = updated
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: voiceRecall.isRecording ? "stop.circle.fill" : "mic.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(voiceRecall.isRecording ? "停止口述" : "语音口述")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(voiceRecall.isRecording ? Color.white : Theme.monoOnInk(colorScheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        voiceRecall.isRecording ? Color.red : Theme.monoInk(colorScheme),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .help("调用本机语音识别口述答案，翻面后自动逐字标红比对")

                if !session.scratchpadInput.isEmpty {
                    Button("清空") {
                        voiceRecall.stop()
                        session.scratchpadInput = ""
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }

            if let msg = voiceRecall.statusMessage, !msg.isEmpty {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            TextField("在此默写或点击「语音口述」说出答案，翻面后自动逐字比对…", text: $session.scratchpadInput, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(1...4)
                .focused($isScratchpadFocused)
                .onSubmit {
                    voiceRecall.stop()
                    isScratchpadFocused = false
                    session.reveal()
                }
        }
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(voiceRecall.isRecording ? Color.red.opacity(0.42) : Color.primary.opacity(0.10), lineWidth: voiceRecall.isRecording ? 1.2 : 0.7)
        )
    }

    // MARK: Clean Minimal Top Bar (Title, Progress, Overlap, Recall, Undo)

    private var topBar: some View {
        let currentIndex = min(session.position + 1, max(session.total, 1))

        return VStack(spacing: 8) {
            HStack(spacing: 7) {
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .nativeGlassButton()
                .buttonBorderShape(.circle)
                .keyboardShortcut(.cancelAction)
                .help("结束复习 (Esc)")

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(session.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text("\(currentIndex)/\(session.total)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .layoutPriority(1)

                Spacer(minLength: 4)

                if session.canUseListOverlap {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            session.toggleListOverlapMode()
                        }
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "list.number")
                                .font(.system(size: 11, weight: .semibold))
                            Text("顺序")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(session.isListOverlapMode ? Theme.monoOnInk(colorScheme) : Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            session.isListOverlapMode ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .help(session.isListOverlapMode ? "关闭列表顺序遮罩模式" : "开启列表渐进式顺序遮罩（保留上条作线索、逐项回忆）")
                }

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        session.isScratchpadEnabled.toggle()
                        if session.isScratchpadEnabled && !session.revealed {
                            DispatchQueue.main.async { isScratchpadFocused = true }
                        } else {
                            voiceRecall.stop()
                            isScratchpadFocused = false
                        }
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: voiceRecall.isRecording ? "mic.fill" : "character.textbox")
                            .font(.system(size: 11, weight: .semibold))
                        Text("默写")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(session.isScratchpadEnabled ? Theme.monoOnInk(colorScheme) : Color.primary)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 5)
                    .background(
                        session.isScratchpadEnabled ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .help(session.isScratchpadEnabled ? "关闭默写与语音口述校验" : "开启主动默写 / 语音口述校验")

                Button { session.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                }
                .disabled(!session.canUndo)
                .keyboardShortcut("z", modifiers: .command)
                .help("撤销上一步 (⌘Z)")
            }
            .buttonStyle(.borderless)
            .tint(.primary)

            ProgressView(value: session.progress)
                .progressViewStyle(.linear)
                .tint(.primary)
                .animation(.easeInOut, value: session.progress)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 5)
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
            if let riskText = session.currentCardExamRiskText {
                Pill(text: riskText, tint: .orange)
            }
            if let card = session.card, card.lapses >= 2 {
                Pill(text: "难点 · 遗忘\(card.lapses)次", tint: .red)
            }
            if let presetKind = p.standalonePayload?.kind {
                Pill(text: presetKind.title, tint: .primary)
            } else if let card = session.card {
                Pill(text: card.cardType.label, tint: card.cardType == .cloze ? Theme.clozeOrange : .primary)
            }
        }
    }

    // MARK: Bottom Grade Buttons + Customizable Tool Strip (`画板 · 朗读 · 助记 · 编辑 · 收藏 · 旗标 · 熟悉 · 更多`)

    @ViewBuilder
    private var bottomBar: some View {
        let shortcutsActive = !isScratchpadFocused
        VStack(spacing: 10) {
            if session.revealed {
                if session.hasMoreBranchItemsToReveal {
                    let stepLabel: String = if session.isOverlapActiveForCurrentCard {
                        session.overlapItemRevealed
                            ? "下一项遮罩 (\(min(session.overlapFocusIndex + 2, session.totalBranchItems))/\(session.totalBranchItems))"
                            : "揭晓第 \(session.overlapFocusIndex + 1)/\(session.totalBranchItems) 项"
                    } else {
                        "揭晓下一条 (\(session.revealedBranchCount)/\(session.totalBranchItems))"
                    }
                    HStack(spacing: 8) {
                        Button {
                            Haptics.softTap(enabled: app.preferences.enableHaptics)
                            session.stepBranchReveal()
                        } label: {
                            Label(stepLabel, systemImage: session.isOverlapActiveForCurrentCard && !session.overlapItemRevealed ? "eye.fill" : "chevron.down.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                        }
                        .nativeGlassButton(prominent: true)
                        .bareReviewShortcut(.space, enabled: shortcutsActive)
                        .help("逐项揭晓或推进顺序遮罩 (Space / 双击屏幕)")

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

                // Direct 3-option row without outer glass box
                HStack(spacing: 10) {
                    ForEach(Array(CardGrade.allCases.enumerated()), id: \.element) { index, grade in
                        GradeOptionButton(
                            grade: grade,
                            shortcutIndex: index + 1,
                            interval: app.preferences.showIntervalPreview && session.updatesSchedule ? session.intervalLabel(grade) : nil,
                            customAccent: app.preferences.gradeColor(for: grade)
                        ) {
                            session.grade(grade)
                        }
                        .bareReviewShortcut(KeyEquivalent(Character("\(index + 1)")), enabled: shortcutsActive)
                    }
                }

                // Preserve zero-height keyboard shortcuts (`E` edit, `M` map context, `Space` normal grade)
                if shortcutsActive {
                    HStack(spacing: 0) {
                        Button("") { beginEdit() }
                            .keyboardShortcut("e", modifiers: [])
                        if !session.isCurrentDocumentCardDeck {
                            Button("") { session.showContext.toggle() }
                                .keyboardShortcut("m", modifiers: [])
                        }
                        if !session.hasMoreBranchItemsToReveal {
                            Button("") { session.grade(.normal) }
                                .keyboardShortcut(.space, modifiers: [])
                        }
                    }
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
                    .padding(.vertical, 8)
                }
                .nativeGlassButton(prominent: true)
                .controlSize(.large)
                .bareReviewShortcut(.space, enabled: shortcutsActive)
                .help("显示答案（按空格或双击卡片区域）")
            }

            if let card = session.card, !session.finished {
                reviewBottomToolStrip(card: card, shortcutsActive: shortcutsActive)
            }
        }
        .frame(maxWidth: 540)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func reviewBottomToolStrip(card: Flashcard, shortcutsActive: Bool) -> some View {
        let tools = app.preferences.visibleReviewTools
        return HStack(spacing: 2) {
            ForEach(tools) { tool in
                reviewBottomToolButton(tool, card: card, shortcutsActive: shortcutsActive)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private func reviewBottomToolButton(_ tool: ReviewToolItem, card: Flashcard, shortcutsActive: Bool) -> some View {
        switch tool {
        case .scratchpad:
            Button {
                withAnimation(.spring(duration: 0.24)) {
                    showScratchpad.toggle()
                }
            } label: {
                toolLabel(
                    icon: showScratchpad ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle",
                    title: "画板",
                    tint: showScratchpad ? .orange : .secondary
                )
            }
            .buttonStyle(.plain)
            .bareReviewShortcut("d", enabled: shortcutsActive)
            .help("草稿画板 (D)")

        case .speak:
            Button {
                speech.toggleSpeak(session.speechText)
            } label: {
                toolLabel(
                    icon: speech.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2",
                    title: "朗读",
                    tint: speech.isSpeaking ? .accentColor : .secondary
                )
            }
            .buttonStyle(.plain)
            .bareReviewShortcut("v", enabled: shortcutsActive)
            .help("离线语音朗读 (V)")

        case .mnemonic:
            Button {
                showMnemonicSheet = true
            } label: {
                toolLabel(
                    icon: currentMnemonic.isEmpty ? "lightbulb" : "lightbulb.fill",
                    title: "助记",
                    tint: currentMnemonic.isEmpty ? .secondary : .orange
                )
            }
            .buttonStyle(.plain)
            .help("添加或查看助记")

        case .edit:
            Button {
                beginEdit()
            } label: {
                toolLabel(icon: "pencil", title: "编辑", tint: .secondary)
            }
            .buttonStyle(.plain)
            .help("编辑卡片 (E)")

        case .star:
            Button {
                session.toggleStar()
            } label: {
                toolLabel(
                    icon: card.isStarred ? "star.fill" : "star",
                    title: "收藏",
                    tint: card.isStarred ? .orange : .secondary
                )
            }
            .buttonStyle(.plain)
            .bareReviewShortcut("s", enabled: shortcutsActive)
            .help(card.isStarred ? "取消收藏 (S)" : "收藏卡片 (S)")

        case .flag:
            Menu {
                FlagPickerMenuContent(selected: card.flag) { flag in
                    session.setFlag(flag)
                }
            } label: {
                toolLabel(
                    icon: card.flag == .none ? "flag" : "flag.fill",
                    title: "旗标",
                    tint: card.flag == .none ? .secondary : card.flag.color
                )
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help("设置旗标")

        case .familiar:
            Button {
                session.markCurrentFamiliar()
            } label: {
                toolLabel(icon: "checkmark.seal", title: "熟悉", tint: .green)
            }
            .buttonStyle(.plain)
            .bareReviewShortcut("f", enabled: shortcutsActive)
            .help("标记为已熟悉，后续不再安排复习 (F)")

        case .more:
            Menu {
                Button {
                    showReviewSettings = true
                } label: {
                    Label("卡片与复习设置…", systemImage: "slider.horizontal.3")
                }

                Divider()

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
                    Label(
                        session.isScratchpadEnabled ? "关闭默写校验" : "开启默写校验",
                        systemImage: session.isScratchpadEnabled ? "checkmark" : "character.textbox"
                    )
                }

                if !session.isCurrentDocumentCardDeck {
                    Button { session.showContext.toggle() } label: {
                        Label {
                            Text(session.showContext ? "隐藏导图脉络" : "导图脉络定位")
                        } icon: {
                            Image.mindMapModeIcon
                        }
                    }
                }

                Button {
                    app.open(card.documentID, revealing: card.nodeID)
                    close()
                } label: {
                    Label(
                        session.isCurrentDocumentCardDeck ? "打开所属牌组" : "在思维导图中打开",
                        systemImage: session.isCurrentDocumentCardDeck ? "rectangle.stack" : "arrow.up.forward.app"
                    )
                }

                Divider()

                Button { session.skip() } label: {
                    Label("跳过此卡", systemImage: "forward")
                }
                Button { session.suspendCurrent() } label: {
                    Label("暂停此卡", systemImage: "pause.circle")
                }
            } label: {
                toolLabel(icon: "ellipsis.circle", title: "更多", tint: .secondary)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help("更多功能与卡片设置")
        }
    }

    private func toolLabel(icon: String, title: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(height: 20)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    // MARK: Context Drawer

    private var contextDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label {
                    Text("思维导图脉络")
                } icon: {
                    Image.mindMapModeIcon
                }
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
            HStack(spacing: 24) {
                stat("已学习", "\(session.reviewedCount)")
                stat("困难", "\(session.hardCount)")
                if session.familiarMarkedCount > 0 {
                    stat("标为熟悉", "\(session.familiarMarkedCount)")
                }
                if session.buriedSiblingsCount > 0 {
                    stat("延后兄弟卡", "\(session.buriedSiblingsCount)")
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
        activeEditField = .content
        editContentSelection = nil
        editNoteSelection = nil
        session.isEditing = true
    }

    private var activeEditDraftBinding: Binding<String> {
        Binding(
            get: { activeEditField == .content ? editContent : editNote },
            set: { newValue in
                if activeEditField == .content {
                    editContent = newValue
                } else {
                    editNote = newValue
                }
            }
        )
    }

    private var activeEditSelection: NSRange? {
        activeEditField == .content ? editContentSelection : editNoteSelection
    }

    @ViewBuilder
    private var editSheet: some View {
        if let card = session.card, let payload = session.currentNode?.standaloneCardPayload {
            StandaloneCardCreatorSheet(
                editingNodeID: card.nodeID,
                initialPayload: payload,
                onSaved: {
                    session.reloadAfterStandaloneEdit()
                }
            )
            .environment(app)
        } else {
            NavigationStack {
                Form {
                    Section("节点正文（支持 {{c1::挖空}}、$公式$ 与 #标签）") {
                        MindMapNativeTextEditor(
                            text: $editContent,
                            placeholder: "输入节点正文…",
                            fontSize: 15,
                            isBold: false,
                            isSemibold: false,
                            isItalic: false,
                            textColor: .primary,
                            commitsOnReturn: false,
                            initialSeed: nil,
                            maxHeight: 160,
                            lineSpacing: 3.0,
                            isDark: colorScheme == .dark,
                            isNoteEditor: false,
                            autoFocus: true,
                            selectsAllOnDoubleTap: false,
                            onTypedDelta: { editTypedChars += $0 },
                            onCommit: {
                                session.saveEdit(content: editContent, note: editNote, typedCount: editTypedChars)
                            },
                            onCancel: { session.isEditing = false },
                            onSelectionChange: { editContentSelection = $0 },
                            onFocusChange: { focused in
                                if focused { activeEditField = .content }
                            }
                        )
                        .frame(minHeight: 48, alignment: .topLeading)
                    }
                    Section("节点备注（在导图及卡片中与正文区分显示）") {
                        MindMapNativeTextEditor(
                            text: $editNote,
                            placeholder: "输入节点备注…",
                            fontSize: 14.5,
                            isBold: false,
                            isSemibold: false,
                            isItalic: false,
                            textColor: .primary,
                            commitsOnReturn: false,
                            initialSeed: nil,
                            maxHeight: nil,
                            lineSpacing: 5.0,
                            isDark: colorScheme == .dark,
                            isNoteEditor: true,
                            autoFocus: false,
                            selectsAllOnDoubleTap: false,
                            onTypedDelta: { editTypedChars += $0 },
                            onCommit: {
                                session.saveEdit(content: editContent, note: editNote, typedCount: editTypedChars)
                            },
                            onCancel: { session.isEditing = false },
                            onSelectionChange: { editNoteSelection = $0 },
                            onFocusChange: { focused in
                                if focused { activeEditField = .note }
                            }
                        )
                        .frame(minHeight: 88, alignment: .topLeading)
                    }
                    if !session.isCurrentDocumentCardDeck {
                        Section {
                            Text("修改会直接同步回思维导图节点。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .formStyle(.grouped)
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom) {
                    HStack(spacing: 8) {
                        Text(activeEditField == .content ? "正文" : "备注")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.07), in: Capsule())

                        ScrollView(.horizontal, showsIndicators: false) {
                            MindMapInlineRichFormatStrip(
                                draftText: activeEditDraftBinding,
                                selectionRange: activeEditSelection,
                                adaptiveLightDark: true,
                                showNoteExtras: activeEditField == .note,
                                onOpenWikiLinkPicker: app.database != nil ? { showEditWikiLinkPicker = true } : nil,
                                onAppliedCloze: {}
                            )
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.bar)
                    .overlay(alignment: .top) {
                        Divider().opacity(0.6)
                    }
                }
                .navigationTitle(session.isCurrentDocumentCardDeck ? "编辑卡片" : "编辑节点")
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
                .sheet(isPresented: $showEditWikiLinkPicker) {
                    if let database = app.database {
                        WikiLinkPickerSheet(database: database, excludeNodeID: session.currentNode?.id) { candidate in
                            if !ActiveWYSIWYGEditorController.shared.send(
                                .insertWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                            ) {
                                let token = InlineRichText.makeWikiLink(title: candidate.nodeTitle, targetNodeID: candidate.nodeID)
                                if activeEditField == .content {
                                    editContent += (editContent.isEmpty || editContent.hasSuffix(" ") ? "" : " ") + token
                                } else {
                                    editNote += (editNote.isEmpty || editNote.hasSuffix(" ") ? "" : " ") + token
                                }
                            }
                        }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 500, minHeight: 420)
            #endif
        }
    }

    private func close() {
        SpeechManager.shared.stop()
        voiceRecall.stop()
        app.session = nil
        dismiss()
    }
}

// MARK: - Type-in Recall Character Diff Box ("默写校验结果")

private struct RecallDiffResultBox: View {
    let typed: String
    let expected: String

    var body: some View {
        let diff = AnswerDiffEngine.compare(typed: typed, expected: expected)
        let pct = Int((diff.accuracy * 100).rounded())
        let accent: Color = pct >= 90 ? .green : (pct >= 60 ? .orange : .red)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("默写逐字比对", systemImage: diff.isExactMatch ? "checkmark.circle.fill" : "character.textbox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
                Text(diff.isExactMatch ? "完全匹配 100%" : "匹配度 \(pct)%")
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
                    return acc + Text(seg.text).foregroundColor(.orange).underline().fontWeight(.semibold)
                case .extra:
                    return acc + Text(seg.text).foregroundColor(.red).strikethrough()
                }
            }
            .font(.callout)

            HStack(spacing: 12) {
                Label("绿字：正确", systemImage: "circle.fill").foregroundStyle(.green)
                Label("橙下划线：漏写", systemImage: "circle.fill").foregroundStyle(.orange)
                Label("红删除线：多写", systemImage: "circle.fill").foregroundStyle(.red)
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
    @Environment(\.colorScheme) private var colorScheme
    let projection: CardProjection
    let revealed: Bool
    var visibleBranchLimit: Int? = nil
    var isListOverlapMode: Bool = false
    var overlapFocusIndex: Int = 0
    var overlapItemRevealed: Bool = false
    var onTapOverlapSlot: (() -> Void)? = nil
    var fontScale: Double = 1.0
    var bgPreset: ReviewCardBgPreset = .systemDefault
    var textAlignment: ReviewTextAlignment = .leading
    var mnemonic: String = ""
    var onTapMnemonic: (() -> Void)? = nil
    var onDoubleTap: (() -> Void)? = nil
    var onRequestReveal: (() -> Void)? = nil

    private var effectiveMnemonic: String {
        let trimmed = mnemonic.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return MnemonicCodec.extract(from: projection.note)
    }

    private var cleanParentNote: String {
        MnemonicCodec.bodyWithoutMnemonic(from: projection.note) ?? ""
    }

    private var scaledTitleFont: Font {
        .system(size: round(20 * fontScale), weight: .semibold)
    }

    private var scaledClozeFont: Font {
        .system(size: round(20 * fontScale), weight: .regular)
    }

    @ViewBuilder
    private var mnemonicCardBanner: some View {
        let text = effectiveMnemonic
        if !text.isEmpty {
            let bannerBody = HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lightbulb.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text("助记")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.8)
            )

            if let onTapMnemonic {
                Button(action: onTapMnemonic) {
                    bannerBody
                }
                .buttonStyle(.plain)
            } else {
                bannerBody
            }
        }
    }

    var body: some View {
        Group {
            if let payload = projection.standalonePayload {
                VStack(alignment: .leading, spacing: 12) {
                    if revealed {
                        mnemonicCardBanner
                    }
                    StandalonePresetCardFace(
                        payload: payload,
                        clozeIndex: projection.clozeIndex,
                        revealed: revealed,
                        onRequestReveal: onRequestReveal ?? onDoubleTap
                    )
                }
                .padding(22)
            } else if projection.hasRichHTML {
                VStack(alignment: .leading, spacing: 12) {
                    if revealed {
                        mnemonicCardBanner
                    }
                    RichAnkiCardContainer(
                        projection: projection,
                        revealed: revealed,
                        onDoubleTap: onDoubleTap
                    )
                }
                .padding(20)
            } else {
                VStack(alignment: textAlignment.horizontalAlignment, spacing: 18) {
                    VStack(alignment: textAlignment.horizontalAlignment, spacing: 8) {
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
                        VStack(alignment: .leading, spacing: 12) {
                            mnemonicCardBanner
                            back
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(22)
            }
        }
        .multilineTextAlignment(textAlignment.textAlignment)
        .frame(maxWidth: .infinity, minHeight: 220, alignment: textAlignment.frameAlignment)
        .background(
            bgPreset.fillColor(for: colorScheme),
            in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
        )
        .environment(\.colorScheme, bgPreset.forcesDarkForeground ? .dark : colorScheme)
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
                font: scaledClozeFont
            )
            .lineSpacing(6)
        case .qaNote, .qaChildren:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !projection.frontMarkers.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(projection.frontMarkers, id: \.self) { m in
                            NodeMarkerBadgeView(marker: m, size: 18)
                        }
                    }
                }
                RichLine(text: ClozeRenderer.plainText(projection.source), font: scaledTitleFont)
                    .lineSpacing(5)
            }
        }
    }

    @ViewBuilder
    private var back: some View {
        switch projection.cardType {
        case .cloze:
            if !cleanParentNote.isEmpty {
                NoteCalloutBox(note: cleanParentNote, stripMnemonic: false)
            } else if effectiveMnemonic.isEmpty {
                Text("已揭晓挖空答案")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .qaNote:
            VStack(alignment: .leading, spacing: 10) {
                if !cleanParentNote.isEmpty {
                    NoteCalloutBox(note: cleanParentNote, stripMnemonic: false)
                }
                if !projection.branch.isEmpty {
                    Text("下属分支")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(projection.branch.enumerated()), id: \.offset) { _, item in
                        BranchLine(item: item)
                    }
                }
                if cleanParentNote.isEmpty && projection.branch.isEmpty && effectiveMnemonic.isEmpty {
                    Text("（备注为空——按 E 编辑补充备注答案）")
                        .foregroundStyle(.secondary)
                }
            }
        case .qaChildren:
            let totalCount = projection.branch.count
            let shownCount = min(visibleBranchLimit ?? totalCount, totalCount)
            let hiddenCount = max(0, totalCount - shownCount)

            VStack(alignment: .leading, spacing: 10) {
                if !cleanParentNote.isEmpty {
                    NoteCalloutBox(note: cleanParentNote, stripMnemonic: false)
                }

                if isListOverlapMode && totalCount >= 2 {
                    let focus = min(max(overlapFocusIndex, 0), totalCount - 1)
                    let upcomingCount = max(0, totalCount - focus - 1)
                    HStack(spacing: 6) {
                        Label("列表顺序遮罩", systemImage: "list.number")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(focus + 1)/\(totalCount)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        Spacer()
                    }
                    .padding(.top, cleanParentNote.isEmpty ? 0 : 2)

                    // 1. Previous revealed items (keep the immediately preceding item sharp as context cue)
                    ForEach(0..<focus, id: \.self) { idx in
                        let isImmediateCue = (idx == focus - 1)
                        VStack(alignment: .leading, spacing: 4) {
                            if isImmediateCue {
                                Text("上条线索")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                            }
                            BranchLine(item: projection.branch[idx])
                        }
                        .opacity(isImmediateCue ? 0.96 : 0.56)
                    }

                    // 2. Active target item at `focus` (masked slot until revealed, then crisp highlighted reveal)
                    if overlapItemRevealed {
                        BranchLine(item: projection.branch[focus])
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                (colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.04)),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.9)
                            )
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    } else {
                        Button {
                            onTapOverlapSlot?()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "eye.slash")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("第 \(focus + 1) 项 · 尝试按顺序回忆")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text("点击此处或按空格揭晓本项内容")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                (colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.03)),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // 3. Collapsed upcoming items indicator
                    if upcomingCount > 0 {
                        HStack(spacing: 6) {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Text("后续还有 \(upcomingCount) 项已隐藏，逐项推进防提前剧透")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                } else {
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
                        .padding(.top, cleanParentNote.isEmpty ? 0 : 2)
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
                }

                if projection.branchTruncated && !isListOverlapMode && hiddenCount == 0 {
                    Text("…（分支过长，仅显示前 \(CardProjection.maxBranchItems) 行）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if projection.branch.isEmpty && cleanParentNote.isEmpty && effectiveMnemonic.isEmpty {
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
                HStack(alignment: .center, spacing: 5) {
                    if !item.markers.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(item.markers, id: \.self) { m in
                                NodeMarkerBadgeView(marker: m, size: 15)
                            }
                        }
                    }
                    RichLine(text: item.text, font: item.depth == 0 ? .body.weight(.medium) : .callout)
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                }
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
    var customAccent: Color? = nil
    let action: () -> Void

    private var accent: Color {
        if let customAccent { return customAccent }
        switch grade {
        case .hard: return Color(red: 1.0, green: 0.30, blue: 0.28)
        case .normal: return Color(red: 0.06, green: 0.54, blue: 1.0)
        case .easy: return Color(red: 0.16, green: 0.78, blue: 0.38)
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

// MARK: - Standalone Preset Card Face (问答题 · 填空题 · 选择题 · 单面卡 · 单词卡)

private struct StandalonePresetCardFace: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: StandaloneCardPayload
    let clozeIndex: Int
    let revealed: Bool
    var onRequestReveal: (() -> Void)? = nil

    @State private var selectedOptionIDs: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerRow

            switch payload.kind {
            case .qa:
                qaContent
            case .cloze:
                clozeContent
            case .multipleChoice:
                multipleChoiceContent
            case .singleSided:
                singleSidedContent
            case .vocabulary:
                vocabularyContent
            case .imageOcclusion:
                imageOcclusionContent
            }
        }
        .onChange(of: payload) { _, _ in
            selectedOptionIDs.removeAll()
        }
    }

    private var imageOcclusionContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !payload.prompt.isEmpty {
                RichLine(text: payload.prompt, font: .title3.weight(.semibold))
            }
            if let occ = payload.occlusion {
                ImageOcclusionReviewCanvas(
                    occlusion: occ,
                    activeGroupIndex: max(1, clozeIndex),
                    revealed: revealed,
                    onRequestReveal: onRequestReveal
                )
            }
            if revealed && !payload.explanation.isEmpty {
                Divider()
                NoteCalloutBox(note: payload.explanation)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: payload.kind.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.indigo)
            Text(payload.kind == .multipleChoice ? (payload.allowsMultipleSelection ? "多选题" : "单选题") : payload.kind.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.indigo)

            if !payload.tags.isEmpty {
                ForEach(payload.tags.prefix(3), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if !revealed && payload.kind != .singleSided {
                Text(payload.kind == .multipleChoice && !payload.allowsMultipleSelection ? "点击选项作答" : "双击揭晓答案")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var qaContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            RichLine(text: payload.prompt, font: .title3.weight(.semibold))
                .lineSpacing(5)

            if revealed {
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    RichLine(text: payload.answer, font: .body)
                        .lineSpacing(5)
                    if !payload.explanation.isEmpty {
                        NoteCalloutBox(note: payload.explanation)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var clozeContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            ClozeText(
                source: payload.prompt,
                activeIndex: max(1, clozeIndex),
                side: revealed ? .back : .front,
                font: .title3
            )
            .lineSpacing(6)

            if revealed && !payload.explanation.isEmpty {
                Divider()
                NoteCalloutBox(note: payload.explanation)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var multipleChoiceContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            RichLine(text: payload.prompt, font: .title3.weight(.semibold))
                .lineSpacing(5)

            VStack(spacing: 8) {
                ForEach(Array(payload.options.enumerated()), id: \.element.id) { idx, opt in
                    choiceOptionRow(index: idx, option: opt)
                }
            }

            if !revealed && payload.allowsMultipleSelection && !selectedOptionIDs.isEmpty {
                Button {
                    onRequestReveal?()
                } label: {
                    Text("确认所选答案（已选 \(selectedOptionIDs.count) 项）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.monoOnInk(colorScheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Theme.monoInk(colorScheme)))
                }
                .buttonStyle(.plain)
            }

            if revealed && !payload.explanation.isEmpty {
                Divider()
                NoteCalloutBox(note: payload.explanation)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func choiceOptionRow(index: Int, option: StandaloneChoiceOption) -> some View {
        let isChosen = selectedOptionIDs.contains(option.id)
        let letter = StandaloneCardPayload.optionLetter(index)

        let borderTint: Color = if revealed {
            if option.isCorrect { .green }
            else if isChosen { .red }
            else { Color.primary.opacity(0.10) }
        } else {
            isChosen ? Color.primary : Color.primary.opacity(0.10)
        }

        let fillTint: Color = if revealed {
            if option.isCorrect { Color.green.opacity(0.12) }
            else if isChosen { Color.red.opacity(0.11) }
            else { Color.primary.opacity(0.03) }
        } else {
            isChosen ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08) : Color.primary.opacity(0.035)
        }

        return Button {
            guard !revealed else { return }
            if payload.allowsMultipleSelection {
                if selectedOptionIDs.contains(option.id) {
                    selectedOptionIDs.remove(option.id)
                } else {
                    selectedOptionIDs.insert(option.id)
                }
            } else {
                selectedOptionIDs = [option.id]
                onRequestReveal?()
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(letter)
                    .font(.subheadline.weight(.bold).monospaced())
                    .foregroundStyle(revealed && option.isCorrect ? .green : (revealed && isChosen ? .red : (isChosen ? Color.primary : .secondary)))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle().fill(Color.primary.opacity(isChosen ? 0.14 : 0.06))
                    )

                Text(option.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if revealed {
                    if option.isCorrect {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if isChosen {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fillTint)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(borderTint, lineWidth: (revealed && (option.isCorrect || isChosen)) || isChosen ? 1.5 : 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private var singleSidedContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !payload.prompt.isEmpty {
                RichLine(text: payload.prompt, font: .title3.weight(.bold))
                    .lineSpacing(4)
            }
            if !payload.answer.isEmpty {
                RichLine(text: payload.answer, font: .body)
                    .lineSpacing(6)
            }
            if !payload.explanation.isEmpty {
                NoteCalloutBox(note: payload.explanation)
            }
        }
    }

    private var vocabularyContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(payload.prompt)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    if !payload.phonetic.isEmpty {
                        Text(payload.phonetic)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    SpeechManager.shared.speak(payload.prompt)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("朗读词条发音")
            }

            if revealed {
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("释义")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        RichLine(text: payload.answer, font: .body.weight(.medium))
                            .lineSpacing(4)
                    }

                    if !payload.exampleSentence.isEmpty || !payload.exampleTranslation.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("例句")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if !payload.exampleSentence.isEmpty {
                                Text(payload.exampleSentence)
                                    .font(.callout)
                            }
                            if !payload.exampleTranslation.isEmpty {
                                Text(payload.exampleTranslation)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if !payload.explanation.isEmpty {
                        NoteCalloutBox(note: payload.explanation)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
