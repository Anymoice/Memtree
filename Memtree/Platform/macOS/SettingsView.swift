#if os(macOS)
import MindAnkiCore
import SwiftUI

/// macOS Settings scene (⌘,). FSRS retention & parameters are wired in milestone 1.
struct SettingsView: View {
    var body: some View {
        Form {
            LabeledContent("数据库架构版本", value: "\(MindAnkiCoreInfo.schemaVersion)")
            LabeledContent("FSRS 默认目标保留率", value: FSRSParameters.default.desiredRetention.formatted(.percent))
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .padding()
    }
}
#endif
