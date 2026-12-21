import MindAnkiCore
import SwiftUI

/// Chooses the platform-appropriate shell once the database is ready.
struct RootView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    var body: some View {
        switch model.launchState {
        case .launching:
            ProgressView()
        case let .failed(message):
            ContentUnavailableView("无法打开本地数据库", systemImage: "externaldrive.badge.exclamationmark", description: Text(message))
        case .ready:
            shell
        }
    }

    @ViewBuilder
    private var shell: some View {
        #if os(macOS)
        SplitShellView()
        #else
        if horizontalSizeClass == .regular {
            SplitShellView() // iPad: sidebar + detail, enables outline/mind-map split later
        } else {
            TabShellView()   // iPhone: bottom tab bar
        }
        #endif
    }
}

/// macOS / iPad: `NavigationSplitView` with sidebar sections and the document tree.
struct SplitShellView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selection) {
                Section {
                    ForEach([AppSection.today, .cardBrowser, .statistics]) { section in
                        Label(section.title, systemImage: section.systemImage).tag(section)
                    }
                }
                Section("文件夹与文档") {
                    Label(AppSection.library.title, systemImage: AppSection.library.systemImage)
                        .tag(AppSection.library)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
            .navigationTitle("Memtree")
        } detail: {
            NavigationStack {
                SectionDestination(section: model.selection ?? .today)
            }
        }
    }
}

/// iPhone: bottom tab bar (文档库 / 今日复习 / 统计与管理).
struct TabShellView: View {
    var body: some View {
        TabView {
            NavigationStack { SectionDestination(section: .library) }
                .tabItem { Label(AppSection.library.title, systemImage: AppSection.library.systemImage) }
            NavigationStack { SectionDestination(section: .today) }
                .tabItem { Label(AppSection.today.title, systemImage: AppSection.today.systemImage) }
            NavigationStack { SectionDestination(section: .statistics) }
                .tabItem { Label("统计与管理", systemImage: AppSection.statistics.systemImage) }
        }
    }
}

struct SectionDestination: View {
    let section: AppSection

    var body: some View {
        switch section {
        case .today: ReviewHallView()
        case .library: LibraryView()
        case .cardBrowser: CardBrowserView()
        case .statistics: StatisticsView()
        }
    }
}

#Preview {
    RootView().environment(AppModel.preview())
}
