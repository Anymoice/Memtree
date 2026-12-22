import Foundation
import MindAnkiCore
import Testing
@testable import Memtree

@Suite("App shell")
struct AppSectionTests {
    @Test("Four tabs appear in the exact required order with 文件 leading")
    func tabOrderAndSymbols() {
        #expect(AppSection.allCases == [.mindMap, .cards, .statistics, .settings])
        #expect(AppSection.allCases.map(\.labelText) == ["文件", "卡片", "学习统计", "设置"])
        let symbols = AppSection.allCases.map(\.systemImage)
        #expect(Set(symbols).count == symbols.count)
    }

    @Test("MindMapRoute and MacSidebarItem preserve homogeneous Hashable equality")
    func navigationRoutesAreHashable() {
        let r1 = MindMapRoute.folder(id: 1, title: "示例")
        let r2 = MindMapRoute.document(42)
        #expect(r1 != r2)
        #expect(Set([r1, r2]).count == 2)

        let s1 = MacSidebarItem.tab(.mindMap)
        let s2 = MacSidebarItem.document(42)
        #expect(s1 != s2)
    }

    @Test @MainActor
    func previewModelResolvesCreatedSubfolderDocumentAndCustomFolderColors() throws {
        let model = AppModel.preview()
        #expect(model.database != nil)
        #expect(model.transfer.app === model)
        #expect(model.tab == .mindMap)
        #expect(model.selectedDocumentID != nil)

        let folder = try model.outline.createFolder(name: "测试子文件夹", parentID: nil, color: .teal)
        let doc = model.createDocument(in: folder.id, title: "子目录导图")
        #expect(doc != nil)
        #expect(model.selectedDocumentID == doc?.id)
        #expect(model.folder(folder.id!)?.name == "测试子文件夹")
        #expect(model.folder(folder.id!)?.color == .teal)
        #expect(model.document(doc!.id!)?.folderID == folder.id)
    }

    @Test @MainActor
    func pasteFilteredTypingCounterUpdatesStatistics() throws {
        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "字数统计测试"))
        let docID = doc.id!
        // Normal typing + Chinese IME commit should count
        model.recordTypedDelta(from: "", to: "思维导图", documentID: docID, hadMarkedIME: true)
        model.recordTypedDelta(from: "思维导图", to: "思维导图A", documentID: docID)
        // Explicit paste & large un-composed paste burst must be excluded
        model.recordTypedDelta(from: "思维导图A", to: "思维导图A粘贴文本", documentID: docID, isExplicitPaste: true)
        model.recordTypedDelta(from: "", to: "这是一整段从剪贴板直接粘贴进来的长文本内容，绝不能算作编辑文字", documentID: docID, hadMarkedIME: false)

        let stats = try model.statistics.overview(documentID: docID)
        #expect(stats.todayTypedChars == 5)
        #expect(stats.totalTypedChars == 5)
    }

    @Test @MainActor
    func themeSwatchesFlagSwatchesAndInlineNoteMeasurerWork() throws {
        let suiteName = "test.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.defaultMapTheme == .ocean)
        #expect(prefs.flagName(.red) == "重点")
        prefs.setFlagName("必考考点", for: .red)
        #expect(prefs.flagName(.red) == "必考考点")
        prefs.resetFlagNames()
        #expect(prefs.flagName(.red) == "重点")

        #expect(MapTheme.allCases.count == 10)
        for theme in MapTheme.allCases {
            _ = theme.swatchImage
        }
        for flag in CardFlag.palette {
            _ = flag.swatchImage
        }
        for nodeColor in NodeColor.allCases {
            _ = nodeColor.swatchImage
        }

        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "V6 导图测试"))
        let docID = doc.id!
        let n1 = try model.outline.insertNode(documentID: docID, .lastChild(of: nil), content: "节点 A")

        let collapsedNoteStyle = MapNodeStyle(depth: 1, node: n1, structure: .balanced, isEditingNote: false)
        let editingNoteStyle = MapNodeStyle(depth: 1, node: n1, structure: .balanced, isEditingNote: true)
        let baseSize = MindMapMeasurer.shared.size("节点 A", style: collapsedNoteStyle)
        let inlineEditSize = MindMapMeasurer.shared.size("节点 A", style: editingNoteStyle)
        #expect(inlineEditSize.height > baseSize.height)
    }
}

@Suite("Updater")
struct UpdaterTests {
    @Test func parsesVersions() throws {
        #expect(AppVersion("v1.2.3")?.components == [1, 2, 3])
        #expect(AppVersion("0.1")?.description == "0.1")
        #expect(AppVersion("1.0.0-beta.2")?.preRelease == "beta.2")
        #expect(AppVersion("latest") == nil)
        #expect(AppVersion("") == nil)
    }

    @Test func comparesVersions() throws {
        let v = { (s: String) in AppVersion(s)! }
        #expect(v("0.1.0") < v("0.1.1"))
        #expect(v("0.9.9") < v("0.10.0"))
        #expect(v("1.0") == v("1.0.0"))
        #expect(v("1.0.0-beta") < v("1.0.0"))
        #expect(v("1.0.0-beta.2") < v("1.0.0-beta.10"))
        #expect(!(v("1.0.0") < v("1.0.0")))
    }

    @Test func decodesGitHubRelease() throws {
        let json = """
        {"tag_name":"v0.5.0","name":"Memtree 0.5.0","body":"- 新功能","html_url":"https://github.com/Anymoice/Memtree/releases/tag/v0.5.0",
         "published_at":"2026-12-22T01:00:00Z","draft":false,"prerelease":false,
         "assets":[
          {"name":"Memtree-0.5.0-macOS.zip","browser_download_url":"https://example.com/m.zip"},
          {"name":"Memtree-0.5.0-macOS.dmg","browser_download_url":"https://example.com/m.dmg"},
          {"name":"Memtree-0.5.0-iOS.ipa","browser_download_url":"https://example.com/i.ipa"}]}
        """
        let release = try ReleaseInfo.decode(Data(json.utf8))
        #expect(release.version == AppVersion("0.5.0")!)
        #expect(release.title == "Memtree 0.5.0")
        #expect(release.macArchiveURL?.absoluteString == "https://example.com/m.zip")
        #expect(release.macDiskImageURL?.absoluteString == "https://example.com/m.dmg")
        #expect(release.iosPackageURL?.absoluteString == "https://example.com/i.ipa")
        #expect(release.publishedAt != nil)
    }
}

@Suite("Settings helpers")
struct SettingsHelperTests {
    @Test func parsesLearningSteps() {
        #expect(StepFormatter.parse("1m 10m") == [60, 600])
        #expect(StepFormatter.parse("30s, 1h，2d") == [30, 3600, 172_800])
        #expect(StepFormatter.parse("5") == [300])
        #expect(StepFormatter.parse("") == [])
        #expect(StepFormatter.parse("abc") == nil)
        #expect(StepFormatter.parse("-1m") == nil)
    }

    @Test func formatsLearningSteps() {
        #expect(StepFormatter.format([60, 600, 3600, 86_400, 45]) == "1m 10m 1h 1d 45s")
    }

    @Test func sanitizesExportNames() {
        #expect(TransferController.sanitize("数据结构/树:二叉树") == "数据结构-树-二叉树")
        #expect(TransferController.sanitize("  ") == "Memtree")
    }

    @Test @MainActor
    func baiduPanParsesOAuthCallbackURLsAndGeneratesAuthorizeLinks() {
        let suiteName = "test.baidupan.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let pan = BaiduPanSyncController(defaults: defaults)
        pan.appKey = "demoAppKey123"
        pan.appDirName = "/MemtreeTest/"
        #expect(pan.remoteFilePath == "/apps/MemtreeTest/memtree-sync-v1.json")

        let implicitURL = pan.authorizationURL(secretKey: "")
        #expect(implicitURL?.absoluteString.contains("response_type=token") == true)
        let codeURL = pan.authorizationURL(secretKey: "demoSecret")
        #expect(codeURL?.absoluteString.contains("response_type=code") == true)

        let parsedFragment = BaiduPanSyncController.parseInput(
            "https://openapi.baidu.com/oauth/2.0/login_success#access_token=121.abc.def&expires_in=2592000&scope=basic+netdisk"
        )
        #expect(parsedFragment.accessToken == "121.abc.def")
        #expect(parsedFragment.expiresIn == 2_592_000)

        let parsedCode = BaiduPanSyncController.parseInput(
            "https://openapi.baidu.com/oauth/2.0/login_success?code=9f8e7d6c5b"
        )
        #expect(parsedCode.code == "9f8e7d6c5b")
    }

    @Test @MainActor
    func transferControllerPresentsContextualPromptsBeforeImportAndExport() throws {
        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "导出提示测试"))

        model.transfer.beginImport(into: nil)
        #expect(model.transfer.isShowingApkgImportPrompt == true)
        model.transfer.isShowingApkgImportPrompt = false

        model.transfer.beginExport(documentIDs: [doc.id!])
        #expect(model.transfer.isShowingApkgExportPrompt == true)
        #expect(model.transfer.pendingExportSummaryTitle.contains("导出提示测试"))
        model.transfer.isShowingApkgExportPrompt = false
    }
}
