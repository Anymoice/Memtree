import MindAnkiCore
import SwiftUI

/// Pure standalone flashcard creator & editor (`isCardDeck == true` decks only).
/// Strict architectural boundary: cards created here NEVER generate or link to a Mind Map;
/// only cards created inside a Mind Map document link to Mind Map nodes.
struct StandaloneCardCreatorSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let initialDeckID: RowID?
    let initialFolderID: RowID?
    let editingNodeID: RowID?
    let initialPayload: StandaloneCardPayload?
    var onSaved: (() -> Void)? = nil

    @State private var kind: StandaloneCardKind = .qa
    @State private var selectedDeckID: RowID?
    @State private var isCreatingNewDeck = false
    @State private var newDeckTitle = ""

    @State private var prompt = ""
    @State private var answer = ""
    @State private var explanation = ""
    @State private var options: [StandaloneChoiceOption] = StandaloneCardPayload.defaultOptions()
    @State private var allowsMultipleSelection = false
    @State private var phonetic = ""
    @State private var exampleSentence = ""
    @State private var exampleTranslation = ""
    @State private var tags: [String] = []
    @State private var isAddingTag = false
    @State private var newTagDraft = ""
    @State private var isStarred = false
    @State private var selectedFlag: CardFlag = .none
    @State private var nextClozeNumber = 1
    @State private var savedCountInSession = 0
    @State private var occlusionPayload = ImageOcclusionPayload()

    init(
        initialDeckID: RowID? = nil,
        initialFolderID: RowID? = nil,
        editingNodeID: RowID? = nil,
        initialPayload: StandaloneCardPayload? = nil,
        onSaved: (() -> Void)? = nil
    ) {
        self.initialDeckID = initialDeckID
        self.initialFolderID = initialFolderID
        self.editingNodeID = editingNodeID
        self.initialPayload = initialPayload
        self.onSaved = onSaved
    }

    private var standaloneDecks: [Document] {
        app.library.documents.filter(\.isCardDeck)
    }

    private var canSave: Bool {
        if isCreatingNewDeck && editingNodeID == nil {
            if newDeckTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
        }
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .qa:
            return !p.isEmpty && !a.isEmpty
        case .cloze:
            return !p.isEmpty && ClozeParser.containsCloze(p)
        case .multipleChoice:
            let nonEmptyOptions = options.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return !p.isEmpty && nonEmptyOptions.count >= 2 && nonEmptyOptions.contains(where: \.isCorrect)
        case .singleSided:
            return !p.isEmpty || !a.isEmpty
        case .vocabulary:
            return !p.isEmpty && !a.isEmpty
        case .imageOcclusion:
            return occlusionPayload.isValid
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                cardKindPickerSection

                if editingNodeID == nil {
                    targetDeckSection
                }

                cardFieldsSection

                cardBottomMetaSection

                if editingNodeID == nil {
                    Section {
                        Button {
                            saveCard(keepOpenForNext: true)
                        } label: {
                            HStack {
                                Spacer()
                                Label(
                                    savedCountInSession > 0
                                        ? "保存并继续添加下一张（已连建 \(savedCountInSession) 张）"
                                        : "保存并继续添加下一张",
                                    systemImage: "plus.rectangle.on.rectangle"
                                )
                                .font(.subheadline.weight(.semibold))
                                Spacer()
                            }
                        }
                        .disabled(!canSave)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(editingNodeID == nil ? "新建卡片" : "编辑卡片")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveCard(keepOpenForNext: false)
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
            .onAppear(perform: hydrateInitialState)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 500)
        #endif
    }

    // MARK: - Sections

    private var cardKindPickerSection: some View {
        Section("卡片题型") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(StandaloneCardKind.allCases, id: \.self) { item in
                        let isSelected = kind == item
                        Button {
                            withAnimation(.snappy(duration: 0.18)) {
                                kind = item
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.systemImage)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(isSelected ? Theme.monoOnInk(colorScheme) : Color.primary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(
                                        isSelected
                                            ? Theme.monoInk(colorScheme)
                                            : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.07)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
        }
    }

    private var targetDeckSection: some View {
        Section("所属卡片牌组") {
            if !standaloneDecks.isEmpty {
                Toggle("新建独立卡片牌组", isOn: $isCreatingNewDeck)
            }

            if isCreatingNewDeck || standaloneDecks.isEmpty {
                softTextField("输入新卡片牌组名称", text: $newDeckTitle)
            } else {
                Picker("存入牌组", selection: $selectedDeckID) {
                    ForEach(standaloneDecks) { deck in
                        if let id = deck.id {
                            Text(deck.title).tag(Optional(id))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var cardFieldsSection: some View {
        switch kind {
        case .qa:
            qaFields
        case .cloze:
            clozeFields
        case .multipleChoice:
            multipleChoiceFields
        case .singleSided:
            singleSidedFields
        case .vocabulary:
            vocabularyFields
        case .imageOcclusion:
            imageOcclusionFields
        }
    }

    private var imageOcclusionFields: some View {
        Group {
            Section("标题（选填）") {
                softTextField("请输入标题", text: $prompt)
            }
            Section("图片与遮挡框") {
                ImageOcclusionEditorView(payload: $occlusionPayload)
            }
        }
    }

    private var qaFields: some View {
        Group {
            Section("问题") {
                softTextField("请输入问题", text: $prompt, axis: .vertical)
                    .lineLimit(3...8)
            }
            Section("答案") {
                softTextField("请输入答案", text: $answer, axis: .vertical)
                    .lineLimit(4...10)
            }
        }
    }

    private var clozeFields: some View {
        Section {
            softTextField("请输入填空内容（例如：{{c1::答案}}）", text: $prompt, axis: .vertical)
                .lineLimit(4...9)

            HStack(spacing: 10) {
                Button {
                    appendClozeToken(index: max(1, nextClozeNumber))
                    nextClozeNumber += 1
                } label: {
                    Label("插入新挖空 c\(nextClozeNumber)", systemImage: "curlybraces")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    let sameIdx = max(1, nextClozeNumber - 1)
                    appendClozeToken(index: sameIdx)
                } label: {
                    Label("同组挖空 c\(max(1, nextClozeNumber - 1))", systemImage: "plus.square.on.square")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }
        } header: {
            Text("填空正文")
        } footer: {
            if ClozeParser.containsCloze(prompt) {
                Text("预览：\(ClozeRenderer.plainText(prompt))")
            }
        }
    }

    private var multipleChoiceFields: some View {
        Group {
            Section("问题") {
                softTextField("请输入题干", text: $prompt, axis: .vertical)
                    .lineLimit(3...8)
                Toggle("多选题", isOn: $allowsMultipleSelection)
                    .onChange(of: allowsMultipleSelection) { _, isMulti in
                        if !isMulti {
                            var foundFirst = false
                            for idx in options.indices {
                                if options[idx].isCorrect {
                                    if foundFirst {
                                        options[idx].isCorrect = false
                                    } else {
                                        foundFirst = true
                                    }
                                }
                            }
                            if !foundFirst && !options.isEmpty {
                                options[0].isCorrect = true
                            }
                        }
                    }
            }

            Section("选项（点击左侧标记正确答案）") {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    HStack(spacing: 10) {
                        Button {
                            toggleCorrectOption(at: index)
                        } label: {
                            HStack(spacing: 5) {
                                Image(
                                    systemName: option.isCorrect
                                        ? (allowsMultipleSelection ? "checkmark.square.fill" : "checkmark.circle.fill")
                                        : (allowsMultipleSelection ? "square" : "circle")
                                )
                                .foregroundStyle(option.isCorrect ? Color.green : Color.secondary)
                                .font(.title3)

                                Text(StandaloneCardPayload.optionLetter(index))
                                    .font(.subheadline.weight(.bold).monospaced())
                                    .foregroundStyle(option.isCorrect ? Color.green : Color.secondary)
                            }
                        }
                        .buttonStyle(.plain)

                        softTextField(
                            "请输入选项 \(StandaloneCardPayload.optionLetter(index))",
                            text: Binding(
                                get: { options[index].text },
                                set: { options[index].text = $0 }
                            ),
                            axis: .vertical
                        )
                        .lineLimit(1...3)

                        if options.count > 2 {
                            Button(role: .destructive) {
                                options.remove(at: index)
                                ensureValidChoiceSelection()
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if options.count < 6 {
                    Button {
                        options.append(StandaloneChoiceOption(text: "", isCorrect: false))
                    } label: {
                        Label("添加选项 \(StandaloneCardPayload.optionLetter(options.count))", systemImage: "plus.circle")
                    }
                }
            }
        }
    }

    private var singleSidedFields: some View {
        Section("内容") {
            softTextField("请输入标题（选填）", text: $prompt)
            softTextField("请输入内容", text: $answer, axis: .vertical)
                .lineLimit(5...12)
        }
    }

    private var vocabularyFields: some View {
        Group {
            Section("单词") {
                HStack(spacing: 10) {
                    softTextField("请输入单词或词组", text: $prompt)
                        .font(.headline)
                    Button {
                        let word = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !word.isEmpty {
                            SpeechManager.shared.speak(word)
                        }
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("试听发音")
                }

                softTextField("请输入音标（选填）", text: $phonetic)
            }

            Section("释义") {
                softTextField("请输入词性与释义", text: $answer, axis: .vertical)
                    .lineLimit(2...6)
            }

            Section("例句（选填）") {
                softTextField("请输入例句", text: $exampleSentence, axis: .vertical)
                    .lineLimit(2...4)
                softTextField("请输入译文", text: $exampleTranslation, axis: .vertical)
                    .lineLimit(2...4)
            }
        }
    }

    /// Bottom meta bar: `+ 添加标签` dashed pill + removable chips on the left, `☆` star & `⚑` flag on the right.
    private var cardBottomMetaSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            Button {
                                withAnimation(.snappy(duration: 0.16)) {
                                    isAddingTag.toggle()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("添加标签")
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .strokeBorder(
                                            Color.secondary.opacity(0.45),
                                            style: StrokeStyle(lineWidth: 1, dash: [3.5, 2.5])
                                        )
                                )
                            }
                            .buttonStyle(.plain)

                            ForEach(tags, id: \.self) { tag in
                                HStack(spacing: 4) {
                                    Text("#\(tag)")
                                        .font(.caption.weight(.medium))
                                    Button {
                                        tags.removeAll { $0 == tag }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .foregroundStyle(Color.primary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.07))
                                )
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    // Star button
                    Button {
                        isStarred.toggle()
                        Haptics.softTap(enabled: app.preferences.enableHaptics)
                    } label: {
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(isStarred ? Color.orange : Color.secondary)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .help(isStarred ? "取消收藏" : "收藏卡片")

                    // Flag picker menu
                    Menu {
                        ForEach(CardFlag.allCases, id: \.self) { flag in
                            Button {
                                selectedFlag = flag
                            } label: {
                                Label(
                                    selectedFlag == flag ? "✓ \(flag.title)" : flag.title,
                                    systemImage: flag == .none ? "flag.slash" : "flag.fill"
                                )
                            }
                        }
                    } label: {
                        Image(systemName: selectedFlag == .none ? "flag" : "flag.fill")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(selectedFlag == .none ? Color.secondary : selectedFlag.color)
                            .frame(width: 30, height: 30)
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help("设置旗标")
                }

                if isAddingTag {
                    HStack(spacing: 8) {
                        softTextField("输入标签名称（空格可分隔多个）", text: $newTagDraft)
                            .onSubmit(commitTagDraft)

                        Button("添加", action: commitTagDraft)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Helpers & Persistence

    private func softTextField(_ placeholder: String, text: Binding<String>, axis: Axis = .horizontal) -> some View {
        TextField(
            "",
            text: text,
            prompt: Text(placeholder).foregroundStyle(Color.secondary.opacity(0.45)),
            axis: axis
        )
    }

    private func commitTagDraft() {
        let parsed = newTagDraft
            .components(separatedBy: CharacterSet(charactersIn: " ,，;；\n\t"))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for item in parsed where !tags.contains(item) {
            tags.append(item)
        }
        newTagDraft = ""
        isAddingTag = false
    }

    private func hydrateInitialState() {
        if let payload = initialPayload {
            kind = payload.kind
            prompt = payload.prompt
            answer = payload.answer
            explanation = payload.explanation
            options = payload.options.isEmpty ? StandaloneCardPayload.defaultOptions() : payload.options
            allowsMultipleSelection = payload.allowsMultipleSelection
            phonetic = payload.phonetic
            exampleSentence = payload.exampleSentence
            exampleTranslation = payload.exampleTranslation
            tags = payload.tags
            occlusionPayload = payload.occlusion ?? ImageOcclusionPayload()
            let maxCloze = ClozeParser.indices(in: payload.prompt).max() ?? 0
            nextClozeNumber = maxCloze + 1
            if let editingNodeID, let meta = try? app.review.cardMetadata(forNode: editingNodeID) {
                isStarred = meta.isStarred
                selectedFlag = meta.flag
            }
            return
        }

        if let initialDeckID, standaloneDecks.contains(where: { $0.id == initialDeckID }) {
            selectedDeckID = initialDeckID
            isCreatingNewDeck = false
        } else if let firstDeckID = standaloneDecks.first?.id {
            selectedDeckID = firstDeckID
            isCreatingNewDeck = false
        } else {
            isCreatingNewDeck = true
            newDeckTitle = "我的卡片牌组"
        }
    }

    private func appendClozeToken(index: Int) {
        let token = "{{c\(index)::填空内容}}"
        if prompt.isEmpty || prompt.hasSuffix(" ") || prompt.hasSuffix("\n") {
            prompt += token
        } else {
            prompt += " " + token
        }
    }

    private func toggleCorrectOption(at index: Int) {
        guard options.indices.contains(index) else { return }
        if allowsMultipleSelection {
            options[index].isCorrect.toggle()
        } else {
            for idx in options.indices {
                options[idx].isCorrect = (idx == index)
            }
        }
    }

    private func ensureValidChoiceSelection() {
        if !allowsMultipleSelection && !options.contains(where: \.isCorrect), !options.isEmpty {
            options[0].isCorrect = true
        }
    }

    private func buildPayload() -> StandaloneCardPayload {
        if !newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitTagDraft()
        }
        let cleanedOptions = options
            .map { StandaloneChoiceOption(id: $0.id, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), isCorrect: $0.isCorrect) }
            .filter { !$0.text.isEmpty }

        return StandaloneCardPayload(
            kind: kind,
            prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            answer: answer.trimmingCharacters(in: .whitespacesAndNewlines),
            explanation: explanation.trimmingCharacters(in: .whitespacesAndNewlines),
            options: kind == .multipleChoice ? cleanedOptions : [],
            allowsMultipleSelection: kind == .multipleChoice ? allowsMultipleSelection : false,
            phonetic: kind == .vocabulary ? phonetic.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            exampleSentence: kind == .vocabulary ? exampleSentence.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            exampleTranslation: kind == .vocabulary ? exampleTranslation.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            tags: tags,
            occlusion: kind == .imageOcclusion ? occlusionPayload : nil
        )
    }

    private func saveCard(keepOpenForNext: Bool) {
        let payload = buildPayload()
        do {
            if let editingNodeID {
                _ = try app.outline.updateStandaloneCard(
                    nodeID: editingNodeID,
                    payload: payload,
                    isStarred: isStarred,
                    flag: selectedFlag
                )
                app.info("卡片已更新")
                onSaved?()
                dismiss()
                return
            }

            let useNewDeck = isCreatingNewDeck || standaloneDecks.isEmpty
            let result = try app.outline.createStandaloneCard(
                deckID: useNewDeck ? nil : selectedDeckID,
                newDeckTitle: useNewDeck ? newDeckTitle : nil,
                folderID: initialFolderID,
                payload: payload,
                isStarred: isStarred,
                flag: selectedFlag
            )
            onSaved?()
            if keepOpenForNext {
                savedCountInSession += 1
                selectedDeckID = result.deck.id
                isCreatingNewDeck = false
                resetFieldsForNextCard()
                Haptics.softTap(enabled: app.preferences.enableHaptics)
            } else {
                app.info("已添加「\(kind.title)」至牌组「\(result.deck.title)」")
                dismiss()
            }
        } catch {
            app.show(error)
        }
    }

    private func resetFieldsForNextCard() {
        prompt = ""
        answer = ""
        explanation = ""
        options = StandaloneCardPayload.defaultOptions()
        phonetic = ""
        exampleSentence = ""
        exampleTranslation = ""
        isStarred = false
        selectedFlag = .none
        occlusionPayload = ImageOcclusionPayload()
        nextClozeNumber = 1
    }
}
