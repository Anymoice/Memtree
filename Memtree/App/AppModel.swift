import MindAnkiCore
import Observation
import SwiftUI

/// Process-wide application state. Owns the database and the current navigation selection.
@MainActor
@Observable
final class AppModel {
    enum LaunchState {
        case launching
        case ready(AppDatabase)
        case failed(String)
    }

    private(set) var launchState: LaunchState = .launching
    var selection: AppSection? = .today

    var database: AppDatabase? {
        if case let .ready(db) = launchState { return db }
        return nil
    }

    /// Opens (and migrates) the on-disk database. Idempotent.
    func bootstrap() {
        guard case .launching = launchState else { return }
        do {
            launchState = .ready(try AppDatabase.openShared())
        } catch {
            launchState = .failed(String(describing: error))
        }
    }

    /// In-memory model for SwiftUI previews.
    static func preview() -> AppModel {
        let model = AppModel()
        if let db = try? AppDatabase.inMemory() {
            model.launchState = .ready(db)
        }
        return model
    }
}
