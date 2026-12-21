import Foundation
import Testing
@testable import MindAnkiApkg

@Suite("HTML ⇄ Markdown, tags and checksums")
struct AnkiHTMLTests {
    @Test("HTML → Markdown covers Anki's common markup")
    func htmlToMarkdown() {
        #expect(AnkiHTML.toMarkdown("a<br>b<br/>c") == "a\nb\nc")
        #expect(AnkiHTML.toMarkdown("<div>line 1</div><div>line 2</div>") == "line 1\nline 2")
        #expect(AnkiHTML.toMarkdown("<p>para</p><p>next</p>") == "para\nnext")
        #expect(AnkiHTML.toMarkdown("<b>bold</b> <strong>s</strong> <i>it</i> <em>e</em>") == "**bold** **s** *it* *e*")
        #expect(AnkiHTML.toMarkdown("<span style=\"color:red\">red</span> <u>u</u> <a href=\"x\">link</a>") == "red u link")
        #expect(AnkiHTML.toMarkdown("&lt;tag&gt; &amp; &quot;q&quot; &#39;s&#39; &#x4E2D; &nbsp;x &mdash;") == "<tag> & \"q\" 's' 中  x —")
        #expect(AnkiHTML.toMarkdown("pic <img src=\"马原图.png\" alt=\"x\"> end") == "pic ![](马原图.png) end")
        #expect(AnkiHTML.toMarkdown("<img src='a&amp;b.jpg'>") == "![](a&b.jpg)")
        #expect(AnkiHTML.toMarkdown("listen [sound:voice.mp3]") == "listen [sound:voice.mp3]")
        #expect(AnkiHTML.toMarkdown("<ul><li>one</li><li>two</li></ul><ol><li>a</li><li>b</li></ol>") == "- one\n- two\n1. a\n2. b")
        #expect(AnkiHTML.toMarkdown("<style>.x{}</style>text<!-- c --><script>alert(1)</script>") == "text")
        #expect(AnkiHTML.toMarkdown("1 < 2 and 3 > 2") == "1 < 2 and 3 > 2")
        #expect(AnkiHTML.toMarkdown("a\nb") == "a b", "raw newlines are whitespace in HTML")
        #expect(AnkiHTML.toMarkdown("{{c1::<b>答案</b>::提示}}") == "{{c1::**答案**::提示}}")
        #expect(AnkiHTML.toMarkdown("<div><br></div><div>x</div><br><br><br>") == "x")
        #expect(AnkiHTML.toMarkdown("AT&T &unknown; & done") == "AT&T &unknown; & done")
    }

    @Test("Markdown → HTML is the inverse for Memtree text", arguments: [
        "纯文本",
        "line 1\nline 2\n\nline 4",
        "**粗体** 与 *斜体* 混合",
        "中文*斜体*紧贴",
        "a < b && c > d \"quoted\"",
        "图 ![](photo 1.png) 声 [sound:a b.mp3]",
        "挖空 {{c1::答案::提示}} 与 {{c2::**粗**}}",
        "- item 1\n- item 2",
    ])
    func markdownRoundTrip(_ markdown: String) {
        let html = AnkiHTML.fromMarkdown(markdown)
        #expect(!html.contains("\n"))
        #expect(AnkiHTML.toMarkdown(html) == markdown)
    }

    @Test("Markdown → HTML output")
    func markdownToHTML() {
        #expect(AnkiHTML.fromMarkdown("**b** *i*\n<x>") == "<b>b</b> <i>i</i><br>&lt;x&gt;")
        #expect(AnkiHTML.fromMarkdown("![](a.png)") == "<img src=\"a.png\">")
        #expect(AnkiHTML.fromMarkdown("[站点](https://example.com)") == "<a href=\"https://example.com\">站点</a>")
        #expect(AnkiHTML.fromMarkdown("2 * 3 * 4") == "2 * 3 * 4", "spaced asterisks are not emphasis")
    }

    @Test("Media references in HTML and Markdown, and rewriting")
    func mediaReferences() {
        let html = "<img src=\"a.png\"> [sound:b.mp3] <img src=\"https://x/y.png\"> <img src=\"a.png\"> <img src=\"data:image/png;base64,xx\">"
        #expect(AnkiHTML.mediaReferences(inHTML: html) == ["a.png", "b.mp3"])
        let md = "![](a.png) [sound:b.mp3] ![](c.gif)"
        #expect(AnkiHTML.mediaReferences(inMarkdown: md) == ["a.png", "c.gif", "b.mp3"])
        #expect(AnkiHTML.rewriteMediaReferences(inMarkdown: md, renames: ["a.png": "a-1.png", "b.mp3": "b-2.mp3"])
            == "![](a-1.png) [sound:b-2.mp3] ![](c.gif)")
    }

    @Test("Tag conversion and stripping")
    func tags() {
        #expect(AnkiHTML.memtreeTag(fromAnki: "重点::哲学") == "重点/哲学")
        #expect(AnkiHTML.memtreeTag(fromAnki: "c++") == "c__")
        #expect(AnkiHTML.memtreeTag(fromAnki: "2024") == "_2024")
        #expect(AnkiHTML.memtreeTag(fromAnki: "::") == nil)
        #expect(AnkiHTML.ankiTag(fromMemtree: "数学/线代") == "数学::线代")
        #expect(AnkiHTML.stripTags("红黑树 #数据结构 #面试") == "红黑树")
        #expect(AnkiHTML.stripTags("#开头 文本 C# a#b #1 保留") == "文本 C# a#b #1 保留")
        #expect(AnkiHTML.stripTags("line #t\nnext") == "line\nnext")
        #expect(AnkiHTML.matchKey("**父**  {{c1::节点}} #tag") == "父 节点")
    }

    @Test("Sort field stripping and csum match Anki's definition")
    func checksum() {
        // SHA-1("hello") = aaf4c61d dcc5e8a2 … → first 32 bits.
        #expect(AnkiChecksum.fieldChecksum("hello") == 0xAAF4_C61D)
        #expect(AnkiHTML.stripForSortField("<b>物质</b> &amp; <img src=\"x.png\">") == "物质 &  x.png")
        #expect(AnkiHTML.stripForSortField("{{c1::<i>a</i>}}") == "{{c1::a}}")
    }

    @Test("Ease ⇄ difficulty mapping is monotonic and invertible")
    func easeMapping() {
        #expect(AnkiSchedulingMap.difficulty(fromEase: 1300) == 10)
        #expect(AnkiSchedulingMap.difficulty(fromEase: 3500) == 1)
        #expect(AnkiSchedulingMap.difficulty(fromEase: 100) == 10)
        #expect(abs(AnkiSchedulingMap.difficulty(fromEase: 2500) - 5.0909) < 0.001)
        for d in stride(from: 1.0, through: 10.0, by: 0.5) {
            let back = AnkiSchedulingMap.difficulty(fromEase: AnkiSchedulingMap.ease(fromDifficulty: d))
            #expect(abs(back - d) < 0.01)
        }
    }
}
