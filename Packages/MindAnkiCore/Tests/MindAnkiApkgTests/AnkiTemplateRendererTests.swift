import Foundation
import MindAnkiDatabase
import MindAnkiModels
import MindAnkiSync
import Testing
@testable import MindAnkiApkg

@Suite("Anki rich HTML/CSS template rendering & card-only deck import")
struct AnkiTemplateRendererTests {
    @Test("AnkiTemplateRenderer evaluates conditionals, FrontSide, hint disclosures, details folding, and media renames")
    func rendersRichTemplatesAndHints() {
        let notetype = AnkiNotetype(
            id: 9001,
            name: "考研政治富文本模板",
            kind: .standard,
            fieldNames: ["Question", "Answer", "CollapsibleExtra", "HintText"],
            sortFieldIndex: 0,
            templates: [
                AnkiTemplate(
                    ord: 0,
                    name: "Card 1",
                    questionFormat: "<div class=\"q\">{{Question}}</div>{{#HintText}}{{hint:HintText}}{{/HintText}}",
                    answerFormat: "{{FrontSide}}<hr id=answer><div class=\"a\" style=\"color:#d32f2f;\">{{Answer}}</div>{{#CollapsibleExtra}}<details open><summary>展开知识拓展</summary>{{CollapsibleExtra}}</details>{{/CollapsibleExtra}}"
                )
            ],
            css: ".card { font-size: 17px; } .a { font-weight: bold; }"
        )

        let note = AnkiNote(
            id: 1001,
            guid: "guid-rich-1",
            notetypeID: 9001,
            fields: [
                "什么是<b>新质生产力</b>？<img src=\"orig diagram.png\">",
                "创新起主导作用的先进生产力质态",
                "<table><tr><td>核心标志</td><td>全要素生产率大幅提升</td></tr></table>",
                "从主导动力角度思考"
            ],
            tags: ["必背"],
            modified: Date(timeIntervalSince1970: 1_760_000_000)
        )

        let rendered = AnkiTemplateRenderer.render(
            note: note,
            notetype: notetype,
            templateOrd: 0,
            deckPath: ["政治", "核心考点"],
            mediaRenames: ["orig diagram.png": "renamed_diagram.png"]
        )

        #expect(rendered != nil)
        #expect(rendered?.frontHTML.contains("<b>新质生产力</b>") == true)
        #expect(rendered?.frontHTML.contains("renamed_diagram.png") == true)
        #expect(rendered?.frontHTML.contains("<details class=\"anki-hint\">") == true)
        #expect(rendered?.frontHTML.contains("从主导动力角度思考") == true)
        #expect(rendered?.backHTML.contains("color:#d32f2f;") == true)
        #expect(rendered?.backHTML.contains("<details open><summary>展开知识拓展</summary>") == true)
        #expect(rendered?.backHTML.contains("<table>") == true)
        #expect(rendered?.css.contains(".a { font-weight: bold; }") == true)
    }

    @Test("ApkgImporter marks imported decks as card-only (isCardDeck = true) and preserves rich HTML/CSS")
    func importedApkgCreatesCardOnlyDecksWithRichHTML() throws {
        let url = try AnkiFixtures.modernPackage()
        defer { try? FileManager.default.removeItem(at: url) }

        let db = try AppDatabase.inMemory()
        let mediaDir = FileManager.default.temporaryDirectory.appendingPathComponent("apkg-rich-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: mediaDir) }

        let report = try ApkgImporter(database: db, mediaDirectory: mediaDir).importPackage(at: url)
        #expect(report.documentsCreated >= 1)
        #expect(report.cardsCreated >= 2)

        let outline = OutlineRepository(db)
        let docs = try outline.documents()
        #expect(!docs.isEmpty)
        for doc in docs {
            #expect(doc.isCardDeck == true, "External imported .apkg decks must not generate mind maps")
            let nodes = try outline.nodes(in: doc.id!)
            let tree = OutlineTree(nodes: nodes)
            let cards = try ReviewRepository(db).queue(.document(doc.id!))
            for card in cards {
                let projection = try #require(CardProjection(card: card, tree: tree))
                #expect(projection.hasRichHTML == true)
            }
        }
    }
}
