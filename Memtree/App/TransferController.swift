import Foundation
import MindAnkiCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// `.apkg` file wrapper handed to `.fileExporter` (streams the temp file, never loads it in memory).
struct ApkgFile: FileDocument {
    static let readableContentTypes: [UTType] = [TransferController.apkgType]
    let url: URL

    init(url: URL) { self.url = url }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.featureUnsupported)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: url, options: .immediate)
    }
}

/// Drives Anki `.apkg` import / export AND multi-format Mind Map / AI structure import.
@MainActor
@Observable
final class TransferController {
    nonisolated static let apkgType = UTType(importedAs: "net.ankiweb.apkg", conformingTo: .zip)
    nonisolated static var importTypes: [UTType] {
        var types: [UTType] = [UTType(importedAs: "net.ankiweb.apkg", conformingTo: .zip)]
        if let byExtension = UTType(filenameExtension: "apkg"), !types.contains(byExtension) { types.append(byExtension) }
        if let colpkg = UTType(filenameExtension: "colpkg") { types.append(colpkg) }
        return types
    }

    /// Content types allowed by the Mind Map file picker (`.xmind`, `.opml`, `.mm`, `.md`, `.txt`, `.json`, `.xml`).
    /// Includes `.data` so iOS Files never greys out `.xmind` / `.opml` / `.mm` when no 3rd-party app registered them.
    nonisolated static var mindMapImportTypes: [UTType] {
        var types: [UTType] = [.plainText, .json, .xml, .data]
        for ext in ["xmind", "opml", "mm", "md", "markdown"] {
            if let t = UTType(filenameExtension: ext), !types.contains(t) {
                types.append(t)
            }
        }
        return types
    }

    weak var app: AppModel?

    var isPickingImport = false
    var isPickingMindMapFile = false
    var isShowingMindMapImportSheet = false
    var isShowingApkgImportPrompt = false
    var isShowingApkgExportPrompt = false
    var isPickingExport = false

    /// Optional context when opening Mind Map / AI import from inside a folder or open document.
    private(set) var importFolderID: RowID?
    private(set) var targetDocumentID: RowID?
    private(set) var targetParentNodeID: RowID?
    private(set) var pendingExportDocumentIDs: [RowID] = []

    private(set) var exportDocument: ApkgFile?
    private(set) var exportFilename = "Memtree.apkg"
    private(set) var progressMessage: String?

    var importOptions = ApkgImportOptions()
    var exportOptions = ApkgExportOptions()

    // MARK: Mind Map & AI Import

    func beginMindMapImport(intoFolder folderID: RowID? = nil, targetDocument: RowID? = nil, targetParentNode: RowID? = nil) {
        importFolderID = folderID
        targetDocumentID = targetDocument
        targetParentNodeID = targetParentNode
        isShowingMindMapImportSheet = true
    }

    func pickMindMapFiles(intoFolder folderID: RowID? = nil) {
        importFolderID = folderID
        isPickingMindMapFile = true
    }

    func handleMindMapFileSelection(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            Task {
                for url in urls {
                    await importMindMapFile(url, into: importFolderID)
                }
            }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { app?.show(error) }
        }
    }

    func importMindMapFile(_ url: URL, into folderID: RowID? = nil) async {
        guard let app, let database = app.database else { return }
        let ext = url.pathExtension.lowercased()
        if ["apkg", "colpkg"].contains(ext) {
            await importFile(url, into: folderID)
            return
        }
        progressMessage = "正在解析 \(url.lastPathComponent)…"
        defer { progressMessage = nil }

        let limit = app.preferences.defaultDailyNewLimit
        let structure = app.preferences.defaultMapStructure
        let theme = app.preferences.defaultMapTheme
        let edge = app.preferences.defaultMapEdge

        do {
            let docs = try await Task.detached(priority: .userInitiated) {
                let local = try Self.copyToTemporary(url)
                defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) }
                let maps = try MindMapImporter.parseFile(at: local)
                return try MindMapImporter(database: database).importDocuments(
                    maps,
                    into: folderID,
                    dailyNewLimit: limit,
                    mapStructure: structure,
                    mapTheme: theme,
                    mapEdge: edge
                )
            }.value
            isShowingMindMapImportSheet = false
            if let first = docs.first?.id {
                app.open(first)
            }
            app.info("已成功导入 \(docs.count) 份思维导图")
        } catch {
            app.banner = .init(message: "导图导入失败：\(Self.describe(error))", isError: true)
        }
    }

    // MARK: Anki .apkg Import

    /// Presents contextual Anki `.apkg` compatibility tips & import options before opening the file picker.
    func beginImport(into folderID: RowID?) {
        importFolderID = folderID
        isShowingApkgImportPrompt = true
    }

    /// Invoked from `ApkgImportPromptSheet` once the user confirms options.
    func proceedToPickImportFile() {
        isShowingApkgImportPrompt = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.isPickingImport = true
        }
    }

    func handleImportSelection(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            Task { for url in urls { await importFile(url, into: importFolderID) } }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { app?.show(error) }
        }
    }

    func importFile(_ url: URL, into folderID: RowID? = nil) async {
        guard let app, let database = app.database else { return }
        progressMessage = "正在导入 \(url.lastPathComponent)…"
        defer { progressMessage = nil }

        let options = importOptions
        do {
            let report = try await Task.detached(priority: .userInitiated) {
                let local = try Self.copyToTemporary(url)
                defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) }
                let media = try AppPaths.mediaDirectory()
                return try ApkgImporter(database: database, mediaDirectory: media)
                    .importPackage(at: local, into: folderID, options: options)
            }.value
            app.info(Self.describe(report))
            if report.documentIDs.count == 1, let id = report.documentIDs.first {
                app.open(id)
            }
        } catch {
            app.banner = .init(message: "导入失败：\(Self.describe(error))", isError: true)
        }
    }

    nonisolated static func copyToTemporary(_ url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(url.lastPathComponent.isEmpty ? "deck.apkg" : url.lastPathComponent)
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readURL in
            do { try FileManager.default.copyItem(at: readURL, to: target) } catch { copyError = error }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        return target
    }

    // MARK: Export

    /// Presents contextual Anki `.apkg` compatibility / local backup tips & export options before packaging.
    func beginExport(documentIDs: [RowID]) {
        guard let app else { return }
        guard !documentIDs.isEmpty else {
            app.info("没有可导出的文档")
            return
        }
        pendingExportDocumentIDs = documentIDs
        isShowingApkgExportPrompt = true
    }

    var pendingExportSummaryTitle: String {
        guard let app else { return "Anki 牌组" }
        let titles = pendingExportDocumentIDs.compactMap { app.document($0)?.title }
        if titles.count == 1 { return "「\(titles[0])」" }
        if pendingExportDocumentIDs.count == app.library.documents.count && titles.count > 1 {
            return "全部 \(titles.count) 份文档（全库备份）"
        }
        return "\(pendingExportDocumentIDs.count) 份文档"
    }

    /// Packages the `.apkg` archive and opens `.fileExporter` after options are confirmed.
    func executePendingExport() {
        let documentIDs = pendingExportDocumentIDs
        isShowingApkgExportPrompt = false
        guard let app, let database = app.database, !documentIDs.isEmpty else { return }

        let titles = documentIDs.compactMap { app.document($0)?.title }
        let name = (titles.count == 1 ? titles[0] : "Memtree \(titles.count) 个文档")
        exportFilename = Self.sanitize(name) + ".apkg"
        progressMessage = "正在打包 \(exportFilename)…"
        let options = exportOptions
        let filename = exportFilename

        Task {
            defer { progressMessage = nil }
            do {
                let (url, report) = try await Task.detached(priority: .userInitiated) {
                    let dir = FileManager.default.temporaryDirectory
                        .appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let url = dir.appendingPathComponent(filename)
                    let media = try? AppPaths.mediaDirectory()
                    let report = try ApkgExporter(database: database, mediaDirectory: media)
                        .export(documentIDs: documentIDs, to: url, options: options)
                    return (url, report)
                }.value
                exportDocument = ApkgFile(url: url)
                lastExportReport = report
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    self.isPickingExport = true
                }
            } catch {
                app.banner = .init(message: "导出失败：\(Self.describe(error))", isError: true)
            }
        }
    }

    private var lastExportReport: ApkgExportReport?

    func handleExportResult(_ result: Result<URL, any Error>) {
        defer {
            if let url = exportDocument?.url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            exportDocument = nil
        }
        switch result {
        case .success:
            if let report = lastExportReport {
                var message = "已导出 \(report.notes) 条笔记、\(report.cards) 张卡片"
                if report.mediaFiles > 0 { message += "、\(report.mediaFiles) 个媒体文件" }
                if !report.missingMedia.isEmpty { message += "（\(report.missingMedia.count) 个媒体缺失）" }
                app?.info(message)
            }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { app?.show(error) }
        }
    }

    // MARK: Formatting

    nonisolated static func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Memtree" : cleaned
    }

    nonisolated static func describe(_ report: ApkgImportReport) -> String {
        var parts = ["导入完成：\(report.notesImported) 条笔记 → \(report.cardsCreated) 张卡片"]
        if report.notesUpdated > 0 { parts.append("更新 \(report.notesUpdated) 条") }
        if report.notesSkipped > 0 { parts.append("跳过 \(report.notesSkipped) 条") }
        if report.cardsWithProgress > 0 { parts.append("保留 \(report.cardsWithProgress) 张卡片的复习进度") }
        if report.mediaFilesCopied > 0 { parts.append("\(report.mediaFilesCopied) 个媒体文件") }
        if !report.warnings.isEmpty { parts.append("\(report.warnings.count) 条警告") }
        return parts.joined(separator: "，")
    }

    nonisolated static func describe(_ error: any Error) -> String {
        if let localized = (error as? any LocalizedError)?.errorDescription { return localized }
        if !(Swift.type(of: error) is NSError.Type), let described = error as? any CustomStringConvertible {
            return described.description
        }
        return error.localizedDescription
    }
}
