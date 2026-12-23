import MindAnkiCore
import SwiftUI

/// Pure standalone flashcard creator & editor (`isCardDeck == true` decks only).
/// Strict architectural boundary: cards created here NEVER generate or link to a Mind Map;
/// only cards created inside a Mind Map document link to Mind Map nodes.
struct StandaloneCardCreatorSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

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
    @State private var tagsInput = ""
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

                tagsSection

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
        .frame(minWidth: 540, idealWidth: 600, minHeight: 560, idealHeight: 660)
        #endif
    }

    // MARK: - Sections

    private var cardKindPickerSection: some View {
        Section {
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
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.07))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
        } header: {
            Text("预设卡片题型")
        } footer: {
            Text(kind.subtitle + " · 独立卡片仅存入卡片牌组，不生成思维导图。")
        }
    }

    private var targetDeckSection: some View {
        Section("所属卡片牌组") {
            if !standaloneDecks.isEmpty {
                Toggle("新建独立卡片牌组", isOn: $isCreatingNewDeck)
            }

            if isCreatingNewDeck || standaloneDecks.isEmpty {
                TextField("输入新卡片牌组名称（如：英语高频词、专业课考点）", text: $newDeckTitle)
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
            Section("卡片标题（选填）") {
                TextField("例如：心脏主要血管解剖图", text: $prompt)
            }
            Section("图片与遮挡框") {
                ImageOcclusionEditorView(payload: $occlusionPayload)
            }
            Section("补充解析（选填）") {
                TextField("翻面后显示的文字说明或助记…", text: $explanation, axis: .vertical)
                    .lineLimit(2...6)
            }
        }
    }

    private var qaFields: some View {
        Group {
            Section("正面 · 问题") {
                TextField("输入提问内容…", text: $prompt, axis: .vertical)
                    .lineLimit(3...8)
            }
            Section("背面 · 答案") {
                TextField("输入标准答案…", text: $answer, axis: .vertical)
                    .lineLimit(4...10)
            }
            Section("补充解析（选填）") {
                TextField("解题思路、易错点或出处…", text: $explanation, axis: .vertical)
                    .lineLimit(2...6)
            }
        }
    }

    private var clozeFields: some View {
        Group {
            Section {
                TextField("例如：记忆遗忘曲线最早由心理学家 {{c1::艾宾浩斯}} 提出。", text: $prompt, axis: .vertical)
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
                } else {
                    Text("请至少包含一处 `{{c1::答案}}` 或 `{{c1::答案::提示}}` 格式的挖空。")
                }
            }

            Section("背面补充解析（选填）") {
                TextField("输入整句解析或拓展备注…", text: $explanation, axis: .vertical)
                    .lineLimit(2...6)
            }
        }
    }

    private var multipleChoiceFields: some View {
        Group {
            Section("题干") {
                TextField("输入选择题题干…", text: $prompt, axis: .vertical)
                    .lineLimit(3...8)
                Toggle("多选题（允许多个正确选项）", isOn: $allowsMultipleSelection)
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

            Section {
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

                        TextField(
                            "选项 \(StandaloneCardPayload.optionLetter(index)) 内容",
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
            } header: {
                Text("选项列表（点选左侧字母标记正确答案）")
            }

            Section("答案解析（选填）") {
                TextField("解释正确选项与干扰项原因…", text: $explanation, axis: .vertical)
                    .lineLimit(2...6)
            }
        }
    }

    private var singleSidedFields: some View {
        Group {
            Section {
                TextField("卡片标题 / 核心概念（选填）", text: $prompt)
                TextField("输入知识点正文、摘录、公式或记忆口诀…", text: $answer, axis: .vertical)
                    .lineLimit(5...12)
            } header: {
                Text("单面卡内容")
            } footer: {
                Text("单面卡在复习时无需翻转，直接完整展示全部内容供通读与记忆评分。")
            }

            Section("备注或出处（选填）") {
                TextField("章节来源或延伸说明…", text: $explanation, axis: .vertical)
                    .lineLimit(2...5)
            }
        }
    }

    private var vocabularyFields: some View {
        Group {
            Section("词条与读音") {
                HStack(spacing: 10) {
                    TextField("单词或词组（如：ephemeral）", text: $prompt)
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

                TextField("音标（选填，如：/ɪˈfem.ər.əl/）", text: $phonetic)
            }

            Section("词性与释义") {
                TextField("例如：adj. 短暂的；朝生暮死的", text: $answer, axis: .vertical)
                    .lineLimit(2...6)
            }

            Section("例句与助记（选填）") {
                TextField("原版例句…", text: $exampleSentence, axis: .vertical)
                    .lineLimit(2...4)
                TextField("例句译文…", text: $exampleTranslation, axis: .vertical)
                    .lineLimit(2...4)
                TextField("词根词缀 / 联想助记 / 近反义词…", text: $explanation, axis: .vertical)
                    .lineLimit(2...4)
            }
        }
    }

    private var tagsSection: some View {
        Section("标签（选填）") {
            TextField("多个标签用空格分隔，如：考研 高频 易错", text: $tagsInput)
        }
    }

    // MARK: - Helpers & Persistence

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
            tagsInput = payload.tags.joined(separator: " ")
            occlusionPayload = payload.occlusion ?? ImageOcclusionPayload()
            let maxCloze = ClozeParser.indices(in: payload.prompt).max() ?? 0
            nextClozeNumber = maxCloze + 1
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

    private func parsedTags() -> [String] {
        tagsInput
            .components(separatedBy: CharacterSet(charactersIn: " ,，;；\n\t"))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func buildPayload() -> StandaloneCardPayload {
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
            tags: parsedTags(),
            occlusion: kind == .imageOcclusion ? occlusionPayload : nil
        )
    }

    private func saveCard(keepOpenForNext: Bool) {
        let payload = buildPayload()
        do {
            if let editingNodeID {
                _ = try app.outline.updateStandaloneCard(nodeID: editingNodeID, payload: payload)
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
                payload: payload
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
        occlusionPayload = ImageOcclusionPayload()
        nextClozeNumber = 1
    }
}
