import SwiftUI

/// Top-level destinations. macOS shows them in the sidebar; iPhone in the tab bar.
enum AppSection: Hashable, Identifiable, CaseIterable {
    case today
    case library
    case cardBrowser
    case statistics
    case settings

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .today: "今日复习"
        case .library: "文档库"
        case .cardBrowser: "卡片浏览器"
        case .statistics: "学习统计"
        case .settings: "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .today: "sun.max"
        case .library: "folder"
        case .cardBrowser: "rectangle.stack"
        case .statistics: "chart.bar.xaxis"
        case .settings: "gearshape"
        }
    }
}
