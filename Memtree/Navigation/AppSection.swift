import SwiftUI

/// Four top-level tabs of Memtree, in fixed user-facing order:
/// 1. 思维导图 (mind maps, folders & documents)
/// 2. 卡片 (merged daily review + card browser)
/// 3. 学习统计
/// 4. 设置
enum AppSection: String, Hashable, Identifiable, CaseIterable {
    case mindMap
    case cards
    case statistics
    case settings

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .mindMap: "思维导图"
        case .cards: "卡片"
        case .statistics: "学习统计"
        case .settings: "设置"
        }
    }

    var labelText: String {
        switch self {
        case .mindMap: "思维导图"
        case .cards: "卡片"
        case .statistics: "学习统计"
        case .settings: "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .mindMap: "point.3.connected.trianglepath.dotted"
        case .cards: "rectangle.stack"
        case .statistics: "chart.bar.xaxis"
        case .settings: "gearshape"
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
