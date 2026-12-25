import MindAnkiCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct MemtreeApp: App {
    @State private var model = AppModel()

    init() {
        #if os(macOS)
        UserDefaults.standard.set(150, forKey: "NSInitialToolTipDelay")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(model.preferences.appearance.colorScheme)
                .modifier(MacDockIconSynchronizer(appearanceMode: model.preferences.appearance))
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
        WindowGroup("思维导图", id: "document-window", for: RowID.self) { $documentID in
            Group {
                if let documentID {
                    DocumentView(store: model.store(for: documentID))
                } else {
                    ContentUnavailableView("请选择一个思维导图", systemImage: "point.3.connected.trianglepath.dotted")
                }
            }
            .environment(model)
            .preferredColorScheme(model.preferences.appearance.colorScheme)
            .task { model.bootstrap() }
        }
        .defaultSize(width: 1120, height: 760)
        .windowToolbarStyle(.unified)

        Window("新建卡片", id: "new-standalone-card") {
            StandaloneCardCreatorSheet(
                initialDeckID: model.newStandaloneCardDeckID,
                initialFolderID: model.newStandaloneCardFolderID
            )
            .environment(model)
            .preferredColorScheme(model.preferences.appearance.colorScheme)
        }
        .defaultSize(width: 600, height: 660)

        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(model.preferences.appearance.colorScheme)
        }

        MenuBarExtra("Memtree 速记", systemImage: "brain.head.profile") {
            MacMenuBarQuickCaptureView()
                .environment(model)
        }
        .menuBarExtraStyle(.window)
        #endif
    }

    /// `.apkg`, mind-map files, or `memtree://` deep links from WidgetKit / Share Extension.
    private func open(_ url: URL) {
        model.bootstrap()
        if url.scheme?.lowercased() == "memtree" {
            model.handleDeepLink(url)
            return
        }
        let ext = url.pathExtension.lowercased()
        if ["apkg", "colpkg"].contains(ext) {
            Task { await model.transfer.importFile(url) }
        } else if MindMapImporter.supportedExtensions.contains(ext) {
            Task { await model.transfer.importMindMapFile(url) }
        }
    }
}

/// Automatically switches the macOS Dock & Cmd-Tab icon between `DockIconLight` and `DockIconDark`
/// whenever system Dark/Light mode or the in-app appearance preference changes.
/// (On iOS/iPadOS, SpringBoard switches `AppIcon` Light/Dark/Tinted variants automatically via Asset Catalog.)
private struct MacDockIconSynchronizer: ViewModifier {
    let appearanceMode: AppAppearanceMode
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            #if os(macOS)
            .onChange(of: colorScheme, initial: true) { _, scheme in
                applyMacDockIcon(for: scheme)
            }
            .onChange(of: appearanceMode) { _, _ in
                applyMacDockIcon(for: colorScheme)
            }
            #endif
    }

    #if os(macOS)
    @MainActor
    private func applyMacDockIcon(for scheme: ColorScheme) {
        let isDark: Bool
        switch appearanceMode {
        case .light: isDark = false
        case .dark: isDark = true
        case .system: isDark = (scheme == .dark)
        }
        let assetName = isDark ? "DockIconDark" : "DockIconLight"
        if let img = NSImage(named: assetName) {
            NSApplication.shared.applicationIconImage = img
        }
    }
    #endif
}

/// Menu bar commands (macOS) and hardware-keyboard shortcuts (iPad).
struct MemtreeCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建思维导图") { model.createDocument() }
                .keyboardShortcut("n")
            Button("导入思维导图") {
                model.transfer.beginMindMapImport(targetDocument: model.selectedDocumentID)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            Button("导入 Anki 牌组") { model.transfer.beginImport(into: nil) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("导出当前文档为 Anki 牌组…") {
                if let id = model.selectedDocumentID { model.transfer.beginExport(documentIDs: [id]) }
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(model.selectedDocumentID == nil)
        }
        CommandMenu("导航") {
            Button("全局搜索…") { model.showGlobalSearch = true }
                .keyboardShortcut("k", modifiers: .command)
            Divider()
            ForEach(AppSection.allCases) { section in
                Button(section.labelText) { model.tab = section }
                    .keyboardShortcut(section.shortcutKey, modifiers: .command)
            }
        }
        CommandMenu("卡片") {
            Button("开始今日复习") { model.startReview(.daily(documentID: nil)) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("复习当前文档") {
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
