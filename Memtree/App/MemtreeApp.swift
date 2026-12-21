import MindAnkiCore
import SwiftUI

@main
struct MemtreeApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { model.bootstrap() }
        }
        #if os(macOS)
        .defaultSize(width: 1240, height: 800)
        .windowToolbarStyle(.unified)
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
        }
        #endif
    }
}
