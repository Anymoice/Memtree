import MindAnkiCore
import SwiftUI
#if os(iOS)
import PencilKit
#endif

/// Computes daily study quota recommendations linked to the user's `HomeCountdownGoal`.
struct CountdownStudyQuota: Sendable, Hashable {
    var goalTitle: String
    var daysRemaining: Int
    var recommendedDailyCards: Int

    static func compute(
        goal: HomeCountdownGoal?,
        unlearnedCards: Int,
        dueToday: Int,
        now: Date = .now
    ) -> CountdownStudyQuota? {
        guard let goal else { return nil }
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: now)
        let startTarget = cal.startOfDay(for: goal.targetDate)
        let days = cal.dateComponents([.day], from: startToday, to: startTarget).day ?? 0
        guard days >= 0 else { return nil }
        let effectiveDays = max(1, days)
        let dailyNew = unlearnedCards > 0 ? Int(ceil(Double(unlearnedCards) / Double(effectiveDays))) : 0
        let totalToday = max(dueToday, dailyNew)
        return CountdownStudyQuota(
            goalTitle: goal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "目标日期" : goal.title,
            daysRemaining: days,
            recommendedDailyCards: totalToday
        )
    }

    var bannerText: String {
        if daysRemaining == 0 {
            return "「\(goalTitle)」就是今天 · 建议完成 \(recommendedDailyCards) 张卡片冲刺"
        }
        return "距「\(goalTitle)」剩 \(daysRemaining) 天 · 建议今日完成 \(recommendedDailyCards) 张"
    }
}

/// Interactive handwriting / scratchpad overlay for flashcard review:
/// - iOS / iPadOS: Native Apple `PencilKit` (`PKCanvasView`) with Apple Pencil & finger support
/// - macOS: Smooth vector `Canvas` stroke pad with mouse/trackpad drawing
/// Auto-clears on card advance unless pinned.
struct ReviewScratchpadOverlay: View {
    let cardIdentity: RowID?
    let onClose: () -> Void

    @State private var isEraser = false
    @State private var isPinned = false
    @State private var clearToken = UUID()
    @State private var undoToken = UUID()
    @State private var inkColor: Color = .primary
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("草稿纸", systemImage: "pencil.and.scribble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    isEraser.toggle()
                } label: {
                    Image(systemName: isEraser ? "eraser.fill" : "pencil.tip")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isEraser ? .orange : .primary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(isEraser ? "切换为画笔" : "切换为橡皮擦")

                Button {
                    undoToken = UUID()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("撤销上一笔")

                Button {
                    clearToken = UUID()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("清空草稿纸")

                Button {
                    isPinned.toggle()
                } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isPinned ? .orange : .secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(isPinned ? "切换卡片时保留笔迹" : "切换卡片时自动清空")

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("收起草稿纸")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            Divider()

            #if os(iOS)
            PencilKitCanvasBridge(
                isEraser: isEraser,
                isDark: colorScheme == .dark,
                clearToken: clearToken,
                undoToken: undoToken
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #else
            MacVectorScratchpadCanvas(
                isEraser: isEraser,
                clearToken: clearToken,
                undoToken: undoToken
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
        }
        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
        .onChange(of: cardIdentity) { _, _ in
            if !isPinned {
                clearToken = UUID()
            }
        }
    }
}

#if os(iOS)
private struct PencilKitCanvasBridge: UIViewRepresentable {
    let isEraser: Bool
    let isDark: Bool
    let clearToken: UUID
    let undoToken: UUID

    final class Coordinator {
        var lastClearToken = UUID()
        var lastUndoToken = UUID()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.tool = currentTool()
        context.coordinator.lastClearToken = clearToken
        context.coordinator.lastUndoToken = undoToken
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        canvas.tool = currentTool()
        if context.coordinator.lastClearToken != clearToken {
            context.coordinator.lastClearToken = clearToken
            canvas.drawing = PKDrawing()
        }
        if context.coordinator.lastUndoToken != undoToken {
            context.coordinator.lastUndoToken = undoToken
            canvas.undoManager?.undo()
        }
    }

    private func currentTool() -> PKTool {
        if isEraser {
            return PKEraserTool(.vector)
        }
        let color: UIColor = isDark ? .white : .label
        return PKInkingTool(.pen, color: color, width: 3.0)
    }
}
#else
private struct MacVectorScratchpadCanvas: View {
    let isEraser: Bool
    let clearToken: UUID
    let undoToken: UUID

    private struct Stroke {
        var points: [CGPoint]
        var isEraser: Bool
    }

    @State private var strokes: [Stroke] = []
    @State private var activeStroke: Stroke?

    var body: some View {
        Canvas { ctx, _ in
            for stroke in strokes + (activeStroke.map { [$0] } ?? []) {
                guard stroke.points.count >= 2 else { continue }
                var path = Path()
                path.move(to: stroke.points[0])
                for pt in stroke.points.dropFirst() {
                    path.addLine(to: pt)
                }
                if stroke.isEraser {
                    ctx.blendMode = .clear
                    ctx.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: 18, lineCap: .round, lineJoin: .round))
                    ctx.blendMode = .normal
                } else {
                    ctx.stroke(path, with: .color(.primary), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if activeStroke == nil {
                        activeStroke = Stroke(points: [value.location], isEraser: isEraser)
                    } else {
                        activeStroke?.points.append(value.location)
                    }
                }
                .onEnded { _ in
                    if let s = activeStroke {
                        strokes.append(s)
                        activeStroke = nil
                    }
                }
        )
        .onChange(of: clearToken) { _, _ in
            strokes.removeAll()
            activeStroke = nil
        }
        .onChange(of: undoToken) { _, _ in
            if !strokes.isEmpty {
                strokes.removeLast()
            }
        }
    }
}
#endif
