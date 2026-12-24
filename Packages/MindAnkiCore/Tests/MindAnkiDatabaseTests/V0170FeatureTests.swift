import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("v0.17.0 Features & Tombstone Sync")
struct V0170FeatureTests {

    @Test("HomeTodoItem decodes legacy JSON without isDeleted as false and round-trips tombstones")
    func homeTodoTombstoneCodable() throws {
        let id = UUID()
        let legacyJSON = """
        {
            "id": "\(id.uuidString)",
            "title": "Legacy Task",
            "isCompleted": false,
            "createdAt": 1700000000,
            "updatedAt": 1700000000
        }
        """
        let decodedLegacy = try JSONDecoder().decode(HomeTodoItem.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.id == id)
        #expect(decodedLegacy.title == "Legacy Task")
        #expect(decodedLegacy.isDeleted == false)

        var deleted = decodedLegacy
        deleted.isDeleted = true
        deleted.updatedAt = 1_700_000_500
        let encoded = try JSONEncoder().encode(deleted)
        let roundTripped = try JSONDecoder().decode(HomeTodoItem.self, from: encoded)
        #expect(roundTripped.isDeleted == true)
        #expect(roundTripped.updatedAt == 1_700_000_500)
    }

    @Test("SyncRepository.mergeSnapshot respects HomeTodoItem deletion tombstones and prevents resurrection")
    func homeTodoTombstoneSurvivesBidirectionalSync() throws {
        let sharedID = UUID()
        let t0: TimeInterval = 1_700_000_000
        let t1: TimeInterval = 1_700_000_600
        let t2: TimeInterval = 1_700_001_200

        // Device A creates a todo at t0, then deletes it (tombstone) at t1.
        let dbA = try AppDatabase.inMemory()
        let settingsA = SettingsRepository(dbA)
        let syncA = SyncRepository(dbA)

        let deletedLocal = HomeTodoItem(
            id: sharedID,
            title: "Buy milk",
            isCompleted: false,
            createdAt: Date(timeIntervalSince1970: t0),
            updatedAt: t1,
            isDeleted: true
        )
        try settingsA.setHomeTodos([deletedLocal])

        // Device B still has the older live todo at t0 (stale snapshot).
        let dbB = try AppDatabase.inMemory()
        let settingsB = SettingsRepository(dbB)
        let syncB = SyncRepository(dbB)

        let liveRemote = HomeTodoItem(
            id: sharedID,
            title: "Buy milk",
            isCompleted: false,
            createdAt: Date(timeIntervalSince1970: t0),
            updatedAt: t0,
            isDeleted: false
        )
        try settingsB.setHomeTodos([liveRemote])

        // 1. Device A merges stale remote snapshot from B -> local tombstone MUST win (no resurrection).
        let snapshotB = try syncB.exportSnapshot(now: Date(timeIntervalSince1970: t1))
        let (unifiedFromA, _) = try syncA.mergeSnapshot(snapshotB, now: Date(timeIntervalSince1970: t2))
        let todosA = settingsA.homeTodos()
        let mergedOnA = try #require(todosA.first(where: { $0.id == sharedID }))
        #expect(mergedOnA.isDeleted == true)
        #expect(mergedOnA.updatedAt == t1)

        // 2. Device B merges unified snapshot from A -> tombstone MUST propagate to B.
        _ = try syncB.mergeSnapshot(unifiedFromA, now: Date(timeIntervalSince1970: t2))
        let todosB = settingsB.homeTodos()
        let mergedOnB = try #require(todosB.first(where: { $0.id == sharedID }))
        #expect(mergedOnB.isDeleted == true)
        #expect(mergedOnB.updatedAt == t1)
    }
}
