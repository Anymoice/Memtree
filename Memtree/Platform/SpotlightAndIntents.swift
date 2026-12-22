import AppIntents
import CoreSpotlight
import Foundation
import MindAnkiCore
import UniformTypeIdentifiers

// MARK: - CoreSpotlight System-Level Search Indexer

/// Indexes Mind Map documents and card/heading/note outline nodes into Apple `CoreSpotlight`
/// so users can jump straight to any knowledge node from macOS `⌘Space` or iOS Home Screen pull-down search.
enum SpotlightIndexer {
    nonisolated static let domainIdentifier = "com.anymoice.memtree.library"

    nonisolated static func makeIdentifier(documentID: RowID, nodeID: RowID? = nil) -> String {
        if let nodeID {
            return "memtree://open?doc=\(documentID)&node=\(nodeID)"
        }
        return "memtree://open?doc=\(documentID)"
    }

    nonisolated static func parseIdentifier(_ identifier: String) -> (documentID: RowID, nodeID: RowID?)? {
        guard let components = URLComponents(string: identifier),
              components.scheme == "memtree",
              let items = components.queryItems,
              let docStr = items.first(where: { $0.name == "doc" })?.value,
              let docID = RowID(docStr) else {
            return nil
        }
        let nodeID = items.first(where: { $0.name == "node" })?.value.flatMap(RowID.init)
        return (docID, nodeID)
    }

    static func reindex(database: AppDatabase, enabled: Bool) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        guard enabled else {
            Task.detached(priority: .utility) {
                try? await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domainIdentifier])
            }
            return
        }

        Task.detached(priority: .utility) {
            do {
                let outline = OutlineRepository(database)
                let docs = try outline.documents()
                var items: [CSSearchableItem] = []
                items.reserveCapacity(min(docs.count * 12, 500))

                for doc in docs {
                    guard let docID = doc.id else { continue }
                    let nodes = try outline.nodes(in: docID)

                    // 1. Document item
                    let docAttrs = CSSearchableItemAttributeSet(contentType: .text)
                    docAttrs.title = doc.title
                    let previewTopics = nodes.prefix(6)
                        .map { MathAndMediaFormatter.stripImageMarkdown(ClozeRenderer.plainText($0.content)) }
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    docAttrs.contentDescription = previewTopics.isEmpty ? "Memtree 思维导图" : previewTopics
                    items.append(CSSearchableItem(
                        uniqueIdentifier: makeIdentifier(documentID: docID),
                        domainIdentifier: domainIdentifier,
                        attributeSet: docAttrs
                    ))

                    // 2. Key nodes (card-enabled, heading nodes, or note-bearing nodes, capped for lightness)
                    for node in nodes where items.count < 480 {
                        guard let nodeID = node.id else { continue }
                        let isImportant = node.qaCardMode != .none || node.heading > 0 || node.hasNote || ClozeParser.containsCloze(node.content)
                        guard isImportant else { continue }
                        let plain = MathAndMediaFormatter.stripImageMarkdown(ClozeRenderer.plainText(node.content))
                        guard !plain.isEmpty else { continue }

                        let attrs = CSSearchableItemAttributeSet(contentType: .text)
                        attrs.title = plain
                        let notePreview = node.note.map { MathAndMediaFormatter.stripImageMarkdown($0) } ?? ""
                        attrs.contentDescription = notePreview.isEmpty ? "所属导图：\(doc.title)" : "\(doc.title) — \(notePreview)"
                        items.append(CSSearchableItem(
                            uniqueIdentifier: makeIdentifier(documentID: docID, nodeID: nodeID),
                            domainIdentifier: domainIdentifier,
                            attributeSet: attrs
                        ))
                    }
                }

                let index = CSSearchableIndex.default()
                try await index.deleteSearchableItems(withDomainIdentifiers: [domainIdentifier])
                if !items.isEmpty {
                    try await index.indexSearchableItems(items)
                }
            } catch {
                // Spotlight indexing is best-effort and never blocks user work.
            }
        }
    }
}

// MARK: - Apple App Intents & Shortcuts Integration

extension Notification.Name {
    static let memtreeShortcutStartReview = Notification.Name("com.anymoice.memtree.shortcut.startReview")
    static let memtreeShortcutCreateMap = Notification.Name("com.anymoice.memtree.shortcut.createMap")
}

struct StartDailyReviewIntent: AppIntent {
    static var title: LocalizedStringResource { "开始今日卡片复习" }
    static var description: IntentDescription {
        IntentDescription("打开 Memtree 并立即开始今日 FSRS 到期闪卡复习。")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .memtreeShortcutStartReview, object: nil)
        return .result()
    }
}

struct CreateMindMapIntent: AppIntent {
    static var title: LocalizedStringResource { "新建思维导图" }
    static var description: IntentDescription {
        IntentDescription("在 Memtree 中快速创建并打开一份新思维导图。")
    }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "导图标题", default: "新建思维导图")
    var mapTitle: String

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(
            name: .memtreeShortcutCreateMap,
            object: nil,
            userInfo: ["title": mapTitle]
        )
        return .result()
    }
}

struct MemtreeShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDailyReviewIntent(),
            phrases: [
                "在 \(.applicationName) 开始今日复习",
                "用 \(.applicationName) 复习卡片",
            ],
            shortTitle: "今日复习",
            systemImageName: "rectangle.stack"
        )
        AppShortcut(
            intent: CreateMindMapIntent(),
            phrases: [
                "在 \(.applicationName) 新建思维导图",
                "用 \(.applicationName) 创建导图",
            ],
            shortTitle: "新建思维导图",
            systemImageName: "point.3.connected.trianglepath.dotted"
        )
    }
}
