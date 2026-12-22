import MindAnkiCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Cross-platform tactile feedback helper (fires crisp UIKit haptics on iOS/iPadOS, no-op on macOS).
@MainActor
enum Haptics {
    /// Tactile tick when selecting a mind-map node or switching Liquid Glass tabs on iOS.
    static func selection(enabled: Bool = true) {
        #if os(iOS)
        guard enabled else { return }
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred(intensity: 0.72)
        #endif
    }

    static func softTap(enabled: Bool = true) {
        #if os(iOS)
        guard enabled else { return }
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
        #endif
    }
}

#if os(iOS)
extension CardGrade {
    /// Haptic used by `.sensoryFeedback` when a 3-tier review button is tapped.
    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .hard: .warning
        case .normal: .success
        case .easy: .impact(weight: .medium)
        }
    }
}
#endif
