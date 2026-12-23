import Foundation
import MindAnkiApkg
import MindAnkiDatabase
import MindAnkiModels
import Testing

@Suite("MindMapExporter XMind & FreeMind Round-Trip Tests")
struct MindMapExporterTests {
    @Test("Export to XMind (.xmind) ZIP and re-import cleanly via MindMapImporter")
    func xmindExportRoundTrip() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let doc = try outline.createDocument(title: "操作系统核心知识")
        let root = try outline.nodes(in: doc.id!).first!
        _ = try outline.updateNode(root.id!, content: "操作系统核心知识")
        let proc = try outline.insertNode(documentID: doc.id!, .lastChild(of: root.id!), content: "进程与线程", note: "上下文切换开销")
        _ = try outline.insertNode(documentID: doc.id!, .lastChild(of: proc.id!), content: "调度算法")
        let mem = try outline.insertNode(documentID: doc.id!, .lastChild(of: root.id!), content: "虚拟内存")
        try outline.upsertRelation(
            doc.id!,
            MindMapRelation(fromNodeID: proc.id!, toNodeID: mem.id!, label: "页表隔离")
        )

        let exporter = MindMapExporter(database: db)
        let xmindData = try exporter.exportXMindData(documentID: doc.id!)
        #expect(xmindData.count > 100)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("roundtrip-\(UUID().uuidString).xmind")
        try xmindData.write(to: tmpURL)
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let parsed = try MindMapImporter.parseXMind(at: tmpURL)
        let importer = MindMapImporter(database: db)
        let docs = try importer.importDocuments(parsed, into: nil)
        let importedDoc = try #require(docs.first)

        let importedNodes = try outline.nodes(in: importedDoc.id!)
        let contents = importedNodes.map(\.content)
        #expect(contents.contains(where: { $0.contains("进程与线程") }))
        #expect(contents.contains(where: { $0.contains("虚拟内存") }))
        #expect(contents.contains(where: { $0.contains("调度算法") }))
    }

    @Test("Export to FreeMind (.mm) XML and re-import cleanly via MindMapImporter")
    func freemindExportRoundTrip() throws {
        let db = try AppDatabase.inMemory()
        let outline = OutlineRepository(db)
        let doc = try outline.createDocument(title: "计算机网络")
        let root = try outline.nodes(in: doc.id!).first!
        _ = try outline.updateNode(root.id!, content: "计算机网络")
        let tcp = try outline.insertNode(documentID: doc.id!, .lastChild(of: root.id!), content: "TCP/IP 协议栈", note: "三次握手与四次挥手")
        _ = try outline.insertNode(documentID: doc.id!, .lastChild(of: tcp.id!), content: "拥塞控制")

        let exporter = MindMapExporter(database: db)
        let mmXML = try exporter.exportFreeMindText(documentID: doc.id!)
        #expect(mmXML.contains("<map version=\"1.0.1\">"))
        #expect(mmXML.contains("TCP/IP 协议栈"))
        #expect(mmXML.contains("三次握手与四次挥手"))

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("roundtrip-\(UUID().uuidString).mm")
        try Data(mmXML.utf8).write(to: tmpURL)
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let parsed = try #require(MindMapImporter.parseFreeMind(mmXML))
        let importer = MindMapImporter(database: db)
        let docs = try importer.importDocuments([parsed], into: nil)
        let importedDoc = try #require(docs.first)

        let importedNodes = try outline.nodes(in: importedDoc.id!)
        #expect(importedNodes.contains(where: { $0.content.contains("拥塞控制") }))
    }
}
