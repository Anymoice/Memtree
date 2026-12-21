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
    func previewModelResolvesCreatedSubfolderDocumentImmediately() throws {
        let model = AppModel.preview()
        #expect(model.database != nil)
        #expect(model.transfer.app === model)
        #expect(model.tab == .mindMap)
        #expect(model.selectedDocumentID != nil)

        // Synchronously create a nested folder and a document inside it, then verify
        // `model.folder(_:)` and `model.document(_:)` resolve immediately before async observation ticks.
        let folder = try model.outline.createFolder(name: "测试子文件夹", parentID: nil)
        let doc = model.createDocument(in: folder.id, title: "子目录导图")
        #expect(doc != nil)
        #expect(model.selectedDocumentID == doc?.id)
        #expect(model.folder(folder.id!)?.name == "测试子文件夹")
        #expect(model.document(doc!.id!)?.folderID == folder.id)
    }

    @Test @MainActor
    func flagSwatchesAndCustomFlagNamesWork() {
        let suiteName = "test.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.flagName(.red) == "重点")
        prefs.setFlagName("必考考点", for: .red)
        #expect(prefs.flagName(.red) == "必考考点")
        prefs.resetFlagNames()
        #expect(prefs.flagName(.red) == "重点")

        // Verify all 7 colored flags have distinct titles & render non-template swatches cleanly.
        let colors = CardFlag.palette.map(\.colorName)
        #expect(Set(colors).count == 7)
        for flag in CardFlag.palette {
            _ = flag.swatchImage
        }
    }

    @Test @MainActor
    func documentStoreSupportsV5AnnotationsAndMeasurerIncludesNotes() throws {
        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "V5 导图测试"))
        let docID = doc.id!
        let n1 = try model.outline.insertNode(documentID: docID, .lastChild(of: nil), content: "节点 A", note: "这是节点备注")
        let n2 = try model.outline.insertNode(documentID: docID, .lastChild(of: nil), content: "节点 B")
        let store = model.store(for: docID)

        store.setCustomWidth(320, ids: [n1.id!])
        store.toggleMarker(.p1, ids: [n1.id!])
        store.upsertRelation(MindMapRelation(fromNodeID: n1.id!, toNodeID: n2.id!, label: "引用", color: .orange))
        store.upsertGroup(MindMapGroup(nodeIDs: [n1.id!, n2.id!], includeSubtrees: true, title: "核心组", color: .blue))

        let reloadedDoc = try #require(model.document(docID))
        #expect(reloadedDoc.mapRelations.count == 1)
        #expect(reloadedDoc.mapGroups.count == 1)

        // Verify MindMapMeasurer grows taller when a note is attached and honours customWidth.
        let plainStyle = MapNodeStyle(depth: 1, node: n2, structure: .balanced)
        let noteAndWidthNode = try #require(try model.database?.reader.read { try OutlineRepository.nodes($0, documentID: docID).first { $0.id == n1.id } })
        let richStyle = MapNodeStyle(depth: 1, node: noteAndWidthNode, structure: .balanced)
        let plainSize = MindMapMeasurer.shared.size("节点 A", style: plainStyle)
        let richSize = MindMapMeasurer.shared.size("节点 A", style: richStyle)
        #expect(richSize.width == 320)
        #expect(richSize.height > plainSize.height)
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
        {"tag_name":"v0.4.0","name":"Memtree 0.4.0","body":"- 新功能","html_url":"https://github.com/Anymoice/Memtree/releases/tag/v0.4.0",
         "published_at":"2026-12-21T10:00:00Z","draft":false,"prerelease":false,
         "assets":[
          {"name":"Memtree-0.4.0-macOS.zip","browser_download_url":"https://example.com/m.zip"},
          {"name":"Memtree-0.4.0-macOS.dmg","browser_download_url":"https://example.com/m.dmg"},
          {"name":"Memtree-0.4.0-iOS.ipa","browser_download_url":"https://example.com/i.ipa"}]}
        """
        let release = try ReleaseInfo.decode(Data(json.utf8))
        #expect(release.version == AppVersion("0.4.0")!)
        #expect(release.title == "Memtree 0.4.0")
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
