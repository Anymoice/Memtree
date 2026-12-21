import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// Chooses the platform-appropriate shell once the database is ready.
struct RootView: View {
    @Environment(AppModel.self) private var app
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    var body: some View {
        Group {
            switch app.launchState {
            case .launching:
                ProgressView("正在打开资料库…")
            case let .failed(message):
                ContentUnavailableView("无法打开本地数据库", systemImage: "externaldrive.badge.exclamationmark", description: Text(message))
            case .ready:
                shell
                    .modifier(SessionPresenter())
                    .modifier(TransferPresenter())
            }
        }
        .overlay(alignment: .top) { BannerOverlay() }
    }

    @ViewBuilder
    private var shell: some View {
        #if os(macOS)
        SplitShellView()
        #else
        if horizontalSizeClass == .regular {
            SplitShellView()
        } else {
            TabShellView()
        }
        #endif
    }
}

// MARK: - Split shell (macOS / iPad)

struct SplitShellView: View {
    @Environment(AppModel.self) private var app
    @State private var prompt: NamePrompt?
    @State private var deleteTarget: LibraryDeleteTarget?

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            List(selection: $app.selection) {
                Section {
                    sectionRow(.today, badge: app.totalDue)
                    sectionRow(.cardBrowser)
                    sectionRow(.statistics)
                    #if os(iOS)
                    sectionRow(.settings)
                    #endif
                }
                LibrarySidebarSection(prompt: $prompt, deleteTarget: $deleteTarget)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 340)
            .navigationTitle("Memtree")
            .modifier(LibraryDialogs(prompt: $prompt, deleteTarget: $deleteTarget))
        } detail: {
            NavigationStack {
                DetailDestination(item: app.selection ?? .section(.today))
            }
        }
    }

    private func sectionRow(_ section: AppSection, badge: Int = 0) -> some View {
        NavigationLink(value: SidebarItem.section(section)) {
            Label(section.title, systemImage: section.systemImage)
                .badge(badge)
        }
    }
}

/// Detail column content for a sidebar selection.
struct DetailDestination: View {
    @Environment(AppModel.self) private var app
    let item: SidebarItem

    var body: some View {
        switch item {
        case .section(.today): ReviewHallView()
        case .section(.cardBrowser): CardBrowserView()
        case .section(.statistics): StatisticsView()
        case .section(.library): LibraryView()
        case .section(.settings): SettingsView()
        case .document(let id):
            DocumentView(store: app.store(for: id))
                .id(id)
        }
    }
}

// MARK: - Tab shell (iPhone)

struct TabShellView: View {
    @Environment(AppModel.self) private var app
    @State private var libraryPath = NavigationPath()

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            NavigationStack(path: $libraryPath) {
                LibraryView()
                    .navigationDestination(for: SidebarItem.self) { item in
                        DetailDestination(item: item)
                    }
            }
            .tabItem { Label(AppSection.library.title, systemImage: AppSection.library.systemImage) }
            .tag(AppSection.library)

            NavigationStack { ReviewHallView() }
                .tabItem { Label(AppSection.today.title, systemImage: AppSection.today.systemImage) }
                .badge(app.totalDue)
                .tag(AppSection.today)

            NavigationStack { ManageView() }
                .tabItem { Label("统计与管理", systemImage: AppSection.statistics.systemImage) }
                .tag(AppSection.statistics)
        }
        // Programmatic navigation (search hits, "edit in outline" from review / browser).
        .onChange(of: app.selection) { _, selection in
            guard case .document(let id)? = selection else { return }
            if libraryPath.count > 0 { libraryPath.removeLast(libraryPath.count) }
            libraryPath.append(SidebarItem.document(id))
        }
    }
}

/// iPhone "统计与管理" tab: statistics, card browser, settings.
struct ManageView: View {
    var body: some View {
        List {
            Section {
                NavigationLink { StatisticsView() } label: { Label("学习统计", systemImage: "chart.bar.xaxis") }
                NavigationLink { CardBrowserView() } label: { Label("卡片浏览器", systemImage: "rectangle.stack") }
            }
            Section {
                NavigationLink { SettingsView() } label: { Label("设置", systemImage: "gearshape") }
            }
        }
        .navigationTitle("统计与管理")
    }
}

// MARK: - Global presenters

/// Presents the active review session.
struct SessionPresenter: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content
        #if os(iOS)
            .fullScreenCover(item: $app.session) { session in
                ReviewSessionView(session: session)
                    .environment(app)
            }
        #else
            .sheet(item: $app.session) { session in
                ReviewSessionView(session: session)
                    .environment(app)
                    .frame(minWidth: 720, idealWidth: 860, minHeight: 600, idealHeight: 720)
            }
        #endif
    }
}

/// Wires `.apkg` import / export pickers.
struct TransferPresenter: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var transfer = app.transfer
        content
            .fileImporter(isPresented: $transfer.isPickingImport,
                          allowedContentTypes: TransferController.importTypes,
                          allowsMultipleSelection: true) { result in
                transfer.handleImportSelection(result)
            }
            .fileExporter(isPresented: $transfer.isPickingExport,
                          document: transfer.exportDocument,
                          contentType: TransferController.apkgType,
                          defaultFilename: transfer.exportFilename) { result in
                transfer.handleExportResult(result)
            }
            .overlay {
                if let status = transfer.progressMessage {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(status).font(.callout)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
    }
}

/// Auto-dismissing info / error banner.
struct BannerOverlay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let banner = app.banner {
            HStack(spacing: 10) {
                Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(banner.isError ? .orange : .green)
                Text(banner.message)
                    .font(.callout)
                    .lineLimit(4)
                Button {
                    app.banner = nil
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.top, 10)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: banner.id) {
                try? await Task.sleep(for: .seconds(banner.isError ? 6 : 3))
                if app.banner?.id == banner.id {
                    withAnimation { app.banner = nil }
                }
            }
        }
    }
}

#Preview {
    RootView().environment(AppModel.preview())
}
