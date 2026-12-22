import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Unified Apple-native Settings view: works both as the 4th app tab ("设置")
/// across iOS / iPadOS / macOS and in the macOS `⌘,` Settings scene.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    var embeddedInTab = false

    var body: some View {
        #if os(macOS)
        if embeddedInTab {
            ScrollView {
                Form {
                    AppearanceAndMapSection()
                    CardsAndReviewSection()
                    FlagNamesSection()
                    FSRSAdvancedSection()
                    SyncSettingsSection()
                    UpdateSettingsSection()
                    DataSettingsSection()
                    ShortcutsGuideSection()
                    AboutSection()
                }
                .formStyle(.grouped)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .background(Theme.groupedBackground)
            .navigationTitle("设置")
        } else {
            TabView {
                Form {
                    AppearanceAndMapSection()
                    ShortcutsGuideSection()
                }
                .formStyle(.grouped)
                .tabItem { Label("通用与导图", systemImage: "point.3.connected.trianglepath.dotted") }

                Form {
                    CardsAndReviewSection()
                    FlagNamesSection()
                    FSRSAdvancedSection()
                }
                .formStyle(.grouped)
                .tabItem { Label("卡片与复习", systemImage: "rectangle.stack") }

                Form {
                    SyncSettingsSection()
                    UpdateSettingsSection()
                }
                .formStyle(.grouped)
                .tabItem { Label("同步与更新", systemImage: "arrow.triangle.2.circlepath") }

                Form {
                    DataSettingsSection()
                    AboutSection()
                }
                .formStyle(.grouped)
                .tabItem { Label("数据与关于", systemImage: "externaldrive") }
            }
            .frame(width: 580, height: 600)
        }
        #else
        Form {
            AppearanceAndMapSection()
            CardsAndReviewSection()
            Section("分类与高阶算法") {
                NavigationLink {
                    Form { FlagNamesSection() }
                        .navigationTitle("分类旗标名称")
                } label: {
                    Label("自定义分类旗标", systemImage: "flag.fill")
                }
                NavigationLink {
                    Form { FSRSAdvancedSection() }
                        .navigationTitle("FSRS-5 算法参数")
                } label: {
                    Label("FSRS-5 记忆算法参数", systemImage: "brain")
                }
                NavigationLink {
                    Form { ShortcutsGuideSection() }
                        .navigationTitle("键盘快捷键")
                } label: {
                    Label("键盘快捷键一览", systemImage: "keyboard")
                }
            }
            SyncSettingsSection()
            UpdateSettingsSection()
            DataSettingsSection()
            AboutSection()
        }
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 80) }
        .navigationTitle("设置")
        #endif
    }
}

// MARK: - 1. Appearance & Mind Map Defaults

struct AppearanceAndMapSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var prefs = app.preferences
        Section {
            Picker("外观模式", selection: $prefs.appearance) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Picker("打开文档默认视图", selection: $prefs.defaultViewMode) {
                Text("思维导图").tag(DocumentViewMode.mindMap)
                Text("大纲").tag(DocumentViewMode.outline)
                Text("左右分屏（Mac / iPad）").tag(DocumentViewMode.split)
            }
            Toggle("导图画布显示点阵网格", isOn: $prefs.showCanvasGrid)
        } header: {
            Text("外观与视图")
        }

        Section {
            Picker("默认导图结构", selection: $prefs.defaultMapStructure) {
                ForEach(MapStructure.allCases, id: \.self) { s in
                    Text(s.title).tag(s)
                }
            }
            Picker("默认配色主题", selection: $prefs.defaultMapTheme) {
                ForEach(MapTheme.allCases, id: \.self) { t in
                    Label {
                        Text(t.title)
                    } icon: {
                        t.swatchImage
                    }
                    .tag(t)
                }
            }
            Picker("默认分支连线", selection: $prefs.defaultMapEdge) {
                ForEach(MapEdgeStyle.allCases, id: \.self) { e in
                    Text(e.title).tag(e)
                }
            }
        } header: {
            Text("新建思维导图默认样式")
        } footer: {
            Text("新建文档会自动采用上述样式；已有文档可在导图右上角调色盘按钮中单独切换。")
        }
    }
}

// MARK: - 2. Cards & 3-Option Review

struct CardsAndReviewSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var prefs = app.preferences
        Section {
            Stepper(value: $prefs.defaultDailyNewLimit, in: 0...200, step: 5) {
                LabeledContent("每日新卡默认上限", value: "\(prefs.defaultDailyNewLimit) 张")
            }
            if !app.library.documents.isEmpty {
                Button("将 \(prefs.defaultDailyNewLimit) 张/天应用到所有现有文档") {
                    app.perform {
                        try app.outline.setAllDailyNewLimits(prefs.defaultDailyNewLimit)
                        app.info("已更新全部文档的每日新卡上限")
                    }
                }
            }
            Picker("「困难」选项排期策略", selection: $prefs.hardTriggersRelearn) {
                Text("重新学习（短期重现巩固，推荐）").tag(true)
                Text("缩短下次间隔（不进入重学）").tag(false)
            }
            Toggle("在选项上显示下次复习时间", isOn: $prefs.showIntervalPreview)
            #if os(iOS)
            Toggle("复习评分触觉反馈", isOn: $prefs.enableHaptics)
            #endif
        } header: {
            Text("卡片与复习")
        } footer: {
            Text("复习界面提供「困难、一般、简单」三档选项；点击右上角「熟悉」可将已完全掌握的卡片移出后续复习排期。")
        }
    }
}

// MARK: - 3. Category Flag Names

struct FlagNamesSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            ForEach(CardFlag.palette, id: \.self) { flag in
                HStack(spacing: 10) {
                    Image(systemName: "flag.fill")
                        .foregroundStyle(flag.color)
                        .frame(width: 20)
                    Text(flag.colorName)
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .leading)
                    TextField(
                        flag.defaultName,
                        text: Binding(
                            get: { app.preferences.flagName(flag) },
                            set: { app.preferences.setFlagName($0, for: flag) }
                        )
                    )
                    .multilineTextAlignment(.trailing)
                }
            }
            Button("恢复默认分类名称") {
                app.preferences.resetFlagNames()
                app.info("已恢复默认旗标名称")
            }
        } header: {
            Text("分类旗标名称")
        } footer: {
            Text("7 种颜色旗标与 Anki 旗标编号（1–7）完全互通，导出 .apkg 时保留旗标颜色。")
        }
    }
}

// MARK: - 4. FSRS-5 Advanced Parameters

struct FSRSAdvancedSection: View {
    @Environment(AppModel.self) private var app
    @State private var parameters = FSRSParameters.default
    @State private var rolloverHour = 4
    @State private var learningSteps = ""
    @State private var relearningSteps = ""
    @State private var loaded = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("目标记忆保持率") {
                    Text(parameters.desiredRetention.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                }
                Slider(value: $parameters.desiredRetention, in: 0.70...0.97, step: 0.01) {
                    Text("目标记忆保持率")
                }
                .labelsHidden()
                Text("越高复习越频繁。推荐范围 85%–92%。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Stepper(value: $parameters.maximumInterval, in: 30...36_500, step: 30) {
                LabeledContent("最大间隔", value: "\(parameters.maximumInterval) 天")
            }
            Toggle("间隔随机扰动（Fuzz）", isOn: $parameters.enableFuzz)
            Toggle("短期学习步进", isOn: $parameters.enableShortTerm)
            if parameters.enableShortTerm {
                TextField("学习步进", text: $learningSteps, prompt: Text("1m 10m"))
                TextField("重学步进", text: $relearningSteps, prompt: Text("10m"))
            }
            Picker("新的一天开始于", selection: $rolloverHour) {
                ForEach(0..<24, id: \.self) { h in Text("\(h):00").tag(h) }
            }
            HStack {
                Button("恢复默认") {
                    parameters = .default
                    rolloverHour = 4
                    syncStepFields()
                }
                Spacer()
                Button("保存算法设置") { apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isDirty)
            }
        } header: {
            Text("FSRS-5 记忆算法参数")
        } footer: {
            Text("使用 FSRS-5 标准参数权重；调整后仅对后续复习生效。")
        }
        .task {
            guard !loaded, app.database != nil else { return }
            parameters = app.settings.fsrsParameters()
            rolloverHour = app.settings.rolloverHour()
            syncStepFields()
            loaded = true
        }
    }

    private var stored: (FSRSParameters, Int) {
        guard app.database != nil else { return (.default, 4) }
        return (app.settings.fsrsParameters(), app.settings.rolloverHour())
    }

    private var edited: FSRSParameters {
        var p = parameters
        if let steps = StepFormatter.parse(learningSteps) { p.learningSteps = steps }
        if let steps = StepFormatter.parse(relearningSteps) { p.relearningSteps = steps }
        p.desiredRetention = (p.desiredRetention * 100).rounded() / 100
        return p
    }

    private var isDirty: Bool { stored.0 != edited || stored.1 != rolloverHour }

    private func syncStepFields() {
        learningSteps = StepFormatter.format(parameters.learningSteps)
        relearningSteps = StepFormatter.format(parameters.relearningSteps)
    }

    private func apply() {
        let p = edited
        app.perform {
            let validated = try FSRSParameters(
                weights: p.weights, desiredRetention: p.desiredRetention, maximumInterval: p.maximumInterval,
                enableFuzz: p.enableFuzz, enableShortTerm: p.enableShortTerm,
                learningSteps: p.learningSteps, relearningSteps: p.relearningSteps
            )
            try app.settings.set(validated, for: .fsrsParameters)
            try app.settings.set(rolloverHour, for: .rolloverHour)
            parameters = validated
            syncStepFields()
            app.reloadSettings()
            app.info("FSRS 算法设置已保存")
        }
    }
}

/// `"1m 10m 1h 1d"` ⇄ `[60, 600, 3600, 86400]`.
enum StepFormatter {
    static func parse(_ text: String) -> [TimeInterval]? {
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" })
        if tokens.isEmpty { return [] }
        var result: [TimeInterval] = []
        for token in tokens {
            var t = token.lowercased()
            let unit: TimeInterval
            switch t.last {
            case "s": unit = 1; t.removeLast()
            case "m": unit = 60; t.removeLast()
            case "h": unit = 3600; t.removeLast()
            case "d": unit = 86_400; t.removeLast()
            default: unit = 60
            }
            guard let value = Double(t), value > 0 else { return nil }
            result.append(value * unit)
        }
        return result
    }

    static func format(_ steps: [TimeInterval]) -> String {
        steps.map { s in
            if s >= 86_400, s.truncatingRemainder(dividingBy: 86_400) == 0 { return "\(Int(s / 86_400))d" }
            if s >= 3600, s.truncatingRemainder(dividingBy: 3600) == 0 { return "\(Int(s / 3600))h" }
            if s >= 60, s.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(s / 60))m" }
            return "\(Int(s))s"
        }.joined(separator: " ")
    }
}

// MARK: - 5. iCloud Sync

struct SyncSettingsSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let cloud = app.cloud
        Section {
            Toggle("通过 iCloud 同步", isOn: Binding(get: { cloud.isEnabled }, set: { cloud.setEnabled($0) }))
                .disabled(!CloudSyncController.isCapable)
            LabeledContent("同步状态") {
                HStack(spacing: 6) {
                    if case .syncing = cloud.status { ProgressView().controlSize(.small) }
                    Text(cloud.status.label).foregroundStyle(cloud.status.isError ? .red : .secondary)
                }
            }
            if CloudSyncController.isCapable, cloud.isEnabled {
                Button("立即同步") { Task { await cloud.syncNow() } }
            }
        } header: {
            Text("iCloud 同步")
        } footer: {
            Text(CloudSyncController.isCapable
                 ? "通过 Apple iCloud 私有数据库在 Mac、iPhone、iPad 间同步导图、卡片属性与复习记录，不经过第三方服务器。"
                 : "当前构建未使用付费 Apple 开发者账号签名，系统限制访问 CloudKit。使用开发者账号签名构建后此开关自动启用。")
        }
    }
}

// MARK: - 6. Software Update

struct UpdateSettingsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var updater = app.updater
        Section {
            LabeledContent("当前版本", value: "\(updater.currentVersion) (\(updater.currentBuild))")
            Toggle("自动检查更新", isOn: $updater.automaticallyChecks)
            switch updater.state {
            case .idle, .upToDate, .failed:
                HStack {
                    Button("检查更新") { Task { await updater.check() } }
                    Spacer()
                    statusText(updater)
                }
            case .checking:
                HStack { ProgressView().controlSize(.small); Text("正在检查…").foregroundStyle(.secondary) }
            case .available(let release):
                availableView(release, updater: updater)
            case .downloading(let fraction):
                VStack(alignment: .leading) {
                    Text("正在下载新版本…")
                    ProgressView(value: fraction)
                }
            case .installing:
                HStack { ProgressView().controlSize(.small); Text("正在安装，应用将自动重启…") }
            }
        } header: {
            Text("软件更新")
        } footer: {
            Text("仅在检查更新时访问 GitHub Releases（api.github.com），绝不上传任何用户数据。")
        }
    }

    @ViewBuilder
    private func statusText(_ updater: UpdateChecker) -> some View {
        switch updater.state {
        case .upToDate: Text("已是最新版本").foregroundStyle(.secondary)
        case .failed(let message): Text(message).foregroundStyle(.red).lineLimit(2)
        default:
            if let last = updater.lastCheck {
                Text("上次检查 \(last.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func availableView(_ release: ReleaseInfo, updater: UpdateChecker) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("发现新版本 \(release.version)", systemImage: "sparkles")
                .font(.headline)
                .foregroundStyle(Color.accentColor)
            if !release.notes.isEmpty {
                ScrollView {
                    Text(LocalizedStringKey(release.notes))
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 160)
            }
            HStack {
                #if os(macOS)
                Button("下载并安装") { Task { await updater.installUpdate(release) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(release.macArchiveURL == nil)
                #else
                Button("在 AltStore 中更新") { openURL(UpdateChecker.altStoreAddSourceURL) }
                    .buttonStyle(.borderedProminent)
                if let ipa = release.iosPackageURL {
                    Button("下载 IPA") { openURL(ipa) }
                }
                #endif
                Button("发布说明") { openURL(release.pageURL) }
                Spacer()
                Button("跳过此版本") { updater.skip(release) }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 7. Data & Backup

struct DataSettingsSection: View {
    @Environment(AppModel.self) private var app
    @State private var confirmSample = false

    var body: some View {
        @Bindable var transfer = app.transfer
        Section {
            Button("导入思维导图") {
                app.transfer.beginMindMapImport(intoFolder: nil)
            }
            Button("导入 Anki 牌组") { app.transfer.beginImport(into: nil) }
            Button("导出全库备份为 Anki 牌组…") {
                app.transfer.beginExport(documentIDs: app.library.documents.compactMap(\.id))
            }
            Toggle("导入 .apkg 时重置学习进度", isOn: $transfer.importOptions.resetScheduling)
            Toggle("子牌组转为导图内章节", isOn: $transfer.importOptions.groupSubdecksAsChapters)
            Picker("重复笔记处理", selection: $transfer.importOptions.duplicatePolicy) {
                Text("更新已有节点").tag(ApkgImportOptions.DuplicatePolicy.update)
                Text("跳过").tag(ApkgImportOptions.DuplicatePolicy.skip)
            }
            Toggle("导出时包含复习排期与旗标", isOn: $transfer.exportOptions.includeScheduling)
            Toggle("导出时包含媒体文件", isOn: $transfer.exportOptions.includeMedia)
        } header: {
            Text("多格式导图导入、Anki 互通与本地备份")
        } footer: {
            Text("支持 XMind、OPML、FreeMind、Markdown、AI 树状文本一键生成导图，并原生兼容 Anki 2.0 / 2.1 / 2.1.50+（zstd）全部 .apkg 规范。")
        }

        Section("资料库维护") {
            Button("重新添加内置示例导图") { confirmSample = true }
            #if os(macOS)
            Button("在访达中显示本地数据库") {
                if let dir = try? AppPaths.databaseDirectory() {
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
            }
            #endif
        }
        .confirmationDialog("在「示例」文件夹中重新添加示例导图文档？", isPresented: $confirmSample, titleVisibility: .visible) {
            Button("添加") {
                app.perform {
                    try app.database?.writer.write { db in try SampleLibrary.install(db) }
                    app.info("已添加示例导图")
                }
            }
        }
    }
}

// MARK: - 8. Keyboard Shortcuts Reference

struct ShortcutsGuideSection: View {
    private let items: [(String, String)] = [
        ("切换四个主页面", "⌘1 · ⌘2 · ⌘3 · ⌘4"),
        ("新建思维导图", "⌘N"),
        ("添加子主题 / 同级主题", "Tab / Return"),
        ("节点一键制卡（含下属分支）", "⌘K"),
        ("选中文字挖空", "⌘⇧C"),
        ("节点备注编辑", "⇧Return"),
        ("节点折叠 / 展开", "⌘."),
        ("标记节点完成", "⌘Return"),
        ("复习翻面 / 评为「一般」", "Space"),
        ("复习选择「困难 / 一般 / 简单」", "1 / 2 / 3"),
        ("复习中收藏 / 标为熟悉", "S / F"),
        ("复习中展开导图脉络 / 编辑", "M / E"),
    ]

    var body: some View {
        Section("键盘快捷键（Mac / iPad 妙控键盘）") {
            ForEach(items, id: \.0) { label, keys in
                LabeledContent(label) {
                    Text(keys)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - 9. About

struct AboutSection: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Section("关于") {
            HStack(spacing: 12) {
                Image(colorScheme == .dark ? "DockIconDark" : "DockIconLight")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Memtree")
                        .font(.headline)
                    Text("深浅色图标自动切换 · 在结构中理解，在脉络中记忆")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
            LabeledContent("本地存储架构", value: "SQLite · Schema v\(MindAnkiCoreInfo.schemaVersion)")
            LabeledContent("间隔重复引擎", value: "FSRS-5")
            Link("GitHub · Anymoice/Memtree", destination: URL(string: "https://github.com/Anymoice/Memtree")!)
        }
    }
}

extension CloudSyncController.Status {
    var label: String {
        switch self {
        case .unavailable(let reason): reason
        case .disabled: "未开启"
        case .starting: "正在连接 iCloud…"
        case .syncing: "正在同步…"
        case .idle(let date?): "已同步 · \(date.formatted(.relative(presentation: .named)))"
        case .idle(nil): "已开启"
        case .failed(let message): message
        }
    }

    var isError: Bool {
        if case .failed = self { return true }
        return false
    }
}
