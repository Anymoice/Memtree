import Foundation
import MindAnkiCore
import Testing
@testable import Memtree

@Suite("App shell")
struct AppSectionTests {
    @Test("Four tabs appear in the exact required order with distinct SF Symbols")
    func tabOrderAndSymbols() {
        #expect(AppSection.allCases == [.mindMap, .cards, .statistics, .settings])
        #expect(AppSection.allCases.map(\.labelText) == ["思维导图", "卡片", "学习统计", "设置"])
        let symbols = AppSection.allCases.map(\.systemImage)
        #expect(Set(symbols).count == symbols.count)
    }

    @Test @MainActor
    func previewModelIsReady() {
        let model = AppModel.preview()
        #expect(model.database != nil)
        #expect(model.transfer.app === model)
        #expect(model.tab == .mindMap)
        #expect(model.selectedDocumentID != nil)
    }

    @Test @MainActor
    func customFlagNamesPersistAndReset() {
        let suiteName = "test.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.flagName(.red) == "重点")
        prefs.setFlagName("必考考点", for: .red)
        #expect(prefs.flagName(.red) == "必考考点")
        prefs.resetFlagNames()
        #expect(prefs.flagName(.red) == "重点")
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
        {"tag_name":"v0.3.0","name":"Memtree 0.3.0","body":"- 新功能","html_url":"https://github.com/Anymoice/Memtree/releases/tag/v0.3.0",
         "published_at":"2026-12-21T10:00:00Z","draft":false,"prerelease":false,
         "assets":[
          {"name":"Memtree-0.3.0-macOS.zip","browser_download_url":"https://example.com/m.zip"},
          {"name":"Memtree-0.3.0-macOS.dmg","browser_download_url":"https://example.com/m.dmg"},
          {"name":"Memtree-0.3.0-iOS.ipa","browser_download_url":"https://example.com/i.ipa"}]}
        """
        let release = try ReleaseInfo.decode(Data(json.utf8))
        #expect(release.version == AppVersion("0.3.0")!)
        #expect(release.title == "Memtree 0.3.0")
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
}
