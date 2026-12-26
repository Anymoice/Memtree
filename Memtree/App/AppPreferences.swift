import Foundation
import MindAnkiCore
import Observation
import SwiftUI

/// Appearance override selectable in Settings.
enum AppAppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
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

/// Customizable bottom tools displayed below the rating buttons on the flashcard review screen.
enum ReviewToolItem: String, CaseIterable, Identifiable, Codable, Sendable {
    case scratchpad
    case speak
    case mnemonic
    case edit
    case star
    case flag
    case familiar
    case more

    var id: Self { self }

    var title: String {
        switch self {
        case .scratchpad: "画板"
        case .speak: "朗读"
        case .mnemonic: "助记"
        case .edit: "编辑"
        case .star: "收藏"
        case .flag: "旗标"
        case .familiar: "熟悉"
        case .more: "更多"
        }
    }

    var systemImage: String {
        switch self {
        case .scratchpad: "pencil.tip.crop.circle"
        case .speak: "speaker.wave.2"
        case .mnemonic: "lightbulb"
        case .edit: "pencil"
        case .star: "star"
        case .flag: "flag"
        case .familiar: "checkmark.seal"
        case .more: "ellipsis.circle"
        }
    }
}

enum ReviewTextAlignment: String, CaseIterable, Identifiable, Codable, Sendable {
    case leading
    case center
    case trailing

    var id: Self { self }

    var title: String {
        switch self {
        case .leading: "左对齐"
        case .center: "居中"
        case .trailing: "右对齐"
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: .topLeading
        case .center: .top
        case .trailing: .topTrailing
        }
    }
}

enum ReviewCardBgPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case systemDefault
    case warmPaper
    case mintMist
    case skyWash
    case lavender
    case obsidian

    var id: Self { self }

    var title: String {
        switch self {
        case .systemDefault: "默认"
        case .warmPaper: "暖纸"
        case .mintMist: "青雾"
        case .skyWash: "晴空"
        case .lavender: "浅薰"
        case .obsidian: "墨黑"
        }
    }

    func fillColor(for colorScheme: ColorScheme) -> Color {
        switch self {
        case .systemDefault:
            return Theme.cardBackground
        case .warmPaper:
            return colorScheme == .dark ? Color(hex: 0x2B251D) : Color(hex: 0xFBF6EC)
        case .mintMist:
            return colorScheme == .dark ? Color(hex: 0x1A2925) : Color(hex: 0xEFF8F4)
        case .skyWash:
            return colorScheme == .dark ? Color(hex: 0x1A2433) : Color(hex: 0xEFF5FD)
        case .lavender:
            return colorScheme == .dark ? Color(hex: 0x241F32) : Color(hex: 0xF5F1FD)
        case .obsidian:
            return Color(hex: 0x16181F)
        }
    }

    var swatchColor: Color {
        switch self {
        case .systemDefault: Color(hex: 0xE5E7EB)
        case .warmPaper: Color(hex: 0xF5E7CC)
        case .mintMist: Color(hex: 0xCBEAD9)
        case .skyWash: Color(hex: 0xC9E0FA)
        case .lavender: Color(hex: 0xDCD0FA)
        case .obsidian: Color(hex: 0x1E222B)
        }
    }

    var forcesDarkForeground: Bool {
        self == .obsidian
    }
}

enum ReviewGradeColorOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case red
    case orange
    case amber
    case blue
    case indigo
    case teal
    case green
    case mint
    case purple
    case pink

    var id: Self { self }

    var title: String {
        switch self {
        case .red: "珊瑚红"
        case .orange: "活力橙"
        case .amber: "琥珀黄"
        case .blue: "晴空蓝"
        case .indigo: "靛青蓝"
        case .teal: "青碧色"
        case .green: "翡翠绿"
        case .mint: "薄荷绿"
        case .purple: "鸢尾紫"
        case .pink: "绯樱粉"
        }
    }

    var color: Color {
        switch self {
        case .red: Color(red: 1.0, green: 0.30, blue: 0.28)
        case .orange: Color(hex: 0xF97316)
        case .amber: Color(hex: 0xD97706)
        case .blue: Color(red: 0.06, green: 0.54, blue: 1.0)
        case .indigo: Color(hex: 0x6366F1)
        case .teal: Color(hex: 0x0D9488)
        case .green: Color(red: 0.16, green: 0.78, blue: 0.38)
        case .mint: Color(hex: 0x10B981)
        case .purple: Color(hex: 0x9333EA)
        case .pink: Color(hex: 0xEC4899)
        }
    }
}

/// Syncable bundle of user preferences stored into `app_settings` for cross-device sync.
struct SyncedPreferencesPayload: Codable, Sendable, Equatable {
    var appearance: AppAppearanceMode = .system
    var defaultDailyNewLimit: Int = Document.defaultDailyNewLimit
    var hardTriggersRelearn: Bool = true
    var showIntervalPreview: Bool = true
    var enableSwipeToGrade: Bool = true
    var progressiveBranchReveal: Bool = true
    var autoSpeakOnReveal: Bool = false
    var autoPlayCardAudio: Bool = true
    var reviewSpeechRate: Double = 0.50
    var reviewFontScale: Double = 1.0
    var reviewCardBgPreset: ReviewCardBgPreset = .systemDefault
    var reviewTextAlignment: ReviewTextAlignment = .leading
    var reviewToolbarOrder: [ReviewToolItem] = ReviewToolItem.allCases
    var reviewHiddenTools: [ReviewToolItem] = []
    var reviewHardColor: ReviewGradeColorOption = .red
    var reviewNormalColor: ReviewGradeColorOption = .blue
    var reviewEasyColor: ReviewGradeColorOption = .green
    var showCardBreadcrumb: Bool = true
    var autoCloseScratchpadOnNextCard: Bool = false
    var burySiblingCards: Bool? = nil
    var listOverlapMode: Bool? = nil
    var updatedAt: TimeInterval = 0
}

/// User-facing preferences persisted in `UserDefaults` and observed across UI views.
@MainActor
@Observable
final class AppPreferences {
    private let defaults: UserDefaults
    var onSyncablePreferenceChanged: (() -> Void)?

    var appearance: AppAppearanceMode {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            onSyncablePreferenceChanged?()
        }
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
        didSet {
            defaults.set(defaultDailyNewLimit, forKey: Keys.dailyNewLimit)
            onSyncablePreferenceChanged?()
        }
    }

    /// When `true`, tapping "困难" in 3-option review triggers FSRS relearning (`.again`);
    /// when `false`, it applies the FSRS `.hard` interval penalty without resetting.
    var hardTriggersRelearn: Bool {
        didSet {
            defaults.set(hardTriggersRelearn, forKey: Keys.hardTriggersRelearn)
            onSyncablePreferenceChanged?()
        }
    }

    var showIntervalPreview: Bool {
        didSet {
            defaults.set(showIntervalPreview, forKey: Keys.showIntervalPreview)
            onSyncablePreferenceChanged?()
        }
    }

    var enableHaptics: Bool {
        didSet { defaults.set(enableHaptics, forKey: Keys.enableHaptics) }
    }

    /// Controls whether deliberate swipe gestures on the review card can grade cards.
    var enableSwipeToGrade: Bool {
        didSet {
            defaults.set(enableSwipeToGrade, forKey: Keys.enableSwipeToGrade)
            onSyncablePreferenceChanged?()
        }
    }

    var showCanvasGrid: Bool {
        didSet { defaults.set(showCanvasGrid, forKey: Keys.showCanvasGrid) }
    }

    /// Reveals multi-item branch cards item-by-item on Space / tap before grading.
    var progressiveBranchReveal: Bool {
        didSet {
            defaults.set(progressiveBranchReveal, forKey: Keys.progressiveBranchReveal)
            onSyncablePreferenceChanged?()
        }
    }

    /// Automatically buries sibling cards from the same node until the next study day after grading one.
    var burySiblingCards: Bool {
        didSet {
            defaults.set(burySiblingCards, forKey: Keys.burySiblingCards)
            onSyncablePreferenceChanged?()
        }
    }

    /// Defaults multi-item branch cards to Cloze-Overlapper-style progressive list masking.
    var listOverlapMode: Bool {
        didSet {
            defaults.set(listOverlapMode, forKey: Keys.listOverlapMode)
            onSyncablePreferenceChanged?()
        }
    }

    /// Automatically speaks the card via offline `AVSpeechSynthesizer` upon flipping.
    var autoSpeakOnReveal: Bool {
        didSet {
            defaults.set(autoSpeakOnReveal, forKey: Keys.autoSpeakOnReveal)
            onSyncablePreferenceChanged?()
        }
    }

    /// Automatically plays embedded card audio clips when shown.
    var autoPlayCardAudio: Bool {
        didSet {
            defaults.set(autoPlayCardAudio, forKey: Keys.autoPlayCardAudio)
            onSyncablePreferenceChanged?()
        }
    }

    /// Speech synthesis rate (`0.35...0.65`, default `0.50`).
    var reviewSpeechRate: Double {
        didSet {
            defaults.set(reviewSpeechRate, forKey: Keys.reviewSpeechRate)
            onSyncablePreferenceChanged?()
        }
    }

    /// Font scale multiplier for flashcard review (`0.80...1.45`, default `1.0`).
    var reviewFontScale: Double {
        didSet {
            defaults.set(reviewFontScale, forKey: Keys.reviewFontScale)
            onSyncablePreferenceChanged?()
        }
    }

    /// Card face background preset on the review screen.
    var reviewCardBgPreset: ReviewCardBgPreset {
        didSet {
            defaults.set(reviewCardBgPreset.rawValue, forKey: Keys.reviewCardBgPreset)
            onSyncablePreferenceChanged?()
        }
    }

    /// Card text alignment on the review screen.
    var reviewTextAlignment: ReviewTextAlignment {
        didSet {
            defaults.set(reviewTextAlignment.rawValue, forKey: Keys.reviewTextAlignment)
            onSyncablePreferenceChanged?()
        }
    }

    /// Ordered list of bottom review toolbar tools.
    var reviewToolbarOrder: [ReviewToolItem] {
        didSet {
            defaults.set(reviewToolbarOrder.map(\.rawValue), forKey: Keys.reviewToolbarOrder)
            onSyncablePreferenceChanged?()
        }
    }

    /// Hidden tools in the bottom review toolbar (`.more` is always shown).
    var reviewHiddenTools: Set<ReviewToolItem> {
        didSet {
            defaults.set(reviewHiddenTools.map(\.rawValue).sorted(), forKey: Keys.reviewHiddenTools)
            onSyncablePreferenceChanged?()
        }
    }

    var reviewHardColor: ReviewGradeColorOption {
        didSet {
            defaults.set(reviewHardColor.rawValue, forKey: Keys.reviewHardColor)
            onSyncablePreferenceChanged?()
        }
    }

    var reviewNormalColor: ReviewGradeColorOption {
        didSet {
            defaults.set(reviewNormalColor.rawValue, forKey: Keys.reviewNormalColor)
            onSyncablePreferenceChanged?()
        }
    }

    var reviewEasyColor: ReviewGradeColorOption {
        didSet {
            defaults.set(reviewEasyColor.rawValue, forKey: Keys.reviewEasyColor)
            onSyncablePreferenceChanged?()
        }
    }

    var showCardBreadcrumb: Bool {
        didSet {
            defaults.set(showCardBreadcrumb, forKey: Keys.showCardBreadcrumb)
            onSyncablePreferenceChanged?()
        }
    }

    var autoCloseScratchpadOnNextCard: Bool {
        didSet {
            defaults.set(autoCloseScratchpadOnNextCard, forKey: Keys.autoCloseScratchpadOnNextCard)
            onSyncablePreferenceChanged?()
        }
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

    var visibleReviewTools: [ReviewToolItem] {
        var order = reviewToolbarOrder
        for item in ReviewToolItem.allCases where !order.contains(item) {
            order.append(item)
        }
        return order.filter { $0 == .more || !reviewHiddenTools.contains($0) }
    }

    func gradeColor(for grade: CardGrade) -> Color {
        switch grade {
        case .hard: reviewHardColor.color
        case .normal: reviewNormalColor.color
        case .easy: reviewEasyColor.color
        }
    }

    func resetReviewToolbar() {
        reviewToolbarOrder = ReviewToolItem.allCases
        reviewHiddenTools = []
    }

    func resetReviewGradeColors() {
        reviewHardColor = .red
        reviewNormalColor = .blue
        reviewEasyColor = .green
    }

    func exportSyncPayload(now: Date = .now) -> SyncedPreferencesPayload {
        SyncedPreferencesPayload(
            appearance: appearance,
            defaultDailyNewLimit: defaultDailyNewLimit,
            hardTriggersRelearn: hardTriggersRelearn,
            showIntervalPreview: showIntervalPreview,
            enableSwipeToGrade: enableSwipeToGrade,
            progressiveBranchReveal: progressiveBranchReveal,
            autoSpeakOnReveal: autoSpeakOnReveal,
            autoPlayCardAudio: autoPlayCardAudio,
            reviewSpeechRate: reviewSpeechRate,
            reviewFontScale: reviewFontScale,
            reviewCardBgPreset: reviewCardBgPreset,
            reviewTextAlignment: reviewTextAlignment,
            reviewToolbarOrder: reviewToolbarOrder,
            reviewHiddenTools: Array(reviewHiddenTools),
            reviewHardColor: reviewHardColor,
            reviewNormalColor: reviewNormalColor,
            reviewEasyColor: reviewEasyColor,
            showCardBreadcrumb: showCardBreadcrumb,
            autoCloseScratchpadOnNextCard: autoCloseScratchpadOnNextCard,
            burySiblingCards: burySiblingCards,
            listOverlapMode: listOverlapMode,
            updatedAt: now.timeIntervalSince1970
        )
    }

    func applySyncPayload(_ payload: SyncedPreferencesPayload) {
        let savedCallback = onSyncablePreferenceChanged
        onSyncablePreferenceChanged = nil
        defer { onSyncablePreferenceChanged = savedCallback }

        appearance = payload.appearance
        defaultDailyNewLimit = payload.defaultDailyNewLimit
        hardTriggersRelearn = payload.hardTriggersRelearn
        showIntervalPreview = payload.showIntervalPreview
        enableSwipeToGrade = payload.enableSwipeToGrade
        progressiveBranchReveal = payload.progressiveBranchReveal
        autoSpeakOnReveal = payload.autoSpeakOnReveal
        autoPlayCardAudio = payload.autoPlayCardAudio
        reviewSpeechRate = min(max(payload.reviewSpeechRate, 0.35), 0.65)
        reviewFontScale = min(max(payload.reviewFontScale, 0.80), 1.45)
        reviewCardBgPreset = payload.reviewCardBgPreset
        reviewTextAlignment = payload.reviewTextAlignment
        reviewToolbarOrder = payload.reviewToolbarOrder.isEmpty ? ReviewToolItem.allCases : payload.reviewToolbarOrder
        reviewHiddenTools = Set(payload.reviewHiddenTools).subtracting([.more])
        reviewHardColor = payload.reviewHardColor
        reviewNormalColor = payload.reviewNormalColor
        reviewEasyColor = payload.reviewEasyColor
        showCardBreadcrumb = payload.showCardBreadcrumb
        autoCloseScratchpadOnNextCard = payload.autoCloseScratchpadOnNextCard
        if let bury = payload.burySiblingCards { burySiblingCards = bury }
        if let overlap = payload.listOverlapMode { listOverlapMode = overlap }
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
        static let burySiblingCards = "review.burySiblingCards"
        static let listOverlapMode = "review.listOverlapMode"
        static let autoSpeakOnReveal = "review.autoSpeakOnReveal"
        static let autoPlayCardAudio = "review.autoPlayCardAudio"
        static let reviewSpeechRate = "review.speechRate"
        static let reviewFontScale = "review.fontScale"
        static let reviewCardBgPreset = "review.cardBgPreset"
        static let reviewTextAlignment = "review.textAlignment"
        static let reviewToolbarOrder = "review.toolbarOrder"
        static let reviewHiddenTools = "review.hiddenTools"
        static let reviewHardColor = "review.hardColor"
        static let reviewNormalColor = "review.normalColor"
        static let reviewEasyColor = "review.easyColor"
        static let showCardBreadcrumb = "review.showCardBreadcrumb"
        static let autoCloseScratchpadOnNextCard = "review.autoCloseScratchpadOnNextCard"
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
        burySiblingCards = (defaults.object(forKey: Keys.burySiblingCards) as? Bool) ?? true
        listOverlapMode = (defaults.object(forKey: Keys.listOverlapMode) as? Bool) ?? false
        autoSpeakOnReveal = (defaults.object(forKey: Keys.autoSpeakOnReveal) as? Bool) ?? false
        autoPlayCardAudio = (defaults.object(forKey: Keys.autoPlayCardAudio) as? Bool) ?? true
        let storedRate = defaults.object(forKey: Keys.reviewSpeechRate) as? Double
        reviewSpeechRate = min(max(storedRate ?? 0.50, 0.35), 0.65)
        let storedFontScale = defaults.object(forKey: Keys.reviewFontScale) as? Double
        reviewFontScale = min(max(storedFontScale ?? 1.0, 0.80), 1.45)
        reviewCardBgPreset = defaults.string(forKey: Keys.reviewCardBgPreset).flatMap(ReviewCardBgPreset.init(rawValue:)) ?? .systemDefault
        reviewTextAlignment = defaults.string(forKey: Keys.reviewTextAlignment).flatMap(ReviewTextAlignment.init(rawValue:)) ?? .leading
        let storedOrder = (defaults.stringArray(forKey: Keys.reviewToolbarOrder) ?? []).compactMap(ReviewToolItem.init(rawValue:))
        var mergedOrder = storedOrder
        for item in ReviewToolItem.allCases where !mergedOrder.contains(item) {
            mergedOrder.append(item)
        }
        reviewToolbarOrder = mergedOrder
        let storedHidden = (defaults.stringArray(forKey: Keys.reviewHiddenTools) ?? []).compactMap(ReviewToolItem.init(rawValue:))
        reviewHiddenTools = Set(storedHidden).subtracting([.more])
        reviewHardColor = defaults.string(forKey: Keys.reviewHardColor).flatMap(ReviewGradeColorOption.init(rawValue:)) ?? .red
        reviewNormalColor = defaults.string(forKey: Keys.reviewNormalColor).flatMap(ReviewGradeColorOption.init(rawValue:)) ?? .blue
        reviewEasyColor = defaults.string(forKey: Keys.reviewEasyColor).flatMap(ReviewGradeColorOption.init(rawValue:)) ?? .green
        showCardBreadcrumb = (defaults.object(forKey: Keys.showCardBreadcrumb) as? Bool) ?? true
        autoCloseScratchpadOnNextCard = (defaults.object(forKey: Keys.autoCloseScratchpadOnNextCard) as? Bool) ?? false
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
