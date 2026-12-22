import Foundation
import MindAnkiCore
import Observation
import SwiftUI

/// Appearance override selectable in Settings.
enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// User-facing preferences persisted in `UserDefaults` and observed across UI views.
@MainActor
@Observable
final class AppPreferences {
    private let defaults: UserDefaults

    var appearance: AppAppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    var defaultViewMode: DocumentViewMode {
        didSet { defaults.set(defaultViewMode.rawValue, forKey: DocumentViewMode.defaultsKey) }
    }

    var defaultMapStructure: MapStructure {
        didSet { defaults.set(defaultMapStructure.rawValue, forKey: Keys.mapStructure) }
    }

    var defaultMapTheme: MapTheme {
        didSet { defaults.set(defaultMapTheme.rawValue, forKey: Keys.mapTheme) }
    }

    var defaultMapEdge: MapEdgeStyle {
        didSet { defaults.set(defaultMapEdge.rawValue, forKey: Keys.mapEdge) }
    }

    var defaultMapNodeShape: MapNodeShape {
        didSet { defaults.set(defaultMapNodeShape.rawValue, forKey: Keys.mapNodeShape) }
    }

    var defaultDailyNewLimit: Int {
        didSet { defaults.set(defaultDailyNewLimit, forKey: Keys.dailyNewLimit) }
    }

    /// When `true`, tapping "困难" in 3-option review triggers FSRS relearning (`.again`);
    /// when `false`, it applies the FSRS `.hard` interval penalty without resetting.
    var hardTriggersRelearn: Bool {
        didSet { defaults.set(hardTriggersRelearn, forKey: Keys.hardTriggersRelearn) }
    }

    var showIntervalPreview: Bool {
        didSet { defaults.set(showIntervalPreview, forKey: Keys.showIntervalPreview) }
    }

    var enableHaptics: Bool {
        didSet { defaults.set(enableHaptics, forKey: Keys.enableHaptics) }
    }

    /// Controls whether deliberate swipe gestures on the review card can grade cards.
    var enableSwipeToGrade: Bool {
        didSet { defaults.set(enableSwipeToGrade, forKey: Keys.enableSwipeToGrade) }
    }

    var showCanvasGrid: Bool {
        didSet { defaults.set(showCanvasGrid, forKey: Keys.showCanvasGrid) }
    }

    /// Reveals multi-item branch cards item-by-item on Space / tap before grading.
    var progressiveBranchReveal: Bool {
        didSet { defaults.set(progressiveBranchReveal, forKey: Keys.progressiveBranchReveal) }
    }

    /// Automatically speaks the card via offline `AVSpeechSynthesizer` upon flipping.
    var autoSpeakOnReveal: Bool {
        didSet { defaults.set(autoSpeakOnReveal, forKey: Keys.autoSpeakOnReveal) }
    }

    /// Indexes documents and key mind-map nodes into system `CoreSpotlight`.
    var enableSpotlightIndexing: Bool {
        didSet { defaults.set(enableSpotlightIndexing, forKey: Keys.enableSpotlightIndexing) }
    }

    /// Controls whether scrolling upward on iOS collapses/minimizes the bottom Liquid Glass tab bar.
    var collapseTabBarOnScroll: Bool {
        didSet { defaults.set(collapseTabBarOnScroll, forKey: Keys.collapseTabBarOnScroll) }
    }

    /// Ordered section raw-value identifiers on the `统计` dashboard.
    var statisticsSectionOrder: [String] {
        didSet { defaults.set(statisticsSectionOrder, forKey: Keys.statsOrder) }
    }

    /// Hidden section raw-value identifiers on the `统计` dashboard.
    var hiddenStatisticsSections: Set<String> {
        didSet { defaults.set(Array(hiddenStatisticsSections).sorted(), forKey: Keys.statsHidden) }
    }

    private var customFlagNames: [Int: String] {
        didSet {
            let dict = Dictionary(uniqueKeysWithValues: customFlagNames.map { ("\($0.key)", $0.value) })
            defaults.set(dict, forKey: Keys.flagNames)
        }
    }

    private enum Keys {
        static let appearance = "app.appearance"
        static let mapStructure = "mindmap.defaultStructure"
        static let mapTheme = "mindmap.defaultTheme"
        static let mapEdge = "mindmap.defaultEdge"
        static let mapNodeShape = "mindmap.defaultNodeShape"
        static let dailyNewLimit = "cards.defaultDailyNewLimit"
        static let hardTriggersRelearn = "review.hardTriggersRelearn"
        static let showIntervalPreview = "review.showIntervalPreview"
        static let enableHaptics = "review.enableHaptics"
        static let enableSwipeToGrade = "review.enableSwipeToGrade"
        static let showCanvasGrid = "mindmap.showCanvasGrid"
        static let progressiveBranchReveal = "review.progressiveBranchReveal"
        static let autoSpeakOnReveal = "review.autoSpeakOnReveal"
        static let enableSpotlightIndexing = "system.enableSpotlightIndexing"
        static let collapseTabBarOnScroll = "ui.collapseTabBarOnScroll"
        static let statsOrder = "stats.sectionOrder"
        static let statsHidden = "stats.hiddenSections"
        static let flagNames = "cards.flagNames"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: Keys.appearance).flatMap(AppAppearanceMode.init(rawValue:)) ?? .system
        defaultViewMode = defaults.string(forKey: DocumentViewMode.defaultsKey).flatMap(DocumentViewMode.init(rawValue:)) ?? .mindMap
        defaultMapStructure = defaults.string(forKey: Keys.mapStructure).map(MapStructure.compatible(rawValue:)) ?? .balanced
        defaultMapTheme = defaults.string(forKey: Keys.mapTheme).map(MapTheme.compatible(rawValue:)) ?? .mistSlate
        defaultMapEdge = defaults.string(forKey: Keys.mapEdge).map(MapEdgeStyle.compatible(rawValue:)) ?? .elbow
        defaultMapNodeShape = defaults.string(forKey: Keys.mapNodeShape).map(MapNodeShape.compatible(rawValue:)) ?? .roundedRect
        let storedLimit = defaults.object(forKey: Keys.dailyNewLimit) as? Int
        defaultDailyNewLimit = max(0, storedLimit ?? Document.defaultDailyNewLimit)
        hardTriggersRelearn = (defaults.object(forKey: Keys.hardTriggersRelearn) as? Bool) ?? true
        showIntervalPreview = (defaults.object(forKey: Keys.showIntervalPreview) as? Bool) ?? true
        enableHaptics = (defaults.object(forKey: Keys.enableHaptics) as? Bool) ?? true
        enableSwipeToGrade = (defaults.object(forKey: Keys.enableSwipeToGrade) as? Bool) ?? true
        showCanvasGrid = (defaults.object(forKey: Keys.showCanvasGrid) as? Bool) ?? true
        progressiveBranchReveal = (defaults.object(forKey: Keys.progressiveBranchReveal) as? Bool) ?? true
        autoSpeakOnReveal = (defaults.object(forKey: Keys.autoSpeakOnReveal) as? Bool) ?? false
        enableSpotlightIndexing = (defaults.object(forKey: Keys.enableSpotlightIndexing) as? Bool) ?? true
        collapseTabBarOnScroll = (defaults.object(forKey: Keys.collapseTabBarOnScroll) as? Bool) ?? true
        statisticsSectionOrder = defaults.stringArray(forKey: Keys.statsOrder) ?? []
        hiddenStatisticsSections = Set(defaults.stringArray(forKey: Keys.statsHidden) ?? [])
        if let raw = defaults.dictionary(forKey: Keys.flagNames) as? [String: String] {
            var parsed: [Int: String] = [:]
            for (k, v) in raw {
                if let idx = Int(k), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parsed[idx] = v.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            customFlagNames = parsed
        } else {
            customFlagNames = [:]
        }
    }

    func flagName(_ flag: CardFlag) -> String {
        if flag == .none { return "无旗标" }
        if let custom = customFlagNames[flag.rawValue], !custom.isEmpty { return custom }
        return flag.defaultName
    }

    func setFlagName(_ name: String, for flag: CardFlag) {
        guard flag != .none else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == flag.defaultName {
            customFlagNames.removeValue(forKey: flag.rawValue)
        } else {
            customFlagNames[flag.rawValue] = trimmed
        }
    }

    func resetFlagNames() {
        customFlagNames = [:]
    }
}
