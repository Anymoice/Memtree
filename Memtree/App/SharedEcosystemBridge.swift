import Foundation
import MindAnkiCore
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Shared storage bridge between the Memtree main app, WidgetKit extension, and Share Extension.
/// Uses App Group container when provisioned, with graceful UserDefaults fallback for unsigned/ad-hoc builds.
enum SharedEcosystemStorage {
    static let appGroupID = "group.com.anymoice.memtree"
    static let snapshotFilename = "widget-snapshot.json"
    static let inboxFilename = "shared-inbox.json"
    private static let snapshotDefaultsKey = "memtree.shared.widgetSnapshot"
    private static let inboxDefaultsKey = "memtree.shared.inboxQueue"

    private static var containerDirectory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static func saveWidgetSnapshot(_ snapshot: SharedWidgetSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(snapshot) else { return }
        if let dir = containerDirectory {
            let url = dir.appendingPathComponent(snapshotFilename)
            try? data.write(to: url, options: .atomic)
        }
        sharedDefaults.set(data, forKey: snapshotDefaultsKey)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func loadWidgetSnapshot() -> SharedWidgetSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let dir = containerDirectory {
            let url = dir.appendingPathComponent(snapshotFilename)
            if let data = try? Data(contentsOf: url),
               let snap = try? decoder.decode(SharedWidgetSnapshot.self, from: data) {
                return snap
            }
        }
        if let data = sharedDefaults.data(forKey: snapshotDefaultsKey),
           let snap = try? decoder.decode(SharedWidgetSnapshot.self, from: data) {
            return snap
        }
        return SharedWidgetSnapshot()
    }

    static func enqueueInboxItem(_ item: SharedInboxItem) {
        var queue = loadInboxQueue()
        queue.append(item)
        saveInboxQueue(queue)
    }

    static func loadInboxQueue() -> [SharedInboxItem] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let dir = containerDirectory {
            let url = dir.appendingPathComponent(inboxFilename)
            if let data = try? Data(contentsOf: url),
               let items = try? decoder.decode([SharedInboxItem].self, from: data) {
                return items
            }
        }
        if let data = sharedDefaults.data(forKey: inboxDefaultsKey),
           let items = try? decoder.decode([SharedInboxItem].self, from: data) {
            return items
        }
        return []
    }

    static func saveInboxQueue(_ items: [SharedInboxItem]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(items) else { return }
        if let dir = containerDirectory {
            let url = dir.appendingPathComponent(inboxFilename)
            try? data.write(to: url, options: .atomic)
        }
        sharedDefaults.set(data, forKey: inboxDefaultsKey)
    }

    static func drainInboxQueue() -> [SharedInboxItem] {
        let items = loadInboxQueue()
        if !items.isEmpty {
            saveInboxQueue([])
        }
        return items
    }
}

extension AppModel {

    /// Pushes current study counts, check-in level, countdown, and todos to WidgetKit.
    func publishWidgetSnapshot() {
        let totalNew = library.counts.values.reduce(0) { $0 + $1.newAvailable }
        let totalDue = library.counts.values.reduce(0) { $0 + $1.review + $1.learning }
        let level = checkInState.currentLevel
        let cal = Calendar.current
        let daysLeft: Int? = countdownGoal.map { goal in
            let startToday = cal.startOfDay(for: .now)
            let startTarget = cal.startOfDay(for: goal.targetDate)
            return max(0, cal.dateComponents([.day], from: startToday, to: startTarget).day ?? 0)
        }
        let widgetTodos = activeHomeTodos.prefix(4).map {
            SharedWidgetTodo(id: $0.id, title: $0.title, isCompleted: $0.isCompleted)
        }
        let snap = SharedWidgetSnapshot(
            dueCardCount: totalDue,
            newCardCount: totalNew,
            streakDays: checkInState.currentStreak(),
            totalCheckInDays: checkInState.totalDays,
            levelNumber: level.level,
            levelTitle: level.title,
            levelHexColor: level.hexColor,
            countdownTitle: countdownGoal?.title,
            countdownDaysLeft: daysLeft,
            todos: widgetTodos,
            updatedAt: .now
        )
        SharedEcosystemStorage.saveWidgetSnapshot(snap)
    }

    /// Imports any items queued by the system Share Extension into the「收集箱」mind map or a standalone flashcard.
    func drainSharedInbox() {
        guard database != nil else { return }
        let items = SharedEcosystemStorage.drainInboxQueue()
        guard !items.isEmpty else { return }
        for item in items {
            ingestSharedInboxItem(item)
        }
        info("已从系统分享导入 \(items.count) 条内容至 Memtree")
    }

    /// Handles `memtree://` deep links from WidgetKit, Spotlight, and the Share Extension.
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "memtree" else { return }
        bootstrap()
        let host = url.host?.lowercased() ?? ""
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryMap = Dictionary(
            uniqueKeysWithValues: (components?.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )

        switch host {
        case "review":
            tab = .cards
        case "home", "todos":
            tab = .mindMap
        case "node":
            if let idStr = url.pathComponents.dropFirst().first,
               let nodeID = RowID(idStr),
               let loc = try? outline.nodeLocation(nodeID: nodeID) {
                open(loc.documentID, revealing: nodeID)
            }
        case "inbox":
            let title = queryMap["title"] ?? queryMap["text"] ?? "外部收集"
            let body = queryMap["body"] ?? ""
            let sourceURL = queryMap["url"]
            let dest: SharedInboxItem.Destination = (queryMap["dest"] == "card") ? .standaloneCard : .inboxMindMap
            ingestSharedInboxItem(SharedInboxItem(title: title, body: body, sourceURL: sourceURL, destination: dest))
            info(dest == .standaloneCard ? "已从分享创建闪卡" : "已收录至「收集箱」思维导图")
        default:
            break
        }
    }

    private func ingestSharedInboxItem(_ item: SharedInboxItem) {
        guard database != nil else { return }
        let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? (item.sourceURL ?? "外部收集") : cleanTitle

        switch item.destination {
        case .standaloneCard:
            let payload = StandaloneCardPayload(
                kind: .qa,
                prompt: finalTitle,
                answer: item.body.isEmpty ? (item.sourceURL ?? "") : item.body,
                explanation: item.sourceURL ?? ""
            )
            _ = try? outline.createStandaloneCard(
                deckID: nil,
                newDeckTitle: "收集箱闪卡",
                folderID: nil,
                payload: payload
            )
        case .inboxMindMap:
            do {
                let inboxDoc: Document
                if let existing = library.documents.first(where: { $0.title == "收集箱" && !$0.isCardDeck }) {
                    inboxDoc = existing
                } else {
                    inboxDoc = try outline.createDocument(title: "收集箱")
                }
                guard let docID = inboxDoc.id else { return }
                let inserted = try outline.insertNode(documentID: docID, .lastChild(of: nil), content: finalTitle)
                if let nid = inserted.id {
                    if !item.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        _ = try? outline.updateNode(nid, note: .some(item.body))
                    }
                    if let urlStr = item.sourceURL, !urlStr.isEmpty {
                        try? outline.setNodeLink(nid, url: urlStr, title: "来源链接")
                    }
                }
            } catch {
                show(error)
            }
        }
    }
}
