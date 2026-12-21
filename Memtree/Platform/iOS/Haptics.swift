#if os(iOS)
import MindAnkiCore
import SwiftUI

extension Rating {
    /// Haptic used by `.sensoryFeedback` when the rating button is tapped.
    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .again: .warning
        case .hard: .impact(weight: .light)
        case .good: .success
        case .easy: .impact(weight: .heavy)
        }
    }
}
#endif
