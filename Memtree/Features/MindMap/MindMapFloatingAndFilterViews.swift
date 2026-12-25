import MindAnkiCore
import SwiftUI

// MARK: - 1. Free-Floating Canvas Topics Persistence & Interactive Layer (`#1`)

enum FloatingTopicStore {
    private static func key(for documentID: RowID) -> String {
        "memtree.floatingTopics.doc.\(documentID)"
    }

    static func load(documentID: RowID) -> [MindMapFloatingTopic] {
        guard let data = UserDefaults.standard.data(forKey: key(for: documentID)),
              let decoded = try? JSONDecoder().decode([MindMapFloatingTopic].self, from: data) else {
            return []
        }
        return decoded
    }

    static func save(_ topics: [MindMapFloatingTopic], documentID: RowID) {
        if let data = try? JSONEncoder().encode(topics) {
            UserDefaults.standard.set(data, forKey: key(for: documentID))
        }
    }
}

struct FloatingTopicsCanvasLayer: View {
    @Binding var topics: [MindMapFloatingTopic]
    let documentID: RowID
    let cameraScale: CGFloat
    let stageToScreen: (CGPoint) -> CGPoint
    let isLocked: Bool
    let isDarkCanvas: Bool

    @State private var draggingID: String?
    @State private var dragStartStage: CGPoint = .zero
    @State private var editingTopicID: String?

    var body: some View {
        ZStack {
            ForEach(topics) { topic in
                let screenPos = stageToScreen(CGPoint(x: topic.stageX, y: topic.stageY))
                let accent = Color(hex: topic.colorHex)
                let scale = max(0.55, min(1.5, cameraScale))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(accent)
                        Text(topic.title.isEmpty ? "悬浮主题" : topic.title)
                            .font(.system(size: 13 * scale, weight: .semibold, design: .rounded))
                            .foregroundStyle(isDarkCanvas ? Color.white : Color.primary)
                            .lineLimit(3)
                    }
                    if !topic.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(topic.note)
                            .font(.system(size: 10.5 * scale))
                            .foregroundStyle(isDarkCanvas ? Color.white.opacity(0.72) : Color.secondary)
                            .lineLimit(3)
                    }
                }
                .padding(.horizontal, 12 * scale)
                .padding(.vertical, 8 * scale)
                .frame(minWidth: 96 * scale, maxWidth: 230 * scale, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                        .fill(isDarkCanvas ? Color(hex: 0x1F2430).opacity(0.95) : Color.white.opacity(0.96))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                        .strokeBorder(accent.opacity(0.78), style: StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
                )
                .shadow(color: accent.opacity(0.18), radius: 8, y: 3)
                .position(screenPos)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { val in
                            guard !isLocked else { return }
                            if draggingID != topic.id {
                                draggingID = topic.id
                                dragStartStage = CGPoint(x: topic.stageX, y: topic.stageY)
                            }
                            let s = max(cameraScale, 0.1)
                            if let idx = topics.firstIndex(where: { $0.id == topic.id }) {
                                topics[idx].stageX = Double(dragStartStage.x + val.translation.width / s)
                                topics[idx].stageY = Double(dragStartStage.y + val.translation.height / s)
                            }
                        }
                        .onEnded { _ in
                            draggingID = nil
                            FloatingTopicStore.save(topics, documentID: documentID)
                        }
                )
                .onTapGesture {
                    guard !isLocked else { return }
                    editingTopicID = topic.id
                }
                .popover(isPresented: Binding(
                    get: { editingTopicID == topic.id },
                    set: { if !$0 { editingTopicID = nil } }
                )) {
                    FloatingTopicEditorPopover(
                        topic: Binding(
                            get: { topics.first(where: { $0.id == topic.id }) ?? topic },
                            set: { updated in
                                if let idx = topics.firstIndex(where: { $0.id == topic.id }) {
                                    topics[idx] = updated
                                    FloatingTopicStore.save(topics, documentID: documentID)
                                }
                            }
                        ),
                        onDelete: {
                            topics.removeAll { $0.id == topic.id }
                            FloatingTopicStore.save(topics, documentID: documentID)
                            editingTopicID = nil
                        }
                    )
                }
            }
        }
    }
}

private struct FloatingTopicEditorPopover: View {
    @Binding var topic: MindMapFloatingTopic
    let onDelete: () -> Void
    private let swatches: [UInt32] = [0x4F46E5, 0x0EA5E9, 0x10B981, 0xF59E0B, 0xEF4444, 0x8B5CF6]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("编辑悬浮主题", systemImage: "pin.fill")
                    .font(.caption.weight(.bold))
                Spacer()
                Button(role: .destructive) { onDelete() } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
            TextField("悬浮主题标题…", text: $topic.title)
                .textFieldStyle(.roundedBorder)
            TextField("补充备注（可选）…", text: $topic.note, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                ForEach(swatches, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle().strokeBorder(.white, lineWidth: topic.colorHex == hex ? 2.2 : 0)
                        )
                        .onTapGesture { topic.colorHex = hex }
                }
            }
        }
        .padding(12)
        .frame(width: 260)
        .background(Theme.cardBackground)
    }
}

// MARK: - 2. Mind Map `#Tag` Filter Bar (`#6`)

struct MindMapTagFilterBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let availableTags: [String]
    @Binding var activeTag: String?
    let hasSelectedNode: Bool
    let onQuickAppendTag: (String) -> Void
    let onClose: () -> Void

    private let quickPresets = ["高频考点", "易错", "待核实", "已掌握"]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Label("标签筛选", systemImage: "number")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)

                Button {
                    activeTag = nil
                } label: {
                    Text("全部")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(activeTag == nil ? Theme.monoOnInk(colorScheme) : Color.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(activeTag == nil ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)

                ForEach(availableTags, id: \.self) { tag in
                    let isSelected = activeTag == tag
                    Button {
                        activeTag = isSelected ? nil : tag
                    } label: {
                        Text("#\(tag)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isSelected ? Theme.monoOnInk(colorScheme) : Color.primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(isSelected ? Theme.monoInk(colorScheme) : Color.primary.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }

                if hasSelectedNode {
                    Divider().frame(height: 14)
                    Menu {
                        ForEach(quickPresets, id: \.self) { preset in
                            Button("为当前节点添加 #\(preset)") {
                                onQuickAppendTag(preset)
                            }
                        }
                    } label: {
                        Label("打标签", systemImage: "plus.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                }

                Button {
                    activeTag = nil
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .frame(maxWidth: 560)
    }
}

// MARK: - 3. Recall Mask Inline FSRS Grade Pill (`#12`)

struct MindMapRecallInlineGradePill: View {
    let onGrade: (Rating) -> Void

    var body: some View {
        HStack(spacing: 6) {
            gradeChip("困难", rating: .again, color: Color(hex: 0xEF4444))
            gradeChip("一般", rating: .good, color: Color(hex: 0x3B82F6))
            gradeChip("简单", rating: .easy, color: Color(hex: 0x10B981))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
    }

    private func gradeChip(_ title: String, rating: Rating, color: Color) -> some View {
        Button {
            onGrade(rating)
        } label: {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(color, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
