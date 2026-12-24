import Foundation
import MindAnkiApkg
import MindAnkiDatabase
import MindAnkiModels
import Testing

@Suite("v0.19.0 Offline Full Archive & Power Features")
struct V0190FeatureTests {

    @Test("FullArchiveBackupController exports and restores database snapshot + media files intact")
    func offlineFullArchiveRoundTrip() throws {
        let fm = FileManager.default
        let srcMediaDir = fm.temporaryDirectory.appendingPathComponent("memtree-v0190-src-media-\(UUID().uuidString)", isDirectory: true)
        let dstMediaDir = fm.temporaryDirectory.appendingPathComponent("memtree-v0190-dst-media-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: srcMediaDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: srcMediaDir)
            try? fm.removeItem(at: dstMediaDir)
        }

        let mediaPayload = Data("synthetic-png-bytes-v0190".utf8)
        let sampleFile = srcMediaDir.appendingPathComponent("diagram_01.png")
        try mediaPayload.write(to: sampleFile)

        let dbA = try AppDatabase.inMemory()
        let outlineA = OutlineRepository(dbA)
        let doc = try outlineA.createDocument(title: "v0.19.0 Archive Map")
        let docID = try #require(doc.id)
        _ = try outlineA.insertNode(documentID: docID, .lastChild(of: nil), content: "Key Concept ![](diagram_01.png)")

        let archiveURL = try FullArchiveBackupController.exportArchive(database: dbA, mediaDirectory: srcMediaDir)
        defer { try? fm.removeItem(at: archiveURL) }
        #expect(fm.fileExists(atPath: archiveURL.path))

        let dbB = try AppDatabase.inMemory()
        let restoredMediaCount = try FullArchiveBackupController.restoreArchive(
            at: archiveURL,
            into: dbB,
            mediaDirectory: dstMediaDir
        )
        #expect(restoredMediaCount == 1)

        let restoredDocs = try dbB.reader.read { try OutlineRepository.allDocuments($0) }
        #expect(restoredDocs.contains(where: { $0.title == "v0.19.0 Archive Map" }))
        let restoredFile = dstMediaDir.appendingPathComponent("diagram_01.png")
        #expect(try Data(contentsOf: restoredFile) == mediaPayload)
    }
}
