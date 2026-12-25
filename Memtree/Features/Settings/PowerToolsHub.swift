import MindAnkiCore
import SwiftUI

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
