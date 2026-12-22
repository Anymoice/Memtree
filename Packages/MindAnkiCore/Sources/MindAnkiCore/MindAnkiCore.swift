// Umbrella module: `import MindAnkiCore` gives the app target the whole domain layer.
@_exported import MindAnkiApkg
@_exported import MindAnkiDatabase
@_exported import MindAnkiFSRS
@_exported import MindAnkiModels
@_exported import MindAnkiSync

public enum MindAnkiCoreInfo {
    /// Bumped whenever the on-disk schema gains a migration.
    public static let schemaVersion = 6
}
