import MindAnkiCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Native cross-platform sensory & tactile feedback helpers (iOS, iPadOS, and macOS Force Touch trackpads).
@MainActor
enum Haptics {
    /// Immediate tactile tick for low-latency spatial canvas hit-testing where gesture handlers run synchronously.
    static func selection(enabled: Bool = true) {
        guard enabled else { return }
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred(intensity: 0.72)
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        #endif
    }

    static func softTap(enabled: Bool = true) {
        guard enabled else { return }
        #if os(iOS)
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
        #endif
    }
}

extension CardGrade {
    /// Native SwiftUI `SensoryFeedback` used by declarative `.sensoryFeedback` on review actions across platforms.
    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .hard: .warning
        case .normal: .success
        case .easy: .impact(weight: .medium)
        }
    }
}

extension View {
    /// Declarative Apple-native `.sensoryFeedback(.selection, trigger:)` gated by user preference across iOS & macOS.
    func nativeSelectionFeedback<T: Equatable>(trigger: T, enabled: Bool = true) -> some View {
        sensoryFeedback(trigger: trigger) { _, _ in
            enabled ? .selection : nil
        }
    }
}
