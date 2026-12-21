import Foundation
import GRDB
import MindAnkiApkg
import ZIPFoundation

/// Builds realistic `.apkg` fixtures for every Anki package generation, entirely in code,
/// so the compatibility tests do not depend on binary blobs checked into the repo.
enum AnkiFixtures {
    static let crt: Int64 = 1_700_000_000 - (1_700_000_000 % 86_400) // a midnight
    static let deckPath = ["考研政治", "马原", "唯物论"]
    static let mediaBytes = Data("PNG-BYTES-🙂".utf8)

    // MARK: Protobuf writer (test-only mirror of ProtobufReader)

    struct Proto {
        var bytes = Data()

        mutating func varint(_ field: Int, _ value: UInt64) {
            key(field, wire: 0)
            raw(value)
        }

        mutating func bytes(_ field: Int, _ data: Data) {
            key(field, wire: 2)
            raw(UInt64(data.count))
            bytes.append(data)
        }

        mutating func string(_ field: Int, _ s: String) { bytes(field, Data(s.utf8)) }

        private mutating func key(_ field: Int, wire: UInt64) { raw(UInt64(field) << 3 | wire) }

        private mutating func raw(_ value: UInt64) {
            var v = value
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                bytes.append(byte)
            } while v != 0
        }
    }

    // MARK: Zip

    static func writeZip(_ entries: [(String, Data)], to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let archive = try Archive(url: url, accessMode: .create)
        for (name, data) in entries {
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
    }

    static func temporaryURL(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(UUID().uuidString).\(ext)")
    }

    // MARK: Shared note/card content

    /// Two notes: a Basic Q&A and a 2-cloze note; three cards (one review, one in a filtered deck).
    static func insertNotesAndCards(_ db: Database, basicID: Int64, clozeID: Int64, deckID: Int64, filteredDeckID: Int64) throws {
        let sep = "\u{1F}"
        try db.execute(sql: """
            INSERT INTO notes (id, guid, mid, mod, usn, tags, flds, sfld, csum, flags, data) VALUES
            (1001, 'guidBasic', ?, 1700000100, -1, ' 马原 重点::哲学 ', ?, '物质的唯一特性', 0, 0, ''),
            (1002, 'guidCloze', ?, 1700000200, -1, '', ?, '', 0, 0, '')
            """, arguments: [
                basicID, "物质的唯一特性？\(sep)客观实在性<br>是物质的唯一特性",
                clozeID, "物质是{{c1::不依赖于意识}}并能为{{c2::意识::认识}}所反映的客观实在\(sep)Extra 备注",
            ])
        try db.execute(sql: """
            INSERT INTO cards (id, nid, did, ord, mod, usn, type, queue, due, ivl, factor, reps, lapses, left, odue, odid, flags, data) VALUES
            (2001, 1001, ?, 0, 0, -1, 2, 2, 30, 12, 2500, 5, 1, 0, 0, 0, 0, '{"s":12.5,"d":4.75}'),
            (2002, 1002, ?, 0, 0, -1, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 0, ''),
            (2003, 1002, ?, 1, 0, -1, 2, -1, 3, 4, 2300, 9, 3, 0, 45, ?, 0, '{}')
            """, arguments: [deckID, deckID, filteredDeckID, deckID])
    }

    // MARK: Legacy (schema 11)

    static let legacyBasicID: Int64 = 1_600_000_000_001
    static let legacyClozeID: Int64 = 1_600_000_000_002
    static let legacyDeckID: Int64 = 1_650_000_000_000
    static let legacyFilteredDeckID: Int64 = 1_650_000_000_009

    static func legacyCollection() throws -> Data {
        let url = temporaryURL("anki21")
        defer { try? FileManager.default.removeItem(at: url) }
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: AnkiSchema.ddl)
            let models: [String: Any] = [
                "\(legacyBasicID)": [
                    "id": legacyBasicID, "name": "Basic", "type": 0, "sortf": 0, "css": ".card{}",
                    "flds": [["name": "Back", "ord": 1], ["name": "Front", "ord": 0]],
                    "tmpls": [["name": "Card 1", "ord": 0, "qfmt": "{{Front}}", "afmt": "{{FrontSide}}<hr id=answer>{{Back}}"]],
                ],
                "\(legacyClozeID)": [
                    "id": legacyClozeID, "name": "Cloze", "type": 1, "sortf": 0, "css": ".cloze{}",
                    "flds": [["name": "Text", "ord": 0], ["name": "Back Extra", "ord": 1]],
                    "tmpls": [["name": "Cloze", "ord": 0, "qfmt": "{{cloze:Text}}", "afmt": "{{cloze:Text}}<br>{{Back Extra}}"]],
                ],
            ]
            let decks: [String: Any] = [
                "1": ["id": 1, "name": "Default", "dyn": 0],
                "\(legacyDeckID)": ["id": legacyDeckID, "name": deckPath.joined(separator: "::"), "dyn": 0],
                "\(legacyFilteredDeckID)": ["id": legacyFilteredDeckID, "name": "Filtered Deck 1", "dyn": 1],
            ]
            func json(_ o: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self) }
            try db.execute(sql: """
                INSERT INTO col (id, crt, mod, scm, ver, dty, usn, ls, conf, models, decks, dconf, tags)
                VALUES (1, ?, 0, 0, 11, 0, 0, 0, '{}', ?, ?, '{}', '{}')
                """, arguments: [crt, try json(models), try json(decks)])
            try insertNotesAndCards(db, basicID: legacyBasicID, clozeID: legacyClozeID, deckID: legacyDeckID, filteredDeckID: legacyFilteredDeckID)
        }
        try queue.close()
        return try Data(contentsOf: url)
    }

    /// Anki 2.1.x package: `collection.anki21` + JSON `media` + raw media file `0`.
    static func legacyPackage(entryName: String = AnkiSchema.Entry.collectionAnki21) throws -> URL {
        let url = temporaryURL("apkg")
        let media = try JSONSerialization.data(withJSONObject: ["0": "马原图.png"])
        try writeZip([(entryName, try legacyCollection()), ("media", media), ("0", mediaBytes)], to: url)
        return url
    }

    // MARK: Modern (schema 18)

    static let modernBasicID: Int64 = 1_700_000_000_101
    static let modernClozeID: Int64 = 1_700_000_000_102
    static let modernDeckID: Int64 = 1_700_000_000_500
    static let modernFilteredDeckID: Int64 = 1_700_000_000_509

    /// Close mirror of Anki's schema-18 DDL (including `COLLATE unicase`).
    static let schema18DDL = """
    CREATE TABLE col (id integer PRIMARY KEY, crt integer NOT NULL, mod integer NOT NULL, scm integer NOT NULL,
        ver integer NOT NULL, dty integer NOT NULL, usn integer NOT NULL, ls integer NOT NULL,
        conf text NOT NULL, models text NOT NULL, decks text NOT NULL, dconf text NOT NULL, tags text NOT NULL);
    CREATE TABLE notes (id integer PRIMARY KEY, guid text NOT NULL, mid integer NOT NULL, mod integer NOT NULL,
        usn integer NOT NULL, tags text NOT NULL, flds text NOT NULL, sfld integer NOT NULL, csum integer NOT NULL,
        flags integer NOT NULL, data text NOT NULL);
    CREATE TABLE cards (id integer PRIMARY KEY, nid integer NOT NULL, did integer NOT NULL, ord integer NOT NULL,
        mod integer NOT NULL, usn integer NOT NULL, type integer NOT NULL, queue integer NOT NULL, due integer NOT NULL,
        ivl integer NOT NULL, factor integer NOT NULL, reps integer NOT NULL, lapses integer NOT NULL, left integer NOT NULL,
        odue integer NOT NULL, odid integer NOT NULL, flags integer NOT NULL, data text NOT NULL);
    CREATE TABLE notetypes (id integer NOT NULL PRIMARY KEY, name text NOT NULL, mtime_secs integer NOT NULL,
        usn integer NOT NULL, config blob NOT NULL);
    CREATE UNIQUE INDEX idx_notetypes_name ON notetypes (name);
    CREATE TABLE fields (ntid integer NOT NULL, ord integer NOT NULL, name text NOT NULL COLLATE unicase,
        config blob NOT NULL, PRIMARY KEY (ntid, ord)) WITHOUT ROWID;
    CREATE UNIQUE INDEX idx_fields_name_ntid ON fields (name, ntid);
    CREATE TABLE templates (ntid integer NOT NULL, ord integer NOT NULL, name text NOT NULL COLLATE unicase,
        mtime_secs integer NOT NULL, usn integer NOT NULL, config blob NOT NULL, PRIMARY KEY (ntid, ord)) WITHOUT ROWID;
    CREATE TABLE decks (id integer PRIMARY KEY NOT NULL, name text NOT NULL COLLATE unicase, mtime_secs integer NOT NULL,
        usn integer NOT NULL, common blob NOT NULL, kind blob NOT NULL);
    CREATE UNIQUE INDEX idx_decks_name ON decks (name);
    """

    static func modernCollection() throws -> Data {
        let url = temporaryURL("anki21b")
        defer { try? FileManager.default.removeItem(at: url) }
        let queue = try DatabaseQueue(path: url.path, configuration: AnkiCollectionReader.configuration())
        try queue.write { db in
            try db.execute(sql: schema18DDL)
            try db.execute(sql: """
                INSERT INTO col VALUES (1, ?, 0, 0, 18, 0, 0, 0, '', '', '', '', '')
                """, arguments: [crt])

            func notetypeConfig(kind: UInt64, css: String) -> Data {
                var p = Proto(); p.varint(1, kind); p.varint(2, 0); p.string(3, css); return p.bytes
            }
            func templateConfig(_ q: String, _ a: String) -> Data {
                var p = Proto(); p.string(1, q); p.string(2, a); return p.bytes
            }
            try db.execute(sql: "INSERT INTO notetypes VALUES (?, 'Basic', 0, 0, ?), (?, 'Cloze', 0, 0, ?)", arguments: [
                modernBasicID, notetypeConfig(kind: 0, css: ".card{}"),
                modernClozeID, notetypeConfig(kind: 1, css: ".cloze{}"),
            ])
            try db.execute(sql: """
                INSERT INTO fields VALUES (?, 1, 'Back', x''), (?, 0, 'Front', x''), (?, 0, 'Text', x''), (?, 1, 'Back Extra', x'')
                """, arguments: [modernBasicID, modernBasicID, modernClozeID, modernClozeID])
            try db.execute(sql: "INSERT INTO templates VALUES (?, 0, 'Card 1', 0, 0, ?), (?, 0, 'Cloze', 0, 0, ?)", arguments: [
                modernBasicID, templateConfig("{{Front}}", "{{Back}}"),
                modernClozeID, templateConfig("{{cloze:Text}}", "{{cloze:Text}}"),
            ])
            var normal = Proto(); normal.bytes(1, Data())
            var filtered = Proto(); filtered.bytes(2, Data())
            try db.execute(sql: "INSERT INTO decks VALUES (1, 'Default', 0, 0, x'', ?), (?, ?, 0, 0, x'', ?), (?, 'Filtered Deck 1', 0, 0, x'', ?)", arguments: [
                normal.bytes,
                modernDeckID, deckPath.joined(separator: "\u{1F}"), normal.bytes,
                modernFilteredDeckID, filtered.bytes,
            ])
            try insertNotesAndCards(db, basicID: modernBasicID, clozeID: modernClozeID, deckID: modernDeckID, filteredDeckID: modernFilteredDeckID)
        }
        try queue.close()
        return try Data(contentsOf: url)
    }

    /// Anki ≥ 2.1.50 package: `meta` (v3) + zstd `collection.anki21b` + dummy `collection.anki2`
    /// + zstd protobuf `media` + zstd media file `0`.
    static func modernPackage(includeMeta: Bool = true) throws -> URL {
        let url = temporaryURL("apkg")
        var meta = Proto(); meta.varint(1, 3)

        var entry = Proto()
        entry.string(1, "马原图.png")
        entry.varint(2, UInt64(mediaBytes.count))
        entry.bytes(3, Data(SHA1.hash(Array(mediaBytes))))
        var manifest = Proto(); manifest.bytes(1, entry.bytes)

        var entries: [(String, Data)] = [
            (AnkiSchema.Entry.collectionAnki2, try legacyDummyCollection()),
            (AnkiSchema.Entry.collectionAnki21b, try Zstd.compress(try modernCollection())),
            ("media", try Zstd.compress(manifest.bytes)),
            ("0", try Zstd.compress(mediaBytes)),
        ]
        if includeMeta { entries.append(("meta", meta.bytes)) }
        try writeZip(entries, to: url)
        return url
    }

    /// The "please update to the latest Anki version" placeholder modern packages carry.
    static func legacyDummyCollection() throws -> Data {
        let url = temporaryURL("anki2")
        defer { try? FileManager.default.removeItem(at: url) }
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: AnkiSchema.ddl)
            try db.execute(sql: "INSERT INTO col VALUES (1, 0, 0, 0, 11, 0, 0, 0, '{}', '{}', '{}', '{}', '{}')")
        }
        try queue.close()
        return try Data(contentsOf: url)
    }
}
