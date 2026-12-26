import Foundation
import MindAnkiModels
import Testing

@Suite("v0.30.0 WYSIWYG Rich-Text Round-Trip & Note List Numbering Tests")
struct V0300WYSIWYGAndPolishRegressionTests {

    @Test("Nested combined inline styles parse accurately and round-trip losslessly via InlineRichText.serialize")
    func nestedStylesParseAndSerializeRoundTrip() {
        let nested = "这是**<u><c:#E5484D>核心考点</c></u>**与<i><bg:#3FA56B>绿色高亮</bg></i>正文"
        let spans = InlineRichText.parse(nested)

        #expect(spans.count == 5)
        #expect(spans[0].text == "这是")
        #expect(spans[1].text == "核心考点")
        #expect(spans[1].isBold == true)
        #expect(spans[1].isUnderline == true)
        #expect(spans[1].hexColor == 0xE5484D)
        #expect(spans[3].text == "绿色高亮")
        #expect(spans[3].isItalic == true)
        #expect(spans[3].isHighlight == true)
        #expect(spans[3].highlightHexColor == 0x3FA56B)

        // Plain display text strips all markup cleanly
        #expect(InlineRichText.plainDisplayText(nested) == "这是核心考点与绿色高亮正文")

        // Serialize back and re-parse -> exact same semantic spans
        let serialized = InlineRichText.serialize(spans)
        let reparsed = InlineRichText.parse(serialized)
        #expect(reparsed == spans)
    }

    @Test("Cloze with hint and bidirectional wiki-links preserve full metadata through parse and serialize")
    func clozeAndWikiLinkLosslessRoundTrip() {
        let raw = "参考[[精明增长|42]]中的{{c1::TOD模式::交通导向}}原则"
        let spans = InlineRichText.parse(raw)

        #expect(spans.count == 5)
        #expect(spans[1].wikiLinkTitle == "精明增长")
        #expect(spans[1].wikiLinkTargetNodeID == 42)
        #expect(spans[3].clozeOrdinal == 1)
        #expect(spans[3].text == "TOD模式")
        #expect(spans[3].clozeHint == "交通导向")

        let roundTripped = InlineRichText.serialize(spans)
        #expect(roundTripped == raw)
        #expect(InlineRichText.plainDisplayText(roundTripped) == "参考精明增长中的TOD模式原则")
    }

    @Test("InlineRichText.serialize coalesces adjacent identical styled spans cleanly")
    func serializeCoalescesAdjacentIdenticalSpans() {
        let spans = [
            InlineRichSpan(text: "紧凑", isBold: true, isUnderline: true),
            InlineRichSpan(text: "城市", isBold: true, isUnderline: true),
            InlineRichSpan(text: "理念"),
        ]
        let out = InlineRichText.serialize(spans)
        #expect(out == "**<u>紧凑城市</u>**理念")
        let reparsed = InlineRichText.parse(out)
        #expect(reparsed.count == 2)
        #expect(reparsed[0].text == "紧凑城市")
        #expect(reparsed[0].isBold && reparsed[0].isUnderline)
    }

    @Test("InlineRichText.applyNoteListStyle switches decimal, circled, bullet, and none cleanly without prefix duplication")
    func noteListStyleSwitching() {
        let raw = "高密度混合开发\n步行与公交友好\n保护开放空间"

        let decimal = InlineRichText.applyNoteListStyle(.decimal, to: raw)
        #expect(decimal == "1. 高密度混合开发\n2. 步行与公交友好\n3. 保护开放空间")

        let circled = InlineRichText.applyNoteListStyle(.circled, to: decimal)
        #expect(circled == "① 高密度混合开发\n② 步行与公交友好\n③ 保护开放空间")

        let bullet = InlineRichText.applyNoteListStyle(.bullet, to: circled)
        #expect(bullet == "• 高密度混合开发\n• 步行与公交友好\n• 保护开放空间")

        let cleared = InlineRichText.applyNoteListStyle(.none, to: bullet)
        #expect(cleared == raw)
    }
}
