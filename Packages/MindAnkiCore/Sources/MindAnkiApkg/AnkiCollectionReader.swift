import Foundation
import GRDB

/// Reads any Anki collection SQLite file (schema 11 … 18) into `AnkiCollection`.
public enum AnkiCollectionReader {
    public enum ReadError: Error, Sendable, Equatable, CustomStringConvertible {
        case missingColRow
        case unsupportedSchema(Int)
        case corruptJSON(String)

        public var description: String {
            switch self {
            case .missingColRow: "collection 缺少 col 行"
            case let .unsupportedSchema(v): "不支持的 Anki 数据库版本 \(v)"
            case let .corruptJSON(what): "collection 中的 \(what) JSON 损坏"
            }
        }
    }

    /// Opens a private connection (registering Anki's custom `unicase` collation,
    /// required by schema-18 indexes) and reads everything.
    public static func read(at url: URL) throws -> AnkiCollection {
        let queue = try DatabaseQueue(path: url.path, configuration: configuration())
        return try queue.read { try read(from: $0) }
    }

    public static func configuration() -> Configuration {
        var config = Configuration()
        config.label = "AnkiCollectionReader"
        config.prepareDatabase { db in
            db.add(collation: unicase)
        }
        return config
    }

    /// Anki's `unicase` collation: Unicode case-insensitive ordering.
    public static let unicase = DatabaseCollation("unicase") { lhs, rhs in
        lhs.compare(rhs, options: [.caseInsensitive], locale: nil)
    }

    public static func read(from db: Database) throws -> AnkiCollection {
        guard let col = try Row.fetchOne(db, sql: "SELECT ver, crt FROM col LIMIT 1") else {
            throw ReadError.missingColRow
        }
        let version: Int = col["ver"]
        let crt: Int64 = col["crt"]
        guard (11...18).contains(version) else { throw ReadError.unsupportedSchema(version) }

        let modern = try db.tableExists("notetypes") && db.tableExists("fields") && db.tableExists("templates")
        let decks = modern ? try readModernDecks(db) : try readLegacyDecks(db)
        let notetypes = modern ? try readModernNotetypes(db) : try readLegacyNotetypes(db)

        return AnkiCollection(
            schemaVersion: version,
            createdAt: Date(timeIntervalSince1970: Double(crt)),
            decks: decks,
            notetypes: notetypes,
            notes: try readNotes(db),
            cards: try readCards(db)
        )
    }

    // MARK: Schema 11 (JSON in col)

    static func readLegacyDecks(_ db: Database) throws -> [Int64: AnkiDeck] {
        let json = try jsonObject(db, column: "decks")
        var result: [Int64: AnkiDeck] = [:]
        for (key, value) in json {
            guard let deck = value as? [String: Any], let id = Int64(key) ?? int64(deck["id"]) else { continue }
            let name = deck["name"] as? String ?? "Default"
            result[id] = AnkiDeck(id: id, path: splitDeckName(name, separator: "::"), isFiltered: int64(deck["dyn"]) == 1)
        }
        return result
    }

    static func readLegacyNotetypes(_ db: Database) throws -> [Int64: AnkiNotetype] {
        let json = try jsonObject(db, column: "models")
        var result: [Int64: AnkiNotetype] = [:]
        for (key, value) in json {
            guard let model = value as? [String: Any], let id = Int64(key) ?? int64(model["id"]) else { continue }
            let fields = (model["flds"] as? [[String: Any]] ?? [])
                .sorted { (int64($0["ord"]) ?? 0) < (int64($1["ord"]) ?? 0) }
                .map { $0["name"] as? String ?? "" }
            let templates = (model["tmpls"] as? [[String: Any]] ?? []).enumerated().map { index, t in
                AnkiTemplate(
                    ord: Int(int64(t["ord"]) ?? Int64(index)),
                    name: t["name"] as? String ?? "Card \(index + 1)",
                    questionFormat: t["qfmt"] as? String ?? "",
                    answerFormat: t["afmt"] as? String ?? ""
                )
            }.sorted { $0.ord < $1.ord }
            result[id] = AnkiNotetype(
                id: id,
                name: model["name"] as? String ?? "Note Type",
                kind: int64(model["type"]) == 1 ? .cloze : .standard,
                fieldNames: fields,
                sortFieldIndex: Int(int64(model["sortf"]) ?? 0),
                templates: templates,
                css: model["css"] as? String ?? ""
            )
        }
        return result
    }

    // MARK: Schema 15–18 (dedicated tables, protobuf configs)

    static func readModernDecks(_ db: Database) throws -> [Int64: AnkiDeck] {
        var result: [Int64: AnkiDeck] = [:]
        let hasKind = try db.columns(in: "decks").contains { $0.name == "kind" }
        let sql = hasKind ? "SELECT id, name, kind FROM decks" : "SELECT id, name, NULL AS kind FROM decks"
        for row in try Row.fetchAll(db, sql: sql) {
            let id: Int64 = row["id"]
            let name: String = row["name"]
            // DeckKind { oneof kind { NormalDeck normal = 1; FilteredDeck filtered = 2; } }
            var filtered = false
            if let blob: Data = row["kind"], let fields = try? ProtobufReader.fields(of: blob) {
                filtered = fields.contains { $0.number == 2 }
            }
            result[id] = AnkiDeck(id: id, path: splitDeckName(name, separator: "\u{1F}"), isFiltered: filtered)
        }
        return result
    }

    static func readModernNotetypes(_ db: Database) throws -> [Int64: AnkiNotetype] {
        var fieldsByType: [Int64: [String]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT ntid, name FROM fields ORDER BY ntid, ord") {
            fieldsByType[row["ntid"], default: []].append(row["name"])
        }

        var templatesByType: [Int64: [AnkiTemplate]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT ntid, ord, name, config FROM templates ORDER BY ntid, ord") {
            // CardTemplate.Config { string q_format = 1; string a_format = 2; … }
            let config = try ProtobufReader.fields(of: row["config"] ?? Data())
            templatesByType[row["ntid"], default: []].append(AnkiTemplate(
                ord: row["ord"],
                name: row["name"],
                questionFormat: config.first(1)?.string ?? "",
                answerFormat: config.first(2)?.string ?? ""
            ))
        }

        var result: [Int64: AnkiNotetype] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, name, config FROM notetypes") {
            let id: Int64 = row["id"]
            // Notetype.Config { Kind kind = 1; uint32 sort_field_idx = 2; string css = 3; … }
            let config = try ProtobufReader.fields(of: row["config"] ?? Data())
            result[id] = AnkiNotetype(
                id: id,
                name: row["name"],
                kind: config.first(1)?.uint64 == 1 ? .cloze : .standard,
                fieldNames: fieldsByType[id] ?? [],
                sortFieldIndex: Int(config.first(2)?.uint64 ?? 0),
                templates: templatesByType[id] ?? [],
                css: config.first(3)?.string ?? ""
            )
        }
        return result
    }

    // MARK: Shared tables

    static func readNotes(_ db: Database) throws -> [AnkiNote] {
        try Row.fetchAll(db, sql: "SELECT id, guid, mid, mod, tags, flds FROM notes ORDER BY id").map { row in
            let flds: String = row["flds"]
            let tags: String = row["tags"]
            return AnkiNote(
                id: row["id"],
                guid: row["guid"],
                notetypeID: row["mid"],
                fields: flds.split(separator: AnkiSchema.fieldSeparator, omittingEmptySubsequences: false).map(String.init),
                tags: tags.split(whereSeparator: \.isWhitespace).map(String.init),
                modified: Date(timeIntervalSince1970: Double(row["mod"] as Int64))
            )
        }
    }

    static func readCards(_ db: Database) throws -> [AnkiCard] {
        let sql = "SELECT id, nid, did, odid, ord, type, queue, due, odue, ivl, factor, reps, lapses, flags, data FROM cards ORDER BY id"
        return try Row.fetchAll(db, sql: sql).map { row in
            AnkiCard(
                id: row["id"],
                noteID: row["nid"],
                deckID: row["did"],
                originalDeckID: row["odid"],
                ord: row["ord"],
                type: AnkiSchema.CardType(rawValue: row["type"]) ?? .new,
                queue: AnkiSchema.CardQueue(rawValue: row["queue"]) ?? .new,
                due: row["due"],
                originalDue: row["odue"],
                interval: row["ivl"],
                easeFactor: row["factor"],
                reps: row["reps"],
                lapses: row["lapses"],
                flags: row["flags"] ?? 0,
                memoryState: memoryState(fromCardData: row["data"] ?? "")
            )
        }
    }

    /// Parses `{"s": stability, "d": difficulty, …}` from `cards.data`.
    static func memoryState(fromCardData data: String) -> AnkiCard.MemoryState? {
        guard !data.isEmpty, let bytes = data.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let s = double(json["s"]), let d = double(json["d"]), s > 0 else { return nil }
        return AnkiCard.MemoryState(stability: s, difficulty: d)
    }

    // MARK: Helpers

    static func splitDeckName(_ name: String, separator: String) -> [String] {
        let parts = name.components(separatedBy: separator)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? ["Default"] : parts
    }

    private static func jsonObject(_ db: Database, column: String) throws -> [String: Any] {
        let text = try String.fetchOne(db, sql: "SELECT \(column) FROM col LIMIT 1") ?? ""
        if text.isEmpty { return [:] }
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ReadError.corruptJSON(column)
        }
        return object
    }

    private static func int64(_ any: Any?) -> Int64? {
        switch any {
        case let n as Int: Int64(n)
        case let n as Int64: n
        case let n as Double: Int64(n)
        case let n as NSNumber: n.int64Value
        case let s as String: Int64(s)
        default: nil
        }
    }

    private static func double(_ any: Any?) -> Double? {
        switch any {
        case let n as Double: n
        case let n as Int: Double(n)
        case let n as NSNumber: n.doubleValue
        case let s as String: Double(s)
        default: nil
        }
    }
}
