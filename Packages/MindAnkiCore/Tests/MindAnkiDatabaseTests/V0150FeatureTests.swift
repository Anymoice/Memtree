import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing

@Suite("v0.15.0 Core Features (18 Themes, 9-Slot Markers, 12-Level Check-In, Full-Data Sync)")
struct V0150FeatureTests {
    @Test("Six original rainbow schemes & 9-slot marker rows")
    func themesAndNineSlotMarkers() {
        let schemes = MapRainbowScheme.allCases.filter { $0 != .none }
        #expect(schemes.count == 6)
        #expect(schemes.map(\.title) == ["极光", "峡湾", "植境", "陶韵", "珊瑚", "暮绸"])
        for scheme in schemes {
            #expect(scheme.branches.count == 7)
        }

        // 9-slot rows for dots, priorities, progress, and flags (total 72)
        #expect(NodeMarker.allCases.count == 72)
        #expect(NodeMarker.markers(in: .colorDot).count == 9)
        #expect(NodeMarker.markers(in: .priority).count == 9)
        #expect(NodeMarker.markers(in: .progress).count == 9)
        #expect(NodeMarker.markers(in: .symbol).count == 29)
        #expect(NodeMarker.markers(in: .sticker).count == 16)
    }

    @Test("12-level check-in ladder reaches max Lv.12 at 356 days and enforces 5-card or 10-min rule")
    func checkInLadderAndRules() {
        #expect(CheckInLevel.ladder.count == 12)
        #expect(CheckInLevel.ladder.last?.level == 12)
        #expect(CheckInLevel.ladder.last?.requiredDays == 356)
        #expect(CheckInLevel.level(forTotalDays: 0).level == 1)
        #expect(CheckInLevel.level(forTotalDays: 355).level == 11)
        #expect(CheckInLevel.level(forTotalDays: 356).level == 12)

        let now = Date(timeIntervalSince1970: 1_766_500_000)
        var state = CheckInState()
        #expect(!state.canCheckInToday(todayReviews: 4, now: now))
        #expect(state.canCheckInToday(todayReviews: 5, now: now))

        state.recordUsage(seconds: 600, now: now)
        #expect(state.canCheckInToday(todayReviews: 0, now: now))
        let didCheckIn = state.checkIn(on: now)
        #expect(didCheckIn)
        #expect(state.isCheckedIn(on: now))
        #expect(state.totalDays == 1)
        #expect(state.currentStreak(asOf: now) == 1)
    }

    @Test("CheckInState conflict-free merge unions dates across devices")
    func checkInConflictFreeMerge() {
        let local = CheckInState(checkedDates: ["2026-12-20", "2026-12-21"], todayDateKey: "2026-12-23", todayUsageSeconds: 240, updatedAt: 100)
        let remote = CheckInState(checkedDates: ["2026-12-21", "2026-12-22", "2026-12-23"], todayDateKey: "2026-12-23", todayUsageSeconds: 610, updatedAt: 200)
        let merged = CheckInState.merge(local, remote)
        #expect(merged.checkedDates == ["2026-12-20", "2026-12-21", "2026-12-22", "2026-12-23"])
        #expect(merged.todayUsageSeconds == 610)
        #expect(merged.totalDays == 4)
    }

    @Test("Full-data SyncSnapshot exports and merges writing stats, profile, check-in, and todos")
    func fullDataSyncRoundTrip() throws {
        let dbA = try AppDatabase.inMemory()
        let dbB = try AppDatabase.inMemory()
        let settingsA = SettingsRepository(dbA)
        let settingsB = SettingsRepository(dbB)
        let outlineA = OutlineRepository(dbA)
        let statsA = StatisticsRepository(dbA)

        // Device A: document + writing stats + profile + check-in day 1 + todo A
        let docA = try outlineA.createDocument(title: "考研政治")
        try statsA.recordTypedCharacters(320, documentID: docA.id!)
        try settingsA.setUserProfile(UserProfile(nickname: "Alice", bio: "冲刺", avatarEmoji: "🚀", updatedAt: 200))
        try settingsA.setCheckInState(CheckInState(checkedDates: ["2026-12-20"], todayDateKey: "2026-12-23", todayUsageSeconds: 180, updatedAt: 100))
        try settingsA.setHomeTodos([HomeTodoItem(title: "背诵马原", isCompleted: false, updatedAt: 200)])

        // Device B: different check-in day + different todo
        try settingsB.setUserProfile(UserProfile(nickname: "OldName", bio: "", avatarEmoji: "🌱", updatedAt: 50))
        try settingsB.setCheckInState(CheckInState(checkedDates: ["2026-12-21"], todayDateKey: "2026-12-23", todayUsageSeconds: 420, updatedAt: 150))
        try settingsB.setHomeTodos([HomeTodoItem(title: "刷英语真题", isCompleted: false, updatedAt: 180)])

        let snapA = try SyncRepository(dbA).exportSnapshot()
        #expect((snapA.writingStats?.count ?? 0) >= 1)

        let (unified, _) = try SyncRepository(dbB).mergeSnapshot(snapA)
        #expect((unified.writingStats?.first?.typedChars ?? 0) == 320)

        let mergedProfile = settingsB.userProfile()
        #expect(mergedProfile.nickname == "Alice")
        #expect(mergedProfile.avatarEmoji == "🚀")

        let mergedCheckIn = settingsB.checkInState()
        #expect(mergedCheckIn.checkedDates == ["2026-12-20", "2026-12-21"])
        #expect(mergedCheckIn.todayUsageSeconds == 420)

        let mergedTodos = settingsB.homeTodos()
        #expect(Set(mergedTodos.map(\.title)) == ["背诵马原", "刷英语真题"])
    }

    @Test("Compact mode boundary layout reserves extra vertical clearance to avoid overlap")
    func compactBoundaryClearance() {
        let tree = OutlineTree(nodes: [
            OutlineNode(id: 1, documentID: 1, parentID: nil, sortOrder: 0, content: "节点 A"),
            OutlineNode(id: 2, documentID: 1, parentID: nil, sortOrder: 1, content: "节点 B")
        ])

        let base = MindMapLayout.layout(
            tree: tree,
            root: nil,
            rootSize: CGSize(width: 100, height: 36),
            config: MindMapLayout.Config(structure: .right, compact: true, layoutMode: .tidy)
        ) { _ in CGSize(width: 90, height: 28) }

        let withBoundary = MindMapLayout.layout(
            tree: tree,
            root: nil,
            rootSize: CGSize(width: 100, height: 36),
            config: MindMapLayout.Config(
                structure: .right,
                compact: true,
                layoutMode: .tidy,
                boundaryAnchoredNodeIDs: [2]
            )
        ) { _ in CGSize(width: 90, height: 28) }

        let gapBase = withBoundary.frames[2]!.rect.minY - withBoundary.frames[1]!.rect.maxY
        let gapWithout = base.frames[2]!.rect.minY - base.frames[1]!.rect.maxY
        #expect(gapBase > gapWithout + 20)
    }
}
