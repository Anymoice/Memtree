import Foundation
import GRDB
import MindAnkiModels

/// Note GUID conventions shared by the exporter and importer.
///
/// - Nodes imported from Anki keep their original GUID (`anki_note_links.anki_guid`).
/// - Other nodes get `mt.<salt>.<nodeID>`: stable across exports, unique per Memtree
///   library (the salt is generated once and stored in `app_settings`), and reversible,
///   so re-importing your own export into the same library updates nodes in place.
/// - A node that is *both* a Q&A card and has clozes exports two notes: the Basic note
///   uses the node GUID and the Cloze note uses `<guid>:cloze`.
public enum ApkgGUID {
    public static let settingsKey = "apkg.guidSalt"
    public static let clozeSuffix = ":cloze"
    static let derivedPrefix = "mt."

    /// The per-library salt, created on demand when `create` is true.
    public static func salt(_ db: Database, create: Bool) throws -> String? {
        if let json = try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = ?", arguments: [settingsKey]),
           let data = json.data(using: .utf8),
           let value = try? JSONDecoder().decode(String.self, from: data), !value.isEmpty {
            return value
        }
        guard create else { return nil }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var generator = SystemRandomNumberGenerator()
        let value = String((0..<10).map { _ in alphabet.randomElement(using: &generator)! })
        let json = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        try db.execute(
            sql: "INSERT INTO app_settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            arguments: [settingsKey, json]
        )
        return value
    }

    public static func derived(nodeID: RowID, salt: String) -> String {
        "\(derivedPrefix)\(salt).\(nodeID)"
    }

    /// Node id encoded in a GUID produced by `derived(nodeID:salt:)` for this `salt`.
    public static func nodeID(fromDerived guid: String, salt: String) -> RowID? {
        let prefix = "\(derivedPrefix)\(salt)."
        guard guid.hasPrefix(prefix) else { return nil }
        return RowID(guid.dropFirst(prefix.count))
    }
}

/// Conversions between Anki's SM-2 style card fields and FSRS memory state.
public enum AnkiSchedulingMap {
    /// Anki ease factors (permille) spanned by the difficulty mapping.
    public static let easeRange: ClosedRange<Double> = 1300...3500

    /// Ease 1300 ‰ (hardest Anki allows) → difficulty 10, 3500 ‰ → difficulty 1, linear in between.
    /// Default ease 2500 ‰ maps to ≈ 5.1, close to FSRS' initial difficulty for "Good".
    public static func difficulty(fromEase factor: Int) -> Double {
        let f = min(max(Double(factor), easeRange.lowerBound), easeRange.upperBound)
        let t = (f - easeRange.lowerBound) / (easeRange.upperBound - easeRange.lowerBound)
        return 10 - t * 9
    }

    /// Inverse of `difficulty(fromEase:)`, rounded to whole permille.
    public static func ease(fromDifficulty difficulty: Double) -> Int {
        let d = min(max(difficulty, 1), 10)
        let t = (10 - d) / 9
        return Int((easeRange.lowerBound + t * (easeRange.upperBound - easeRange.lowerBound)).rounded())
    }

    /// FSRS-5 default initial stability for a first "Good" (w₂), used for learning cards
    /// that carry no memory state.
    public static let initialGoodStability = 3.173
    /// FSRS-5 default initial difficulty for a first "Good".
    public static let initialGoodDifficulty = 5.28
}

/// Fixed ids of the two exported note types, so repeated exports update the same
/// note types in Anki instead of creating "MindAnki Basic-1a2b3" copies.
enum MindAnkiModelIDs {
    static let basic: Int64 = 1_717_171_717_001
    static let cloze: Int64 = 1_717_171_717_002
}
