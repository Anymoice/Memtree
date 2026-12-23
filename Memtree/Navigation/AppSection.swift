import SwiftUI

/// Four top-level tabs of Memtree, in fixed user-facing order across macOS & iOS:
/// 1. 文件 (mind maps, imported Anki decks & custom-coloured folders)
/// 2. 卡片 (merged daily review + card browser)
/// 3. 统计 (reviews, FSRS retention & paste-filtered edited characters)
/// 4. 设置
enum AppSection: String, Hashable, Identifiable, CaseIterable {
    case mindMap
    case cards
    case statistics
    case settings

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .mindMap: "文件"
        case .cards: "卡片"
        case .statistics: "统计"
        case .settings: "我的"
        }
    }

    var labelText: String {
        switch self {
        case .mindMap: "文件"
        case .cards: "卡片"
        case .statistics: "统计"
        case .settings: "我的"
        }
    }

    var systemImage: String {
        switch self {
        case .mindMap: "folder"
        case .cards: "rectangle.stack"
        case .statistics: "chart.bar.xaxis"
        case .settings: "person.crop.circle"
        }
    }

    var shortcutKey: KeyEquivalent {
        switch self {
        case .mindMap: "1"
        case .cards: "2"
        case .statistics: "3"
        case .settings: "4"
        }
    }
}
