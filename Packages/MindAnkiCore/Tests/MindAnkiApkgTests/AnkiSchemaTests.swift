import Foundation
import GRDB
import Testing
@testable import MindAnkiApkg

@Suite("Anki interop primitives")
struct AnkiSchemaTests {
    @Test("SHA-1 matches FIPS test vectors")
    func sha1Vectors() {
        #expect(SHA1.hexDigest(Array("".utf8)) == "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        #expect(SHA1.hexDigest(Array("abc".utf8)) == "a9993e364706816aba3e25717850c26c9cd0d89d")
        #expect(SHA1.hexDigest(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
            == "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
        #expect(SHA1.hexDigest(Array(repeating: UInt8(ascii: "a"), count: 1_000_000)) == "34aa973cd4c4daa4f61eeb2bdbad27316534016f")
    }

    @Test("csum is the first 32 bits of SHA-1 of the sort field")
    func checksum() {
        // sha1("abc") = a9993e36… → 0xa9993e36
        #expect(AnkiChecksum.fieldChecksum("abc") == 0xA999_3E36)
    }

    @Test("Schema-11 DDL creates the five standard tables")
    func ddl() throws {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: AnkiSchema.ddl)
            for t in ["col", "notes", "cards", "revlog", "graves"] {
                #expect(try db.tableExists(t))
            }
            let cardColumns = try db.columns(in: "cards").map(\.name)
            #expect(cardColumns == ["id", "nid", "did", "ord", "mod", "usn", "type", "queue", "due", "ivl",
                                    "factor", "reps", "lapses", "left", "odue", "odid", "flags", "data"])
        }
    }

    @Test("Bundled MindAnki note types load")
    func templates() throws {
        let basic = try MindAnkiTemplates.basic()
        #expect(basic.fields == ["Front", "Back", "Breadcrumb"])
        #expect(basic.questionFormat.contains("{{Front}}"))
        #expect(basic.answerFormat.contains("{{Back}}"))
        let cloze = try MindAnkiTemplates.cloze()
        #expect(cloze.type == .cloze)
        #expect(cloze.questionFormat.contains("{{cloze:Text}}"))
        #expect(cloze.css.contains(".cloze"))
    }
}
