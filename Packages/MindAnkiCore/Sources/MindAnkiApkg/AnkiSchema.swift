import Foundation

/// Constants and DDL of the **legacy Anki 2.1 collection format (schema 11)**,
/// i.e. the `collection.anki2` / `collection.anki21` SQLite file inside an `.apkg`.
///
/// This is the format written by Anki's "Support older Anki versions" export and
/// understood by every Anki client (Desktop 2.1.x, AnkiMobile, AnkiDroid), which is
/// why the exporter always produces it.
public enum AnkiSchema {
    /// `col.ver` for schema 11.
    public static let schemaVersion = 11
    /// Field separator inside `notes.flds`.
    public static let fieldSeparator: Character = "\u{1F}"
    public static let fieldSeparatorString = "\u{1F}"

    /// Entry names inside the ZIP container.
    public enum Entry {
        /// Modern (2.1.50+) zstd-compressed schema-18 collection.
        public static let collectionAnki21b = "collection.anki21b"
        /// Legacy 2.1 collection (schema 11) — preferred for import.
        public static let collectionAnki21 = "collection.anki21"
        /// Legacy 2.0 collection (schema 11) — fallback.
        public static let collectionAnki2 = "collection.anki2"
        /// JSON map `{"0": "image.png", ...}` (legacy) — ZIP entries are named "0", "1", …
        public static let media = "media"
        /// Protobuf package metadata (present in modern exports only).
        public static let meta = "meta"
    }

    /// `notetypes.type` / model JSON `"type"`.
    public enum ModelType: Int, Sendable {
        case standard = 0
        case cloze = 1
    }

    /// `cards.type`.
    public enum CardType: Int, Sendable {
        case new = 0, learning = 1, review = 2, relearning = 3
    }

    /// `cards.queue`.
    public enum CardQueue: Int, Sendable {
        case manuallyBuried = -3, siblingBuried = -2, suspended = -1
        case new = 0, learning = 1, review = 2, dayLearning = 3, preview = 4
    }

    /// `revlog.type`.
    public enum RevlogType: Int, Sendable {
        case learning = 0, review = 1, relearning = 2, filtered = 3, manual = 4
    }

    /// Exact DDL of the schema-11 collection (from Anki's `schema11.sql`).
    public static let ddl = """
    CREATE TABLE col (
        id      integer primary key,
        crt     integer not null,
        mod     integer not null,
        scm     integer not null,
        ver     integer not null,
        dty     integer not null,
        usn     integer not null,
        ls      integer not null,
        conf    text not null,
        models  text not null,
        decks   text not null,
        dconf   text not null,
        tags    text not null
    );
    CREATE TABLE notes (
        id      integer primary key,
        guid    text not null,
        mid     integer not null,
        mod     integer not null,
        usn     integer not null,
        tags    text not null,
        flds    text not null,
        sfld    integer not null,
        csum    integer not null,
        flags   integer not null,
        data    text not null
    );
    CREATE TABLE cards (
        id      integer primary key,
        nid     integer not null,
        did     integer not null,
        ord     integer not null,
        mod     integer not null,
        usn     integer not null,
        type    integer not null,
        queue   integer not null,
        due     integer not null,
        ivl     integer not null,
        factor  integer not null,
        reps    integer not null,
        lapses  integer not null,
        left    integer not null,
        odue    integer not null,
        odid    integer not null,
        flags   integer not null,
        data    text not null
    );
    CREATE TABLE revlog (
        id      integer primary key,
        cid     integer not null,
        usn     integer not null,
        ease    integer not null,
        ivl     integer not null,
        lastIvl integer not null,
        factor  integer not null,
        time    integer not null,
        type    integer not null
    );
    CREATE TABLE graves (
        usn     integer not null,
        oid     integer not null,
        type    integer not null
    );
    CREATE INDEX ix_notes_usn  ON notes (usn);
    CREATE INDEX ix_cards_usn  ON cards (usn);
    CREATE INDEX ix_revlog_usn ON revlog (usn);
    CREATE INDEX ix_cards_nid  ON cards (nid);
    CREATE INDEX ix_cards_sched ON cards (did, queue, due);
    CREATE INDEX ix_revlog_cid ON revlog (cid);
    CREATE INDEX ix_notes_csum ON notes (csum);
    """
}

/// Anki's duplicate-detection checksum for `notes.csum`:
/// the first 8 hex digits (32 bits) of SHA-1 over the HTML-stripped sort field.
public enum AnkiChecksum {
    public static func fieldChecksum(_ strippedSortField: String) -> Int64 {
        let digest = SHA1.hash(Array(strippedSortField.utf8))
        let value = (UInt32(digest[0]) << 24) | (UInt32(digest[1]) << 16) | (UInt32(digest[2]) << 8) | UInt32(digest[3])
        return Int64(value)
    }
}
