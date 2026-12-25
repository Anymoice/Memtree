import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Unified Learning Power Tools & Offline Archive Section (in「我的」)

struct PowerToolsAndArchiveSection: View {
    @Environment(AppModel.self) private var app
    @State private var showKnowledgeGraph = false
    @State private var showTemplates = false
    @State private var showPDFImporter = false
    @State private var showPomodoro = false
    @State private var showAudioReview = false
    @State private var showFilteredCram = false
    @State private var showStudyHeatmap = false
    @State private var showFSRSOptimizer = false
    @State private var showLoadBalancer = false
    @State private var showConflictSnapshots = false
    @State private var showRestoreArchivePicker = false

    var body: some View {
        Section("学习效率与知识工具") {
            Button { showKnowledgeGraph = true } label: {
                SettingsRowLabel(title: "全局知识图谱（双向链接星图）", systemImage: "network")
            }
            .buttonStyle(.plain)

            Button { showTemplates = true } label: {
                SettingsRowLabel(title: "从学习模板新建思维导图", systemImage: "square.grid.2x2")
            }
            .buttonStyle(.plain)

            Button { showPDFImporter = true } label: {
                SettingsRowLabel(title: "PDF 目录一键转思维导图", systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(.plain)

            Button { showPomodoro = true } label: {
                SettingsRowLabel(title: "专注番茄钟与今日成就海报", systemImage: "timer")
            }
            .buttonStyle(.plain)

            Button { showAudioReview = true } label: {
                SettingsRowLabel(title: "听觉磨耳朵复习（语音连播）", systemImage: "headphones")
            }
            .buttonStyle(.plain)

            Button { showFilteredCram = true } label: {
                SettingsRowLabel(title: "顽固错题本与多维自定义组卷", systemImage: "line.3.horizontal.decrease.circle")
            }
            .buttonStyle(.plain)

            Button { showStudyHeatmap = true } label: {
                SettingsRowLabel(title: "学习热力图与掌握度看板", systemImage: "flame.fill")
            }
            .buttonStyle(.plain)

            Button { showFSRSOptimizer = true } label: {
                SettingsRowLabel(title: "FSRS-5 个人记忆曲线拟合", systemImage: "chart.line.uptrend.xyaxis")
            }
            .buttonStyle(.plain)

            Button { showLoadBalancer = true } label: {
                SettingsRowLabel(title: "未来 30 天复习负荷预测与均衡", systemImage: "waveform.path.ecg")
            }
            .buttonStyle(.plain)

            Button { showConflictSnapshots = true } label: {
                SettingsRowLabel(title: "时光机与同步冲突安全快照", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.plain)

            Button { exportOfflineArchive() } label: {
                SettingsRowLabel(title: "导出完整离线归档（.memtree-backup）", systemImage: "archivebox.fill")
            }
            .buttonStyle(.plain)

            Button { showRestoreArchivePicker = true } label: {
                SettingsRowLabel(title: "从离线归档恢复全部数据与媒体", systemImage: "arrow.down.doc.fill")
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $showKnowledgeGraph) { KnowledgeGraphSheet() }
        .sheet(isPresented: $showTemplates) {
            MindMapTemplateGallerySheet { template in
                createMindMap(from: template)
            }
        }
        .sheet(isPresented: $showPomodoro) { FocusPomodoroSheet() }
        .sheet(isPresented: $showAudioReview) { HandsFreeAudioReviewSheet() }
        .sheet(isPresented: $showFilteredCram) { FilteredCramSessionSheet() }
        .sheet(isPresented: $showStudyHeatmap) { StudyHeatmapAndMasterySheet() }
        .sheet(isPresented: $showFSRSOptimizer) { FSRSOptimizerSheet() }
        .sheet(isPresented: $showLoadBalancer) { ReviewLoadBalancerSheet() }
        .sheet(isPresented: $showConflictSnapshots) { SyncConflictDiffSheet() }
        .fileImporter(
            isPresented: $showPDFImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                do {
                    let doc = try PDFOutlineMindMapImporter.importPDF(at: url, into: app.outline, folderID: nil)
                    if let docID = doc.id {
                        app.open(docID)
                    }
                    app.info("已从 PDF 目录生成导图「\(doc.title)」")
                } catch {
                    app.show(error)
                }
            }
        }
        .fileImporter(
            isPresented: $showRestoreArchivePicker,
            allowedContentTypes: [.data, .zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first, let db = app.database {
                do {
                    let mediaDir = try? AppPaths.mediaDirectory()
                    let restoredMedia = try FullArchiveBackupController.restoreArchive(at: url, into: db, mediaDirectory: mediaDir)
                    app.info("已完整还原离线归档（含 \(restoredMedia) 个媒体文件）")
                } catch {
                    app.show(error)
                }
            }
        }
    }

    private func createMindMap(from template: MindMapTemplatePreset) {
        do {
            let doc = try app.outline.createDocument(title: template.name)
            guard let docID = doc.id else { return }
            try? app.outline.setMapPresentation(docID, structure: template.structure)
            func insertBranches(_ branches: [MindMapTemplatePreset.Branch], parentID: RowID?) throws {
                for b in branches {
                    let node = try app.outline.insertNode(documentID: docID, .lastChild(of: parentID), content: b.title)
                    if let nid = node.id {
                        if let note = b.note, !note.isEmpty {
                            _ = try? app.outline.updateNode(nid, note: .some(note))
                        }
                        if !b.children.isEmpty {
                            try insertBranches(b.children, parentID: nid)
                        }
                    }
                }
            }
            try insertBranches(template.branches, parentID: nil)
            app.open(docID)
            app.info("已套用模板「\(template.name)」")
        } catch {
            app.show(error)
        }
    }

    private func exportOfflineArchive() {
        guard let db = app.database else { return }
        do {
            let mediaDir = try? AppPaths.mediaDirectory()
            let archiveURL = try FullArchiveBackupController.exportArchive(database: db, mediaDirectory: mediaDir)
            #if os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
            app.info("已导出完整离线归档至访达：\(archiveURL.lastPathComponent)")
            #else
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
               var top = scene.keyWindow?.rootViewController {
                while let presented = top.presentedViewController { top = presented }
                let vc = UIActivityViewController(activityItems: [archiveURL], applicationActivities: nil)
                if let pop = vc.popoverPresentationController {
                    pop.sourceView = top.view
                    pop.sourceRect = CGRect(x: top.view.bounds.midX, y: 80, width: 1, height: 1)
                }
                top.present(vc, animated: true)
            }
            #endif
        } catch {
            app.show(error)
        }
    }
}

// MARK: - macOS Menu Bar Global Quick Capture View

#if os(macOS)
struct MacMenuBarQuickCaptureView: View {
    @Environment(AppModel.self) private var app
    @State private var title = ""
    @State private var bodyText = ""
    @State private var destination: SharedInboxItem.Destination = .inboxMindMap
    @State private var savedHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Memtree 速记", systemImage: "brain.head.profile")
                    .font(.headline)
                Spacer()
                Picker("", selection: $destination) {
                    Text("收集箱导图").tag(SharedInboxItem.Destination.inboxMindMap)
                    Text("新建闪卡").tag(SharedInboxItem.Destination.standaloneCard)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }

            TextField(destination == .standaloneCard ? "输入卡片正面问题…" : "输入想法或知识点标题…", text: $title)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $bodyText)
                .font(.callout)
                .frame(height: 82)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))

            HStack {
                if savedHint {
                    Label("已保存", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
                Spacer()
                Button("存入 Memtree") {
                    saveCapture()
                }
                .buttonStyle(.borderedProminent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func saveCapture() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        app.bootstrap()
        let encodedTitle = cleanTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleanTitle
        let encodedBody = bodyText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let destStr = destination == .standaloneCard ? "card" : "map"
        if let url = URL(string: "memtree://inbox?title=\(encodedTitle)&body=\(encodedBody)&dest=\(destStr)") {
            app.handleDeepLink(url)
        }
        title = ""
        bodyText = ""
        savedHint = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            savedHint = false
        }
    }
}
#endif
