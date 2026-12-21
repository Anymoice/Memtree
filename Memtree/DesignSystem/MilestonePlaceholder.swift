import SwiftUI

/// Visible marker for screens scheduled in a later milestone (UI shell only — no core logic lives here).
struct MilestonePlaceholder: View {
    let title: LocalizedStringKey
    let systemImage: String
    let milestone: Int
    let summary: LocalizedStringKey

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(summary)
        } actions: {
            Text("里程碑 \(milestone)")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.tint.opacity(0.12), in: Capsule())
        }
        .navigationTitle(title)
    }
}
