import Foundation
import MindAnkiDatabase
import MindAnkiModels
import Testing

@Suite("v0.14.0 Trash, Global Search, Incremental Media Sync & Image Occlusion")
struct V0140FeatureTests {
    @Test("30-day Trash soft-delete, restore, and auto-purge work cleanly")
    func trashLifecycle() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let folder = try outline.createFolder(name: "归档课程", now: now)
        let doc = try outline.createDocument(title: "高等数学笔记", folderID: folder.id, now: now)
        let oldDoc = try outline.createDocument(title: "过期文档", now: now)

        #expect(try outline.documents().count == 2)
        #expect(try outline.folders().count == 1)

        // Soft-delete folder -> hides both folder and contained doc
        try outline.softDeleteFolder(folder.id!, now: now)
        #expect(try outline.folders().isEmpty)
        #expect(try outline.documents().count == 1)
        #expect(try outline.trashedFolders().count == 1)
        #expect(try outline.trashedDocuments().count == 1)

        // Restore folder -> both come back
        try outline.restoreFolder(folder.id!, now: now.addingTimeInterval(60))
        #expect(try outline.folders().count == 1)
        #expect(try outline.documents().count == 2)

        // Soft-delete oldDoc 35 days ago -> purgeExpiredTrash removes only expired items
        let expiredTime = now.addingTimeInterval(-35 * 86_400)
        try outline.softDeleteDocument(oldDoc.id!, now: expiredTime)
        try outline.softDeleteDocument(doc.id!, now: now.addingTimeInterval(-5 * 86_400))
        let purged = try outline.purgeExpiredTrash(olderThanDays: 30, now: now)
        #expect(purged == 1)
        #expect(try outline.trashedDocuments().map(\.id) == [doc.id])

        // Empty trash removes remaining
        let emptied = try outline.emptyTrash()
        #expect(emptied == 1)
        #expect(try outline.trashCount() == 0)
    }

    @Test("Global search finds active documents and nodes while skipping trashed documents")
    func globalSearchExcludesTrash() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let search = SearchRepository(db)

        let activeDoc = try outline.createDocument(title: "量子力学导论")
        try outline.insertNode(documentID: activeDoc.id!, .lastChild(of: nil), content: "薛定谔方程与波函数 #物理")
        let trashedDoc = try outline.createDocument(title: "量子力学草稿")
        try outline.insertNode(documentID: trashedDoc.id!, .lastChild(of: nil), content: "薛定谔猫思想实验")

        try outline.softDeleteDocument(trashedDoc.id!)

        let docResults = try search.globalSearch("量子力学")
        #expect(docResults.contains(where: { $0.kind == .document && $0.documentID == activeDoc.id }))
        #expect(!docResults.contains(where: { $0.documentID == trashedDoc.id }))

        let nodeResults = try search.globalSearch("薛定谔")
        #expect(nodeResults.contains(where: { $0.documentID == activeDoc.id }))
        #expect(!nodeResults.contains(where: { $0.documentID == trashedDoc.id }))
    }

    @Test("Media manifest SHA-1 diffing and orphan media cleanup")
    func mediaManifestAndOrphanCleanup() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let sync = SyncRepository(db)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("memtree-media-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let activeURL = tmpDir.appendingPathComponent("img-active.png")
        let orphanURL = tmpDir.appendingPathComponent("img-orphan.png")
        try Data("ACTIVE-PNG-BYTES".utf8).write(to: activeURL)
        try Data("ORPHAN-PNG-BYTES".utf8).write(to: orphanURL)

        let doc = try outline.createDocument(title: "图片测试")
        try outline.insertNode(documentID: doc.id!, .lastChild(of: nil), content: "解剖图 ![](img-active.png)")

        let manifest = try SyncRepository.buildMediaManifest(mediaDirectory: tmpDir)
        #expect(manifest.count == 2)
        #expect(manifest.first?.sha1.count == 40)

        let remoteManifest = [manifest[0]]
        let diff = SyncRepository.diffMediaManifests(local: manifest, remote: remoteManifest)
        #expect(diff.toUpload.count == 1)
        #expect(diff.toDownload.isEmpty)

        let report = try sync.mediaStorageReport(mediaDirectory: tmpDir)
        #expect(report.totalFileCount == 2)
        #expect(report.orphanFilenames == ["img-orphan.png"])

        let cleaned = try sync.purgeOrphanMedia(mediaDirectory: tmpDir)
        #expect(cleaned.deletedCount == 1)
        #expect(FileManager.default.fileExists(atPath: activeURL.path))
        #expect(!FileManager.default.fileExists(atPath: orphanURL.path))
    }

    @Test("Image occlusion payload encodes, projects multiple cloze cards, and preserves media reference")
    func imageOcclusionCardCreation() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let sync = SyncRepository(db)

        let occ = ImageOcclusionPayload(
            imageFilename: "img-heart.png",
            masks: [
                OcclusionRect(x: 0.1, y: 0.2, width: 0.25, height: 0.15, label: "左心室", groupIndex: 1),
                OcclusionRect(x: 0.5, y: 0.3, width: 0.20, height: 0.12, label: "主动脉", groupIndex: 2),
            ],
            mode: .hideAllGuessOne
        )
        let payload = StandaloneCardPayload(
            kind: .imageOcclusion,
            prompt: "心脏结构",
            explanation: "注意动脉与静脉流向",
            tags: ["医学"],
            occlusion: occ
        )
        #expect(payload.isValid)

        let (deck, node) = try outline.createStandaloneCard(payload: payload)
        #expect(deck.isCardDeck)
        let decoded = StandaloneCardPayload.decode(node.cardTemplateJson)
        #expect(decoded?.kind == .imageOcclusion)
        #expect(decoded?.occlusion?.masks.count == 2)

        // Two distinct cloze groups should generate 2 independent FSRS flashcards
        let review = ReviewRepository(db)
        let queue = try review.queue(.document(deck.id!))
        #expect(queue.count == 2)

        // Referenced media scanner must retain img-heart.png so orphan cleanup never deletes it
        let refs = try sync.referencedMediaFilenames()
        #expect(refs.contains("img-heart.png"))
    }
}
