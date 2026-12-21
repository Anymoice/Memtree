import Foundation
import Testing
@testable import MindAnkiApkg

@Suite("Anki package compatibility (2.0 / 2.1 / 2.1.50+)")
struct ApkgCompatibilityTests {
    // MARK: zstd & protobuf primitives

    @Test("zstd round-trips small, empty-ish and multi-chunk payloads")
    func zstdRoundTrip() throws {
        for size in [1, 1_000, 3 * 131_072 + 17] {
            let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 7) })
            let compressed = try Zstd.compress(data)
            #expect(Zstd.isCompressed(compressed))
            #expect(try Zstd.decompress(compressed) == data)
        }
    }

    @Test("zstd decodes concatenated frames and rejects garbage / truncation")
    func zstdEdgeCases() throws {
        let a = Data("hello ".utf8), b = Data("world".utf8)
        #expect(try Zstd.decompress(try Zstd.compress(a) + Zstd.compress(b)) == a + b)
        #expect(throws: Zstd.Failure.self) { try Zstd.decompress(Data([0x28, 0xB5, 0x2F, 0xFD, 0xFF, 0xFF])) }
        let full = try Zstd.compress(Data(repeating: 7, count: 50_000) + Data((0..<5_000).map { UInt8($0 % 251) }))
        #expect(throws: Zstd.Failure.self) { try Zstd.decompress(full.prefix(full.count - 4)) }
        #expect(throws: Zstd.Failure.self) { try Zstd.decompress(try Zstd.compress(Data(count: 10_000)), maxOutputSize: 100) }
    }

    @Test("Protobuf reader decodes varints, nested messages and repeated fields")
    func protobuf() throws {
        var inner = AnkiFixtures.Proto(); inner.string(1, "名字"); inner.varint(2, 300)
        var outer = AnkiFixtures.Proto(); outer.bytes(1, inner.bytes); outer.bytes(1, inner.bytes); outer.varint(7, UInt64.max)
        let fields = try ProtobufReader.fields(of: outer.bytes)
        #expect(fields.all(1).count == 2)
        #expect(fields.first(7)?.uint64 == .max)
        let nested = try ProtobufReader.fields(of: try #require(fields.first(1)?.data))
        #expect(nested.first(1)?.string == "名字")
        #expect(nested.first(2)?.uint64 == 300)
        #expect(throws: ProtobufReader.MalformedMessage.self) { try ProtobufReader.fields(of: Data([0x0A, 0x05, 0x01])) }
    }

    // MARK: Package detection

    @Test("Anki 2.1 legacy package (collection.anki21)")
    func legacy21() throws {
        let url = try AnkiFixtures.legacyPackage()
        defer { try? FileManager.default.removeItem(at: url) }
        let package = try ApkgPackage(contentsOf: url)
        defer { package.close() }
        #expect(package.format == .legacy2)
        #expect(package.media == [ApkgMediaEntry(archiveName: "0", filename: "马原图.png", sha1: nil)])
        #expect(try package.data(for: package.media[0]) == AnkiFixtures.mediaBytes)
        try verify(try AnkiCollectionReader.read(at: package.collectionURL),
                   schema: 11, basicID: AnkiFixtures.legacyBasicID, clozeID: AnkiFixtures.legacyClozeID,
                   deckID: AnkiFixtures.legacyDeckID, filteredDeckID: AnkiFixtures.legacyFilteredDeckID)
    }

    @Test("Anki 2.0 legacy package (collection.anki2 only)")
    func legacy20() throws {
        let url = try AnkiFixtures.legacyPackage(entryName: AnkiSchema.Entry.collectionAnki2)
        defer { try? FileManager.default.removeItem(at: url) }
        let package = try ApkgPackage(contentsOf: url)
        #expect(package.format == .legacy1)
        #expect(try AnkiCollectionReader.read(at: package.collectionURL).notes.count == 2)
    }

    @Test("Anki ≥ 2.1.50 package (meta v3, zstd anki21b, protobuf media)", arguments: [true, false])
    func modern(includeMeta: Bool) throws {
        let url = try AnkiFixtures.modernPackage(includeMeta: includeMeta)
        defer { try? FileManager.default.removeItem(at: url) }
        let package = try ApkgPackage(contentsOf: url)
        defer { package.close() }
        #expect(package.format == .latest, "must prefer anki21b over the dummy collection.anki2")
        #expect(package.media.count == 1)
        #expect(package.media[0].filename == "马原图.png")
        #expect(package.media[0].sha1 == Data(SHA1.hash(Array(AnkiFixtures.mediaBytes))))
        #expect(try package.data(for: package.media[0]) == AnkiFixtures.mediaBytes)

        try verify(try AnkiCollectionReader.read(at: package.collectionURL),
                   schema: 18, basicID: AnkiFixtures.modernBasicID, clozeID: AnkiFixtures.modernClozeID,
                   deckID: AnkiFixtures.modernDeckID, filteredDeckID: AnkiFixtures.modernFilteredDeckID)
    }

    @Test("Media extraction writes files and blocks path traversal")
    func mediaExtraction() throws {
        let url = try AnkiFixtures.modernPackage()
        defer { try? FileManager.default.removeItem(at: url) }
        let package = try ApkgPackage(contentsOf: url)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let written = try package.extractMedia(to: dir)
        #expect(try Data(contentsOf: try #require(written["马原图.png"])) == AnkiFixtures.mediaBytes)
        #expect(!ApkgPackage.isSafeFilename("../evil.png"))
        #expect(!ApkgPackage.isSafeFilename("a/b.png"))
        #expect(ApkgPackage.isSafeFilename("图 1.png"))
    }

    @Test("Non-zip and collection-less inputs fail with clear errors")
    func invalidInputs() throws {
        let junk = AnkiFixtures.temporaryURL("apkg")
        try Data("not a zip".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        #expect(throws: ApkgError.notAZipArchive) { try ApkgPackage(contentsOf: junk) }

        let empty = AnkiFixtures.temporaryURL("apkg")
        try AnkiFixtures.writeZip([("media", Data("{}".utf8))], to: empty)
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(throws: ApkgError.missingCollection) { try ApkgPackage(contentsOf: empty) }
    }

    @Test("Scratch directory is removed on close")
    func cleanup() throws {
        let url = try AnkiFixtures.legacyPackage()
        defer { try? FileManager.default.removeItem(at: url) }
        let package = try ApkgPackage(contentsOf: url)
        let dir = package.workDirectory
        #expect(FileManager.default.fileExists(atPath: dir.path))
        package.close()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    // MARK: Shared expectations — both schemas must normalise identically

    private func verify(_ c: AnkiCollection, schema: Int, basicID: Int64, clozeID: Int64, deckID: Int64, filteredDeckID: Int64) throws {
        #expect(c.schemaVersion == schema)
        #expect(c.createdAt == Date(timeIntervalSince1970: Double(AnkiFixtures.crt)))

        #expect(c.decks[deckID]?.path == AnkiFixtures.deckPath)
        #expect(c.decks[deckID]?.name == "考研政治::马原::唯物论")
        #expect(c.decks[deckID]?.isFiltered == false)
        #expect(c.decks[filteredDeckID]?.isFiltered == true)

        let basic = try #require(c.notetypes[basicID])
        #expect(basic.kind == .standard)
        #expect(basic.fieldNames == ["Front", "Back"], "fields are ordered by ord")
        #expect(basic.templates.first?.questionFormat == "{{Front}}")
        #expect(basic.css == ".card{}")
        let cloze = try #require(c.notetypes[clozeID])
        #expect(cloze.kind == .cloze)
        #expect(cloze.fieldNames == ["Text", "Back Extra"])

        #expect(c.notes.count == 2)
        let qa = c.notes[0]
        #expect(qa.guid == "guidBasic")
        #expect(qa.fields == ["物质的唯一特性？", "客观实在性<br>是物质的唯一特性"])
        #expect(qa.tags == ["马原", "重点::哲学"])
        #expect(c.notes[1].fields[0].contains("{{c2::意识::认识}}"))

        let cards = c.cardsByNote()
        #expect(cards[1001]?.count == 1)
        #expect(cards[1002]?.map(\.ord).sorted() == [0, 1])

        let review = try #require(c.cards.first { $0.id == 2001 })
        #expect(review.type == .review && review.queue == .review)
        #expect(review.memoryState == AnkiCard.MemoryState(stability: 12.5, difficulty: 4.75))
        #expect(review.dueDate(collectionCreated: c.createdAt) == c.createdAt.addingTimeInterval(30 * 86_400))

        let newCard = try #require(c.cards.first { $0.id == 2002 })
        #expect(newCard.dueDate(collectionCreated: c.createdAt) == nil)
        #expect(newCard.memoryState == nil)

        let borrowed = try #require(c.cards.first { $0.id == 2003 })
        #expect(borrowed.queue == .suspended)
        #expect(borrowed.homeDeckID == deckID, "cards in filtered decks resolve to their home deck")
        #expect(borrowed.homeDue == 45)
        #expect(borrowed.lapses == 3)
    }
}
