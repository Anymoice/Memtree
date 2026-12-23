import CoreGraphics
import Foundation
import MindAnkiCore
import Testing
@testable import Memtree

@Suite("App shell")
struct AppSectionTests {
    @Test("Four tabs appear in the exact required order with 文件 leading and 统计 as third tab")
    func tabOrderAndSymbols() {
        #expect(AppSection.allCases == [.mindMap, .cards, .statistics, .settings])
        #expect(AppSection.allCases.map(\.labelText) == ["文件", "卡片", "统计", "我的"])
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
    func previewModelResolvesCreatedSubfolderDocumentAndSafeFolderDeletionEvictsStores() throws {
        let model = AppModel.preview()
        #expect(model.database != nil)
        #expect(model.transfer.app === model)
        #expect(model.tab == .mindMap)
        #expect(model.selectedDocumentID != nil)

        let folder = try model.outline.createFolder(name: "测试子文件夹", parentID: nil, color: .teal)
        let childFolder = try model.outline.createFolder(name: "二级子目录", parentID: folder.id, color: .blue)
        let doc = try #require(model.createDocument(in: childFolder.id, title: "子目录导图"))
        let docID = try #require(doc.id)
        let folderID = try #require(folder.id)

        // Instantiate a live DocumentStore to ensure folder deletion cleanly stops and evicts it
        _ = model.store(for: docID)
        #expect(model.hasLoadedStore(for: docID) == true)
        #expect(model.selectedDocumentID == docID)
        #expect(model.folder(folderID)?.name == "测试子文件夹")
        #expect(model.folder(folderID)?.color == .teal)

        try model.deleteFolderNow(folderID)
        #expect(model.hasLoadedStore(for: docID) == false)
        #expect(model.selectedDocumentID == nil)
        #expect(model.folder(folderID) == nil)
        #expect(model.document(docID) == nil)
    }

    @Test @MainActor
    func homeTodosAndCustomCountdownPersistOnAppModel() {
        let model = AppModel.preview()
        #expect(model.homeTodos.isEmpty)
        #expect(model.countdownGoal == nil)

        model.addHomeTodo("复习高等数学导图")
        model.addHomeTodo("整理英语错题卡")
        #expect(model.homeTodos.count == 2)
        #expect(model.homeTodos.first?.title == "整理英语错题卡")

        let firstID = model.homeTodos[0].id
        model.toggleHomeTodo(firstID)
        #expect(model.homeTodos[0].isCompleted == true)

        model.clearCompletedHomeTodos()
        #expect(model.homeTodos.count == 1)
        #expect(model.homeTodos[0].title == "复习高等数学导图")

        let target = Date().addingTimeInterval(20 * 86_400)
        model.saveCountdownGoal(HomeCountdownGoal(title: "期末考试", targetDate: target))
        #expect(model.countdownGoal?.title == "期末考试")
        #expect(model.settings.countdownGoal()?.title == "期末考试")

        model.saveCountdownGoal(nil)
        #expect(model.countdownGoal == nil)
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
    func themeSwatchesFlagSwatchesSixtyFourMarkersAndInlineNoteMeasurerWork() throws {
        let suiteName = "test.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.defaultMapTheme == .mistSlate)
        #expect(prefs.flagName(.red) == "重点")
        prefs.setFlagName("必考考点", for: .red)
        #expect(prefs.flagName(.red) == "必考考点")
        prefs.resetFlagNames()
        #expect(prefs.flagName(.red) == "重点")

        #expect(MapTheme.allCases.count == 15)
        #expect(MapTheme.pureLine.title == "纯境")
        #expect(MapTheme.focusNight.title == "焦点")
        for theme in MapTheme.allCases {
            _ = theme.swatchImage
        }
        #expect(NodeMarker.allCases.count == 64)
        for marker in NodeMarker.allCases {
            _ = marker.color
            _ = marker.title
            _ = marker.systemImage
        }
        for flag in CardFlag.palette {
            _ = flag.swatchImage
        }
        for nodeColor in NodeColor.allCases {
            _ = nodeColor.swatchImage
        }

        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "V8 导图测试"))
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

    @Test func decodesGitHubReleaseAndPrivateAssetAPIURLs() throws {
        let json = """
        {"tag_name":"v0.7.0","name":"Memtree 0.7.0","body":"- 原生系统控件","html_url":"https://github.com/Anymoice/Memtree/releases/tag/v0.7.0",
         "published_at":"2026-12-22T01:00:00Z","draft":false,"prerelease":false,
         "assets":[
          {"name":"Memtree-0.7.0-macOS.zip","url":"https://api.github.com/repos/Anymoice/Memtree/releases/assets/101","browser_download_url":"https://example.com/m.zip"},
          {"name":"Memtree-0.7.0-macOS.dmg","url":"https://api.github.com/repos/Anymoice/Memtree/releases/assets/102","browser_download_url":"https://example.com/m.dmg"},
          {"name":"Memtree-0.7.0-iOS.ipa","url":"https://api.github.com/repos/Anymoice/Memtree/releases/assets/103","browser_download_url":"https://example.com/i.ipa"}]}
        """
        let release = try ReleaseInfo.decode(Data(json.utf8))
        #expect(release.version == AppVersion("0.7.0")!)
        #expect(release.tagName == "v0.7.0")
        #expect(release.title == "Memtree 0.7.0")
        #expect(release.macArchiveURL?.absoluteString == "https://example.com/m.zip")
        #expect(release.macArchiveAPIURL?.absoluteString == "https://api.github.com/repos/Anymoice/Memtree/releases/assets/101")
        #expect(release.macDiskImageURL?.absoluteString == "https://example.com/m.dmg")
        #expect(release.macDiskImageAPIURL?.absoluteString == "https://api.github.com/repos/Anymoice/Memtree/releases/assets/102")
        #expect(release.iosPackageURL?.absoluteString == "https://example.com/i.ipa")
        #expect(release.iosPackageAPIURL?.absoluteString == "https://api.github.com/repos/Anymoice/Memtree/releases/assets/103")
        #expect(release.hasMacArchive && release.hasMacDiskImage && release.hasIOSPackage)
        #expect(release.publishedAt != nil)
    }

    @Test func decodesReleaseListSkippingDraftsAndPickingHighestVersion() throws {
        let listJSON = """
        [
          {"tag_name":"v0.8.0","name":"Draft","body":"","html_url":"https://github.com/Anymoice/Memtree/releases/tag/v0.8.0","draft":true,"prerelease":false,"assets":[]},
          {"tag_name":"v0.6.0","name":"Memtree 0.6.0","body":"old","html_url":"https://github.com/Anymoice/Memtree/releases/tag/v0.6.0","draft":false,"prerelease":false,"assets":[]},
          {"tag_name":"v0.7.0","name":"Memtree 0.7.0","body":"latest","html_url":"https://github.com/Anymoice/Memtree/releases/tag/v0.7.0","draft":false,"prerelease":false,
           "assets":[{"name":"Memtree-0.7.0-macOS.zip","url":"https://api.github.com/repos/Anymoice/Memtree/releases/assets/1","browser_download_url":"https://example.com/0.7.0.zip"}]}
        ]
        """
        let best = try ReleaseInfo.decodeList(Data(listJSON.utf8))
        #expect(best.version == AppVersion("0.7.0")!)
        #expect(best.hasMacArchive == true)
    }

    @Test func decodesGitHubReleasesAtomFeedWithoutRateLimit() throws {
        let atomXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/1/v0.7.0</id>
            <updated>2026-12-22T04:00:00Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/Anymoice/Memtree/releases/tag/v0.7.0"/>
            <title>Memtree 0.7.0</title>
            <content type="html">&lt;p&gt;100% Apple 原生控件升级&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let release = try ReleaseInfo.decodeAtomFeed(Data(atomXML.utf8))
        #expect(release.version == AppVersion("0.7.0")!)
        #expect(release.tagName == "v0.7.0")
        #expect(release.macArchiveURL?.absoluteString.hasSuffix("/releases/download/v0.7.0/Memtree-0.7.0-macOS.zip") == true)
        #expect(release.macDiskImageURL?.absoluteString.hasSuffix("/releases/download/v0.7.0/Memtree-0.7.0-macOS.dmg") == true)
        #expect(release.iosPackageURL?.absoluteString.hasSuffix("/releases/download/v0.7.0/Memtree-0.7.0-iOS.ipa") == true)
        #expect(release.notes.contains("100% Apple 原生控件升级"))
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

        // Multi-line copied browser text containing an embedded OAuth redirect URL
        let embeddedURL = BaiduPanSyncController.parseInput(
            "授权成功！请复制以下链接：\nhttps://openapi.baidu.com/oauth/2.0/login_success#expires_in=2592000&access_token=121.embedded.token99\n返回应用粘贴"
        )
        #expect(embeddedURL.accessToken == "121.embedded.token99")

        // Multi-line labeled authorization code paste
        let bareToken = BaiduPanSyncController.extractBareCredentialToken(
            from: "百度网盘授权码：\n  a9f8e7d6c5b4a3210fed  \n请勿泄露给他人"
        )
        #expect(bareToken == "a9f8e7d6c5b4a3210fed")

        // Tab-bar scroll-collapse preference persistence
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.collapseTabBarOnScroll == true)
        prefs.collapseTabBarOnScroll = false
        #expect(AppPreferences(defaults: defaults).collapseTabBarOnScroll == false)
    }

    @Test @MainActor
    func appModelFolderGroupsAggregateNestedSubfoldersWithoutListingInnerDocumentsAsRoot() throws {
        let model = AppModel.preview()
        let group = try model.outline.createFolder(name: "计算机科学群组", parentID: nil)
        let sub = try model.outline.createFolder(name: "数据结构子目录", parentID: group.id)
        let d1 = try model.outline.createDocument(title: "红黑树", folderID: group.id)
        let d2 = try model.outline.createDocument(title: "B+树", folderID: sub.id, isCardDeck: true)
        let n1 = try model.outline.insertNode(documentID: d1.id!, .lastChild(of: nil), content: "性质1", note: "节点是红或黑")
        try model.outline.setQAMode(n1.id!, .note)
        let n2 = try model.outline.insertNode(documentID: d2.id!, .lastChild(of: nil), content: "叶子链表", note: "有序双向指针")
        try model.outline.setQAMode(n2.id!, .note)

        // Force synchronous library snapshot refresh for assertion
        let db = try #require(model.database)
        let counts = try db.reader.read { try ReviewRepository.deckCounts($0, now: .now, studyDay: model.studyDay) }
        #expect((counts[d1.id!]?.total ?? 0) == 1)
        #expect((counts[d2.id!]?.total ?? 0) == 1)
        #expect(Set(try model.outline.recursiveDocumentIDs(inFolder: group.id!)) == Set([d1.id!, d2.id!]))
        #expect(model.recursiveDocumentIDs(inFolder: group.id!) == Set([d1.id!, d2.id!]))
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

    @Test("SpotlightIndexer builds and parses deep-link identifiers cleanly")
    func spotlightIdentifierRoundTrip() {
        let docOnly = SpotlightIndexer.makeIdentifier(documentID: 42)
        #expect(docOnly == "memtree://open?doc=42")
        let parsedDoc = SpotlightIndexer.parseIdentifier(docOnly)
        #expect(parsedDoc?.documentID == 42)
        #expect(parsedDoc?.nodeID == nil)

        let withNode = SpotlightIndexer.makeIdentifier(documentID: 42, nodeID: 108)
        #expect(withNode == "memtree://open?doc=42&node=108")
        let parsedNode = SpotlightIndexer.parseIdentifier(withNode)
        #expect(parsedNode?.documentID == 42)
        #expect(parsedNode?.nodeID == 108)

        #expect(SpotlightIndexer.parseIdentifier("https://example.com") == nil)
    }

    @Test @MainActor
    func localSnapshotManagerCreatesPrunesAndRestoresLibraryAtomically() throws {
        let suiteName = "test.snapshots.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("memtree-snap-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let original = try outline.createDocument(title: "快照基线导图")
        _ = try outline.insertNode(documentID: original.id!, .lastChild(of: nil), content: "核心分支")

        let manager = LocalSnapshotManager(defaults: defaults, directory: tempDir)
        #expect(manager.autoDailyEnabled == true)

        let baselineSnap = try manager.createSnapshot(database: db, tag: "manual", now: Date(timeIntervalSince1970: 1_760_000_000))
        #expect(manager.snapshots.count == 1)

        // Mutate database after snapshot
        _ = try outline.createDocument(title: "快照后临时导图")
        #expect(try outline.documents().count == 2)

        // Roll back to baseline snapshot
        try manager.restoreSnapshot(baselineSnap, into: db)
        let docsAfterRestore = try outline.documents()
        #expect(docsAfterRestore.count == 1)
        #expect(docsAfterRestore.first?.title == "快照基线导图")

        // Exceed maxRetainedSnapshots (10) and verify automatic pruning
        for idx in 1...13 {
            _ = try manager.createSnapshot(
                database: db,
                tag: "manual",
                now: Date(timeIntervalSince1970: 1_760_010_000 + Double(idx * 10))
            )
        }
        #expect(manager.snapshots.count == LocalSnapshotManager.maxRetainedSnapshots)
    }

    @Test @MainActor
    func reviewSessionSupportsProgressiveBranchRevealAndRecallExpectedText() throws {
        let model = AppModel.preview()
        model.preferences.progressiveBranchReveal = true
        model.preferences.autoSpeakOnReveal = false

        let doc = try #require(model.createDocument(title: "渐进揭晓测试"))
        let docID = doc.id!
        let parent = try model.outline.insertNode(documentID: docID, .lastChild(of: nil), content: "三大特性")
        _ = try model.outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "封装")
        _ = try model.outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "继承")
        _ = try model.outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "多态")
        try model.outline.setQAMode(parent.id!, .children)

        let cards = try model.review.queue(.document(docID))
        let cardID = try #require(cards.first?.id)
        model.startReview(.custom([cardID]), updatesSchedule: false)

        let session = try #require(model.session)
        #expect(session.title == "批量所选卡片")
        #expect(session.revealed == false)
        #expect(session.expectedAnswerPlainText.contains("封装"))

        session.reveal()
        #expect(session.revealed == true)
        #expect(session.totalBranchItems == 3)
        #expect(session.revealedBranchCount == 1)
        #expect(session.hasMoreBranchItemsToReveal == true)

        session.stepBranchReveal()
        #expect(session.revealedBranchCount == 2)

        session.revealAllBranchItems()
        #expect(session.revealedBranchCount == 3)
        #expect(session.hasMoreBranchItemsToReveal == false)
    }

    @Test
    func cubicRelationGeometryResolvesControlPointsHitTestsAndPerimeterAnchors() {
        let rectA = CGRect(x: 100, y: 200, width: 120, height: 40)
        let rectB = CGRect(x: 420, y: 200, width: 120, height: 40)

        var rel = MindMapRelation(fromNodeID: 1, toNodeID: 2, label: "驱动", color: .orange, curvature: 0.25)
        let defaultCurve = CubicRelationGeometry.resolve(from: rectA, to: rectB, relation: rel)
        // Start & end points must sit on the outer perimeter of rectA and rectB respectively
        #expect(abs(defaultCurve.start.x - rectA.maxX) < 0.5 || abs(defaultCurve.start.y - rectA.minY) < 0.5 || abs(defaultCurve.start.y - rectA.maxY) < 0.5)
        #expect(abs(defaultCurve.end.x - rectB.minX) < 0.5 || abs(defaultCurve.end.y - rectB.minY) < 0.5 || abs(defaultCurve.end.y - rectB.maxY) < 0.5)
        // Midpoint B(0.5) must hit-test true while a distant point hit-tests false
        #expect(defaultCurve.hitTest(defaultCurve.mid, tolerance: 10) == true)
        #expect(defaultCurve.hitTest(CGPoint(x: 20, y: 520), tolerance: 10) == false)

        // Custom dragged control handles P1 & P2 reshape the curve deterministically
        rel.control1DX = 80
        rel.control1DY = -140
        rel.control2DX = -90
        rel.control2DY = -150
        let customCurve = CubicRelationGeometry.resolve(from: rectA, to: rectB, relation: rel)
        #expect(customCurve.c1 == CGPoint(x: rectA.midX + 80, y: rectA.midY - 140))
        #expect(customCurve.c2 == CGPoint(x: rectB.midX - 90, y: rectB.midY - 150))
        #expect(customCurve.mid.y < defaultCurve.mid.y)
        #expect(customCurve.hitTest(customCurve.point(at: 0.35), tolerance: 8) == true)

        // Live rubber-band preview curve tracks free cursor point
        let cursor = CGPoint(x: 360, y: 340)
        let preview = CubicRelationGeometry.preview(from: rectA, to: cursor)
        #expect(preview.end == cursor)
    }

    @Test @MainActor
    func spaciousWorkspaceMarginsZoomPersistenceAndCachedVisibleRowsWork() throws {
        #expect(MindMapCanvas.workspaceMargin.x >= 900)
        #expect(MindMapCanvas.workspaceMargin.y >= 680)
        #expect(MindMapCanvas.compactMargin == CGPoint(x: 64, y: 64))

        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "导图大纲瞬切测试"))
        let docID = try #require(doc.id)
        let parent = try model.outline.insertNode(documentID: docID, .lastChild(of: nil), content: "父主题")
        let child = try model.outline.insertNode(documentID: docID, .lastChild(of: parent.id), content: "子主题")

        let store = model.store(for: docID)
        store.mapZoomScale = 1.45
        #expect(abs(store.mapZoomScale - 1.45) < 0.001)

        // Wait briefly for initial DB observation emission
        store.hoist(parent.id)
        #expect(store.hoisted == parent.id)
        if store.isLoaded {
            #expect(store.visibleRows.map(\.id) == [child.id!])
        }
        store.hoist(nil)
        #expect(store.hoisted == nil)
    }

    @Test @MainActor
    func v012SyncHelpersStatisticsOrderNoteBadgeAndSingleSidedAutoRevealWork() throws {
        // 1. WebDAV endpoint & Basic Auth builders
        let urls = try #require(WebDAVSyncController.buildEndpointURLs(
            serverURL: "https://dav.jianguoyun.com/dav/",
            folder: "MemtreeSync"
        ))
        #expect(urls.directoryURL.absoluteString == "https://dav.jianguoyun.com/dav/MemtreeSync/")
        #expect(urls.fileURL.absoluteString == "https://dav.jianguoyun.com/dav/MemtreeSync/memtree-sync-v1.json")
        #expect(WebDAVSyncController.basicAuthorizationHeader(username: "user", password: "pw").hasPrefix("Basic "))

        // 2. LAN Peer TCP 4-byte length framing & SHA-256 passcode digest
        let samplePayload = Data("hello-lan-sync".utf8)
        let framed = LanPeerSyncController.encodeLengthPrefixedFrame(samplePayload)
        #expect(framed.count == samplePayload.count + 4)
        #expect(LanPeerSyncController.decodeFrameLength(from: Data(framed.prefix(4))) == samplePayload.count)
        #expect(LanPeerSyncController.passcodeDigest(for: "  ") == nil)
        let digestA = LanPeerSyncController.passcodeDigest(for: "123456")
        #expect(digestA != nil && digestA == LanPeerSyncController.passcodeDigest(for: " 123456 "))

        // 3. StatisticsModule custom ordering & fallback insertion
        let customOrder = StatisticsModule.resolvedOrder(from: ["hourly", "overview", "unknown_id"])
        #expect(customOrder.first == .hourly)
        #expect(customOrder[1] == .overview)
        #expect(customOrder.count == StatisticsModule.allCases.count)

        // 4. Custom canvas background luminance adaptation & showNotes toggle preserving yellow note badge
        let darkBgPalette = MapTheme.mistSlate.palette.resolved(customBackgroundHex: "#12151C")
        #expect(darkBgPalette.isDark == true)
        let lightBgPalette = MapTheme.focusNight.palette.resolved(customBackgroundHex: "#FAF9F5")
        #expect(lightBgPalette.isDark == false)

        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "备注显隐测试"))
        let docID = try #require(doc.id)
        var node = try model.outline.insertNode(documentID: docID, .lastChild(of: nil), content: "核心概念")
        try model.outline.updateNode(node.id!, content: "核心概念", note: .some("这是一条隐藏后仍保留黄色角标的备注"))
        node = try #require(try model.outline.tree(for: docID)[node.id!])

        let shownStyle = MapNodeStyle(depth: 1, node: node, structure: .right, showNotes: true)
        let hiddenStyle = MapNodeStyle(depth: 1, node: node, structure: .right, showNotes: false)
        #expect(shownStyle.hasNoteBadge == true && shownStyle.noteText != nil)
        #expect(hiddenStyle.hasNoteBadge == true && hiddenStyle.noteText == nil)
        #expect(MindMapMeasurer.shared.size("核心概念", style: shownStyle).height > MindMapMeasurer.shared.size("核心概念", style: hiddenStyle).height)

        // 5. Standalone single-sided card auto-reveals immediately on ReviewSession load
        let created = try model.outline.createStandaloneCard(
            newDeckTitle: "单面速记牌组",
            payload: StandaloneCardPayload(kind: .singleSided, prompt: "重要定理", answer: "直接展示全文无需翻面")
        )
        let deckID = try #require(created.deck.id)
        let cards = try model.review.queue(.document(deckID))
        #expect(cards.count == 1)
        let session = ReviewSession(
            app: model,
            database: model.database!,
            scope: .document(deckID),
            cards: cards,
            updatesSchedule: false
        )
        #expect(session.revealed == true)
    }

    @Test @MainActor
    func v013FourPillarCameraSceneGraphPopoverEngineAndLiveStylePreviewWork() throws {
        // 1. PinchPanCamera: 1:1 focal zoom zero-drift identity + 30% overscan snapshot GPU matrix reuse + skip(6) filter
        let cam = PinchPanCamera()
        let vp = CGSize(width: 1000, height: 700)
        cam.centerOnStagePoint(CGPoint(x: 400, y: 260), targetScale: 1.0, viewportSize: vp)
        cam.performCrispSettle(viewportSize: vp, layoutGeneration: 1, paintGeneration: 1)
        #expect(cam.snapshot?.overscan == 0)

        cam.armPopoverFilter()
        // 4 tiny micro-jitter samples (< 6 samples and < 9pt total travel) must NOT hide floating popover
        for _ in 0..<4 {
            cam.applyPan(dx: 1.0, dy: 0.5)
        }
        #expect(cam.isPopoverSuppressedByGesture == false)

        // Start active gesture -> upgrades to 30% viewportOverscan (0.30 * 1000 = 300pt)
        cam.beginInteractiveGesture(viewportSize: vp, layoutGeneration: 1, paintGeneration: 1)
        let snap = try #require(cam.snapshot)
        #expect(snap.overscan == 300)

        // Focal zoom around arbitrary finger anchor preserves exact stage coordinate under anchor (zero drift)
        let anchor = CGPoint(x: 730, y: 210)
        let stageBefore = cam.screenToStage(anchor)
        cam.applyFocalZoom(newScale: 1.42, anchorInViewport: anchor)
        let screenAfter = cam.stageToScreen(stageBefore)
        #expect(abs(screenAfter.x - anchor.x) < 0.001)
        #expect(abs(screenAfter.y - anchor.y) < 0.001)
        #expect(cam.isPopoverSuppressedByGesture == true)

        // Within [0.55x, 1.68x] and within 300pt overscan, snapshot is reused (zero Canvas redraw!)
        #expect(cam.canReuseSnapshot(snap, viewportSize: vp, layoutGeneration: 1, paintGeneration: 1) == true)

        // Verify deltaTransform maps rendered snapshot pixel (ov + tx0 + px*s0, ov + ty0 + py*s0) to live stageToScreen(p)
        let testStagePt = CGPoint(x: 512, y: 318)
        let snapLocalPt = CGPoint(
            x: snap.overscan + snap.tx + testStagePt.x * snap.scale,
            y: snap.overscan + snap.ty + testStagePt.y * snap.scale
        )
        let matrix = cam.deltaTransform(for: snap)
        let gpuMappedPt = snapLocalPt.applying(matrix)
        let exactLiveScreenPt = cam.stageToScreen(testStagePt)
        #expect(abs(gpuMappedPt.x - exactLiveScreenPt.x) < 0.001)
        #expect(abs(gpuMappedPt.y - exactLiveScreenPt.y) < 0.001)

        // Crisp settle drops overscan back to 0
        cam.performCrispSettle(viewportSize: vp, layoutGeneration: 1, paintGeneration: 1)
        #expect(cam.isGestureActive == false)
        #expect(cam.snapshot?.overscan == 0)

        // 2. MindMapSceneGraph: bitmask trace(flag) & zero-layout repaintTheme() on colour-only cascade changes
        let parentScene = MindMapSceneNode(key: nil)
        let childScene = MindMapSceneNode(key: 10)
        childScene.parent = parentScene
        parentScene.children = [childScene]
        parentScene.clearFlags()
        childScene.clearFlags()

        childScene.markThisNeedsRepaint()
        #expect(childScene.renderFlag.contains(.paintThis))
        #expect(parentScene.renderFlag.contains(.paintChildren))
        #expect(!parentScene.renderFlag.contains(.layoutChildren))

        childScene.markThisNeedsLayout()
        #expect(parentScene.renderFlag.contains(.layoutChildren))

        let tree = OutlineTree(nodes: [
            OutlineNode(id: 1, documentID: 1, parentID: nil, sortOrder: 0, content: "分支1"),
            OutlineNode(id: 2, documentID: 1, parentID: 1, sortOrder: 0, content: "子节点"),
        ])
        let graph = MindMapSceneGraph()
        var cascade = MindMapStyleCascadeConfig(rainbowScheme: .sunnyRainbow, branchColorMode: .tinted)
        _ = graph.sync(
            tree: tree,
            root: nil,
            rootTitle: "中心主题",
            cascade: cascade,
            groups: [],
            liveWidths: [:],
            noteEditing: nil,
            measureRoot: { CGSize(width: 140, height: 42) },
            measureNode: { _, _ in CGSize(width: 100, height: 34) }
        )
        let initialLayoutGen = graph.layoutGeneration
        let initialPaintGen = graph.paintGeneration

        // Switching rainbow colour scheme + custom canvas background must skip layout (`lastSyncDidSkipLayout == true`)
        cascade.rainbowScheme = .mistyRain
        cascade.customBackgroundHex = "#1A1D24"
        _ = graph.sync(
            tree: tree,
            root: nil,
            rootTitle: "中心主题",
            cascade: cascade,
            groups: [],
            liveWidths: [:],
            noteEditing: nil,
            measureRoot: { CGSize(width: 140, height: 42) },
            measureNode: { _, _ in CGSize(width: 100, height: 34) }
        )
        #expect(graph.lastSyncDidSkipLayout == true)
        #expect(graph.layoutGeneration == initialLayoutGen)
        #expect(graph.paintGeneration == initialPaintGen + 1)

        // 3. 12-direction MindMapPopoverPositionEngine overflow auto-flip & horizontal clamping
        let nearTopNode = CGRect(x: 12, y: 18, width: 80, height: 34)
        let flippedPos = MindMapPopoverPositionEngine.resolve(
            triggerRect: nearTopNode,
            popoverSize: CGSize(width: 240, height: 38),
            viewportSize: CGSize(width: 390, height: 800),
            safeTop: 14,
            safeBottom: 110,
            horizontalMargin: 10,
            preferred: .top
        )
        #expect(flippedPos.placement == .bottom)
        #expect(flippedPos.origin.x >= 10)
        #expect(flippedPos.arrowPointsDown == false)

        // 4. ConnectorPathCache builds non-empty paths for .flower & .oblique, and transient preview never pollutes undoStack
        let flowerPath = ConnectorPathCache.shared.path(
            border: CGPoint(x: 100, y: 100),
            fork: CGPoint(x: 100, y: 100),
            target: CGPoint(x: 200, y: 160),
            direction: .right,
            style: .flower
        )
        let obliquePath = ConnectorPathCache.shared.path(
            border: CGPoint(x: 100, y: 100),
            fork: CGPoint(x: 114, y: 100),
            target: CGPoint(x: 200, y: 160),
            direction: .right,
            style: .oblique
        )
        #expect(!flowerPath.isEmpty)
        #expect(!obliquePath.isEmpty)

        let model = AppModel.preview()
        let doc = try #require(model.createDocument(title: "无撤销栈实时预览测试"))
        let store = model.store(for: try #require(doc.id))
        let undoCountBefore = store.undoStack.count
        store.setPreviewStyle(rainbowScheme: .celadonGlaze, customBackgroundHex: .some("#F2F7F6"))
        #expect(store.mapRainbowScheme == .celadonGlaze)
        #expect(store.mapBackgroundHex == "#F2F7F6")
        #expect(store.undoStack.count == undoCountBefore)
        store.clearPreviewStyle()
        #expect(store.mapRainbowScheme == .none)
        #expect(store.undoStack.count == undoCountBefore)
    }
}
