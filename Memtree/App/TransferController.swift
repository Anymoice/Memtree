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

/// Drives Anki `.apkg` import / export: pickers, background work, user-facing report.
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

    weak var app: AppModel?

    var isPickingImport = false
    var isPickingExport = false
    private(set) var exportDocument: ApkgFile?
    private(set) var exportFilename = "Memtree.apkg"
    /// Non-nil while an import / export is running.
    private(set) var progressMessage: String?

    var importOptions = ApkgImportOptions()
    var exportOptions = ApkgExportOptions()

    private var importFolderID: RowID?

    // MARK: Import

    func beginImport(into folderID: RowID?) {
        importFolderID = folderID
        isPickingImport = true
    }

    func handleImportSelection(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            Task { for url in urls { await importFile(url, into: importFolderID) } }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { app?.show(error) }
        }
    }

    /// Imports a package from any URL (picker result, Finder "Open With", share sheet).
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

    /// Copies a (possibly security-scoped) file into a private temp folder.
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

    func beginExport(documentIDs: [RowID]) {
        guard let app, let database = app.database else { return }
        guard !documentIDs.isEmpty else {
            app.info("没有可导出的文档")
            return
        }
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
                isPickingExport = true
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
