import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Settings (macOS Settings scene ⌘, · iPad sidebar · iPhone "统计与管理").
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        #if os(macOS)
        TabView {
            Form { EditorSettingsSection() }
                .formStyle(.grouped)
                .tabItem { Label("编辑", systemImage: "point.3.connected.trianglepath.dotted") }
            Form { ReviewSettingsSection() }
                .formStyle(.grouped)
                .tabItem { Label("复习", systemImage: "brain") }
            Form { SyncSettingsSection(); UpdateSettingsSection() }
                .formStyle(.grouped)
                .tabItem { Label("同步与更新", systemImage: "arrow.triangle.2.circlepath") }
            Form { DataSettingsSection(); AboutSection() }
                .formStyle(.grouped)
                .tabItem { Label("数据", systemImage: "externaldrive") }
        }
        .frame(width: 540, height: 560)
        #else
        Form {
            EditorSettingsSection()
            ReviewSettingsSection()
            SyncSettingsSection()
            UpdateSettingsSection()
            DataSettingsSection()
            AboutSection()
        }
        .navigationTitle("设置")
        #endif
    }
}

// MARK: - Editor

struct EditorSettingsSection: View {
    @AppStorage(DocumentViewMode.defaultsKey) private var defaultView = DocumentViewMode.mindMap.rawValue

    var body: some View {
        Section {
            Picker("打开文档时", selection: $defaultView) {
                Text("思维导图").tag(DocumentViewMode.mindMap.rawValue)
                Text("大纲").tag(DocumentViewMode.outline.rawValue)
                Text("分屏（Mac / iPad）").tag(DocumentViewMode.split.rawValue)
            }
        } header: {
            Text("默认视图")
        } footer: {
            Text("导图的结构、配色与连线按文档分别保存，在导图工具栏「外观」中切换。")
        }
    }
}

// MARK: - Review / FSRS

struct ReviewSettingsSection: View {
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
                Slider(value: $parameters.desiredRetention, in: 0.70...0.97, step: 0.01) { Text("目标记忆保持率") }
                    .labelsHidden()
                Text("越高复习越频繁。Anki / FSRS 推荐 85%–92%。")
                    .font(.caption).foregroundStyle(.secondary)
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
                Button("应用") { apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isDirty)
            }
        } header: {
            Text("复习算法（FSRS-5）")
        } footer: {
            Text("FSRS 权重使用官方默认值 w0…w18；修改仅影响之后的排期。")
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
            app.info("复习设置已保存")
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

// MARK: - iCloud

struct SyncSettingsSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let cloud = app.cloud
        Section {
            Toggle("通过 iCloud 同步", isOn: Binding(get: { cloud.isEnabled }, set: { cloud.setEnabled($0) }))
                .disabled(!CloudSyncController.isCapable)
            LabeledContent("状态") {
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
                 ? "通过你的 iCloud 私有数据库在 Mac、iPhone、iPad 之间同步文档、卡片与复习记录。数据不会经过任何第三方服务器。"
                 : "当前安装包未使用 Apple 开发者账号签名，系统不允许它访问 iCloud。使用开发者账号签名构建后（见 README），此开关即可启用。")
        }
    }
}

// MARK: - Updates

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
            Text("仅在检查更新时访问 GitHub Releases（api.github.com），不上传任何数据。")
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

// MARK: - Data

struct DataSettingsSection: View {
    @Environment(AppModel.self) private var app
    @State private var confirmSample = false

    var body: some View {
        @Bindable var transfer = app.transfer
        Section {
            Button("导入 Anki 牌组 (.apkg)…") { app.transfer.beginImport(into: nil) }
            Button("导出全部文档为 .apkg…") {
                app.transfer.beginExport(documentIDs: app.library.documents.compactMap(\.id))
            }
            Toggle("导入时重置学习进度", isOn: $transfer.importOptions.resetScheduling)
            Toggle("子牌组作为文档内章节", isOn: $transfer.importOptions.groupSubdecksAsChapters)
            Picker("重复笔记", selection: $transfer.importOptions.duplicatePolicy) {
                Text("更新已有节点").tag(ApkgImportOptions.DuplicatePolicy.update)
                Text("跳过").tag(ApkgImportOptions.DuplicatePolicy.skip)
            }
            Toggle("导出时包含复习进度", isOn: $transfer.exportOptions.includeScheduling)
            Toggle("导出时包含媒体文件", isOn: $transfer.exportOptions.includeMedia)
        } header: {
            Text("Anki 互通")
        } footer: {
            Text("支持 Anki 2.0 / 2.1 / 2.1.50+（zstd）全部 .apkg 格式；导出的牌组可直接被 Anki 桌面版、AnkiMobile、AnkiDroid 打开。")
        }
        Section("资料库") {
            Button("重新添加示例文档") { confirmSample = true }
            #if os(macOS)
            Button("在访达中显示数据库") {
                if let dir = try? AppPaths.databaseDirectory() { NSWorkspace.shared.activateFileViewerSelecting([dir]) }
            }
            #endif
        }
        .confirmationDialog("在「示例」文件夹中重新添加两篇示例文档？", isPresented: $confirmSample, titleVisibility: .visible) {
            Button("添加") {
                app.perform {
                    try app.database?.writer.write { db in try SampleLibrary.install(db) }
                    app.info("已添加示例文档")
                }
            }
        }
    }
}

struct AboutSection: View {
    var body: some View {
        Section("关于") {
            LabeledContent("Memtree", value: "在结构中理解，在脉络中记忆")
            LabeledContent("数据库架构", value: "v\(MindAnkiCoreInfo.schemaVersion)")
            LabeledContent("复习算法", value: "FSRS-5")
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
