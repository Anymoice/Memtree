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
                .task { model.bootstrap() }
                .onOpenURL { url in open(url) }
                #if os(macOS)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1240, height: 800)
        .windowToolbarStyle(.unified)
        #endif
        .commands { MemtreeCommands(model: model) }

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
        }
        #endif
    }

    /// `.apkg` opened from Finder / Files / share sheet.
    private func open(_ url: URL) {
        guard ["apkg", "colpkg"].contains(url.pathExtension.lowercased()) else { return }
        model.bootstrap()
        Task { await model.transfer.importFile(url) }
    }
}

/// Menu bar commands (macOS) and hardware-keyboard shortcuts (iPad).
struct MemtreeCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建文档") { model.createDocument() }
                .keyboardShortcut("n")
            Button("导入 Anki 牌组…") { model.transfer.beginImport(into: nil) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("导出当前文档为 .apkg…") {
                if case .document(let id)? = model.selection { model.transfer.beginExport(documentIDs: [id]) }
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!isDocumentSelected)
        }
        CommandMenu("复习") {
            Button("开始今日复习") { model.startReview(.daily(documentID: nil)) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("复习当前文档") {
                if case .document(let id)? = model.selection { model.startReview(.daily(documentID: id)) }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(!isDocumentSelected)
            Button("错题本突击") { model.startReview(.mistakes, updatesSchedule: false) }
            Divider()
            Button("卡片浏览器") { model.selection = .section(.cardBrowser) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Button("学习统计") { model.selection = .section(.statistics) }
        }
        CommandGroup(after: .appSettings) {
            Button("检查更新…") {
                Task { await model.updater.check() }
                #if os(macOS)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                #endif
            }
        }
    }

    private var isDocumentSelected: Bool {
        if case .document? = model.selection { return true }
        return false
    }
}
