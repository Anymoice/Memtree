import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct MemtreeApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(model.preferences.appearance.colorScheme)
                .task { model.bootstrap() }
                .onOpenURL { url in open(url) }
                #if os(macOS)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified)
        #endif
        .commands { MemtreeCommands(model: model) }

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(model.preferences.appearance.colorScheme)
        }
        #endif
    }

    /// `.apkg` or mind-map files (`.xmind`, `.opml`, `.mm`, `.md`) opened from Finder / Files / Share Sheet.
    private func open(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        model.bootstrap()
        if ["apkg", "colpkg"].contains(ext) {
            Task { await model.transfer.importFile(url) }
        } else if MindMapImporter.supportedExtensions.contains(ext) {
            Task { await model.transfer.importMindMapFile(url) }
        }
    }
}

/// Menu bar commands (macOS) and hardware-keyboard shortcuts (iPad).
struct MemtreeCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建思维导图") { model.createDocument() }
                .keyboardShortcut("n")
            Button("导入思维导图 / AI 结构识别…") {
                model.transfer.beginMindMapImport(targetDocument: model.selectedDocumentID)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            Button("导入 Anki 牌组 (.apkg)…") { model.transfer.beginImport(into: nil) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("导出当前文档为 .apkg…") {
                if let id = model.selectedDocumentID { model.transfer.beginExport(documentIDs: [id]) }
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(model.selectedDocumentID == nil)
        }
        CommandMenu("导航") {
            ForEach(AppSection.allCases) { section in
                Button(section.labelText) { model.tab = section }
                    .keyboardShortcut(section.shortcutKey, modifiers: .command)
            }
        }
        CommandMenu("卡片") {
            Button("开始今日复习") { model.startReview(.daily(documentID: nil)) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("复习当前导图") {
                if let id = model.selectedDocumentID { model.startReview(.daily(documentID: id)) }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(model.selectedDocumentID == nil)
            Button("复习困难卡片") { model.startReview(.grade(.hard), updatesSchedule: false) }
            Button("复习收藏卡片") { model.startReview(.starred, updatesSchedule: false) }
            Divider()
            Button("打开卡片页") { model.tab = .cards }
                .keyboardShortcut("b", modifiers: [.command, .shift])
        }
        CommandGroup(after: .appSettings) {
            Button("检查更新…") {
                model.tab = .settings
                Task { await model.updater.check() }
            }
        }
    }
}
