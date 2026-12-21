import Foundation
import Testing
@testable import MindAnkiSync

@Suite("Cloze parsing & editing")
struct ClozeTests {
    @Test("Parses answers, hints and surrounding text")
    func parse() {
        let s = "红黑树的根是{{c1::黑色}}，叶子(NIL)也是{{c2::黑色::颜色}}。"
        let clozes = ClozeParser.clozes(in: s)
        #expect(clozes.count == 2)
        #expect(clozes[0].index == 1 && clozes[0].answer == "黑色" && clozes[0].hint == nil)
        #expect(clozes[1].index == 2 && clozes[1].hint == "颜色")
        #expect(String(s[clozes[1].range]) == "{{c2::黑色::颜色}}")
        #expect(ClozeParser.indices(in: "{{c3::a}} {{c1::b}} {{c3::c}}") == [1, 3])
    }

    @Test("Malformed markup is plain text", arguments: ["{{c::x}}", "{{c0::x}}", "{{c1:x}}", "{{c1::x", "{c1::x}}", "{{cx1::y}}"])
    func malformed(_ s: String) {
        #expect(ClozeParser.clozes(in: s).isEmpty)
        #expect(!ClozeParser.containsCloze(s))
        #expect(ClozeParser.parse(s) == [.text(s)])
    }

    @Test("Recovers after a malformed prefix")
    func recovery() {
        let s = "{{c1:bad {{c2::good}} tail"
        #expect(ClozeParser.indices(in: s) == [2])
        #expect(ClozeRenderer.plainText(s) == "{{c1:bad good tail")
    }

    @Test("Front/back rendering")
    func render() {
        let s = "A{{c1::x}}B{{c2::y::hint}}C"
        let front1 = ClozeRenderer.runs(for: s, activeIndex: 1, side: .front)
        #expect(front1.map(\.text).joined() == "A[ ... ]ByC")
        #expect(front1[1].style == .blank)
        #expect(ClozeRenderer.runs(for: s, activeIndex: 2, side: .front).map(\.text).joined() == "AxB[ hint ]C")
        let back2 = ClozeRenderer.runs(for: s, activeIndex: 2, side: .back)
        #expect(back2.map(\.text).joined() == "AxByC")
        #expect(back2.first { $0.text == "y" }?.style == .revealed)
    }

    @Test("Wrap selection with next / reuse strategies")
    func wrap() throws {
        let s = "TCP 三次握手 SYN ACK"
        let r1 = try #require(ClozeEditor.wrap(s, selection: s.range(of: "SYN")!))
        #expect(r1.text == "TCP 三次握手 {{c1::SYN}} ACK")
        #expect(String(r1.text[r1.insertedRange]) == "{{c1::SYN}}")

        let r2 = try #require(ClozeEditor.wrap(r1.text, selection: r1.text.range(of: "ACK")!))
        #expect(r2.clozeIndex == 2)

        let r3 = try #require(ClozeEditor.wrap(r1.text, selection: r1.text.range(of: "ACK")!, strategy: .reuseLast, hint: "确认"))
        #expect(r3.text.hasSuffix("{{c1::ACK::确认}}"))
    }

    @Test("Wrap rejects empty or overlapping selections")
    func wrapRejects() {
        let s = "a {{c1::b}} c"
        #expect(ClozeEditor.wrap(s, selection: s.range(of: "b")!) == nil)
        #expect(ClozeEditor.wrap(s, selection: s.range(of: " ")!) == nil)
    }

    @Test("Unwrap")
    func unwrap() {
        let s = "{{c1::a}} {{c2::b::h}}"
        #expect(ClozeEditor.unwrap(s) == "a b")
        #expect(ClozeEditor.unwrap(s, index: 1) == "a {{c2::b::h}}")
    }
}

@Suite("Tags")
struct TagTests {
    @Test("Extracts CJK and hierarchical tags")
    func extract() {
        #expect(TagParser.tags(in: "#数据结构 红黑树 #考研/408 #重点") == ["数据结构", "考研/408", "重点"])
    }

    @Test("Ignores C#, URLs fragments, pure numbers and duplicates")
    func ignores() {
        #expect(TagParser.tags(in: "C# http://x.com/#anchor #1 #2024 #Tag #tag").elementsEqual(["Tag"]))
        #expect(TagParser.tags(in: "#a/ #b-").elementsEqual(["a", "b"]))
    }

    @Test("Merges content and note")
    func merge() {
        #expect(TagParser.tags(content: "#a #b", note: "#B #c") == ["a", "b", "c"])
    }
}
