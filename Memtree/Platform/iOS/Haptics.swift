#if os(iOS)
import MindAnkiCore
import SwiftUI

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
