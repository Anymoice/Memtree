import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: - Self-Contained Share Queue Writer (Matches SharedEcosystemStorage)

private struct ShareQueuedInboxItem: Codable {
    let id: UUID
    let title: String
    let body: String
    let sourceURL: String?
    let destination: String
    let createdAt: Date
}

private enum ShareExtensionStorage {
    static let appGroupID = "group.com.anymoice.memtree"
    static let inboxFilename = "shared-inbox.json"
    static let inboxDefaultsKey = "memtree.shared.inboxQueue"

    static func enqueue(_ item: ShareQueuedInboxItem) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970

        var queue: [ShareQueuedInboxItem] = []
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
        let defaults = UserDefaults(suiteName: appGroupID) ?? .standard

        if let dir = container,
           let data = try? Data(contentsOf: dir.appendingPathComponent(inboxFilename)),
           let existing = try? decoder.decode([ShareQueuedInboxItem].self, from: data) {
            queue = existing
        } else if let data = defaults.data(forKey: inboxDefaultsKey),
                  let existing = try? decoder.decode([ShareQueuedInboxItem].self, from: data) {
            queue = existing
        }

        queue.append(item)
        if let encoded = try? encoder.encode(queue) {
            if let dir = container {
                try? encoded.write(to: dir.appendingPathComponent(inboxFilename), options: .atomic)
            }
            defaults.set(encoded, forKey: inboxDefaultsKey)
        }
    }
}

// MARK: - Share Composer SwiftUI View

private struct ShareComposerView: View {
    @State var titleText: String
    @State var bodyText: String
    let sourceURL: String?
    @State private var destination: String = "inboxMindMap"
    let onSave: (String, String, String?, String) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("保存目标") {
                    Picker("存入位置", selection: $destination) {
                        Text("「收集箱」思维导图").tag("inboxMindMap")
                        Text("新建独立闪卡").tag("standaloneCard")
                    }
                    .pickerStyle(.segmented)
                }

                Section("标题 / 卡片正面") {
                    TextField("输入标题或问题…", text: $titleText)
                }

                Section("备注 / 卡片背面") {
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 96)
                }

                if let sourceURL, !sourceURL.isEmpty {
                    Section("来源链接") {
                        Text(sourceURL)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .navigationTitle("收入 Memtree")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(titleText, bodyText, sourceURL, destination)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 360)
        #endif
    }
}

// MARK: - Platform ShareViewController

#if os(iOS)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        Task { @MainActor in
            let (title, body, urlStr) = await extractSharedContent(from: extensionContext)
            let hosting = UIHostingController(
                rootView: ShareComposerView(
                    titleText: title,
                    bodyText: body,
                    sourceURL: urlStr,
                    onSave: { [weak self] t, b, u, dest in
                        ShareExtensionStorage.enqueue(ShareQueuedInboxItem(
                            id: UUID(),
                            title: t,
                            body: b,
                            sourceURL: u,
                            destination: dest,
                            createdAt: .now
                        ))
                        self?.extensionContext?.completeRequest(returningItems: nil)
                    },
                    onCancel: { [weak self] in
                        self?.extensionContext?.cancelRequest(withError: NSError(domain: "MemtreeShare", code: 0))
                    }
                )
            )
            addChild(hosting)
            hosting.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(hosting.view)
            NSLayoutConstraint.activate([
                hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
                hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
            hosting.didMove(toParent: self)
        }
    }
}
#else
final class ShareViewController: NSViewController {
    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 380))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { @MainActor in
            let (title, body, urlStr) = await extractSharedContent(from: extensionContext)
            let hosting = NSHostingController(
                rootView: ShareComposerView(
                    titleText: title,
                    bodyText: body,
                    sourceURL: urlStr,
                    onSave: { [weak self] t, b, u, dest in
                        ShareExtensionStorage.enqueue(ShareQueuedInboxItem(
                            id: UUID(),
                            title: t,
                            body: b,
                            sourceURL: u,
                            destination: dest,
                            createdAt: .now
                        ))
                        self?.extensionContext?.completeRequest(returningItems: nil)
                    },
                    onCancel: { [weak self] in
                        self?.extensionContext?.cancelRequest(withError: NSError(domain: "MemtreeShare", code: 0))
                    }
                )
            )
            addChild(hosting)
            hosting.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(hosting.view)
            NSLayoutConstraint.activate([
                hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
                hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
        }
    }
}
#endif

@MainActor
private func extractSharedContent(from context: NSExtensionContext?) async -> (String, String, String?) {
    guard let items = context?.inputItems as? [NSExtensionItem] else {
        return ("", "", nil)
    }
    var extractedText = ""
    var extractedURL: String? = nil

    for item in items {
        if let attr = item.attributedContentText?.string, !attr.isEmpty, extractedText.isEmpty {
            extractedText = attr
        }
        for provider in item.attachments ?? [] {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier), extractedURL == nil {
                if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    extractedURL = url.absoluteString
                }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), extractedText.isEmpty {
                if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    extractedText = text
                }
            }
        }
    }

    let trimmed = extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = trimmed.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    let title = lines.first.map { String($0.prefix(80)) } ?? (extractedURL ?? "")
    let body = lines.count > 1 ? lines.dropFirst().joined(separator: "\n") : ""
    return (title, body, extractedURL)
}
