import CoreGraphics
import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct ScreenSpaceRelationOverlay: View {
    let relation: MindMapRelation
    let sourceStageRect: CGRect
    let targetStageRect: CGRect
    let curveStage: CubicRelationGeometry
    let camera: PinchPanCamera
    let isSelected: Bool
    let isEditingLabel: Bool
    let canvasColor: Color
    let onTapPill: () -> Void
    let onRequestEditLabel: () -> Void
    let onLiveUpdate: (MindMapRelation) -> Void
    let onCommit: (MindMapRelation) -> Void

    @State private var draftLabel: String = ""
    @FocusState private var labelFocused: Bool

    var body: some View {
        let midScreen = camera.stageToScreen(curveStage.mid)

        Group {
            if isEditingLabel {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(relation.color.color)
                    TextField("输入连接线文字…", text: $draftLabel)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .frame(minWidth: 96, maxWidth: 180)
                        .focused($labelFocused)
                        .onSubmit {
                            commitLabel()
                        }
                    Button {
                        commitLabel()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(relation.color.color)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(canvasColor))
                .overlay(Capsule().strokeBorder(relation.color.color, lineWidth: 1.6))
                .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                .position(midScreen)
                .onAppear {
                    draftLabel = relation.label
                    DispatchQueue.main.async {
                        labelFocused = true
                    }
                }
            } else if !relation.label.isEmpty || isSelected {
                Button {
                    if isSelected {
                        onRequestEditLabel()
                    } else {
                        onTapPill()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 9, weight: .bold))
                        if !relation.label.isEmpty {
                            Text(relation.label)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        } else {
                            Text("添加文字")
                                .font(.system(size: 10.5, weight: .medium))
                                .opacity(0.82)
                        }
                    }
                    .foregroundStyle(relation.color.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(canvasColor))
                    .overlay(
                        Capsule().strokeBorder(
                            isSelected ? MindMapCanvas.selectionSkyBlue : relation.color.color.opacity(0.88),
                            lineWidth: isSelected ? 1.8 : 1.2
                        )
                    )
                    .shadow(color: .black.opacity(isSelected ? 0.16 : 0.08), radius: isSelected ? 4 : 2, y: 1)
                }
                .buttonStyle(.plain)
                .scaleEffect(max(0.18, camera.scale))
                .position(midScreen)
            }

            if isSelected {
                controlPointHandle(
                    screenPoint: camera.stageToScreen(curveStage.c1),
                    isControl1: true
                )
                controlPointHandle(
                    screenPoint: camera.stageToScreen(curveStage.c2),
                    isControl1: false
                )
            }
        }
    }

    private func controlPointHandle(screenPoint: CGPoint, isControl1: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 13, height: 13)
                .overlay(
                    Circle()
                        .strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 2.6)
                )
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        }
        .frame(width: 30, height: 30)
        .contentShape(Circle())
        .help("拖拽自由调节连接线弧度（双击重置控制点）")
        .onTapGesture(count: 2) {
            var updated = relation
            if isControl1 {
                updated.control1DX = nil
                updated.control1DY = nil
            } else {
                updated.control2DX = nil
                updated.control2DY = nil
            }
            onCommit(updated)
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("mindMapViewportSpace"))
                .onChanged { value in
                    let stagePt = camera.screenToStage(value.location)
                    onLiveUpdate(updatedRelation(draggingTo: stagePt, isControl1: isControl1))
                }
                .onEnded { value in
                    let stagePt = camera.screenToStage(value.location)
                    onCommit(updatedRelation(draggingTo: stagePt, isControl1: isControl1))
                }
        )
        .position(screenPoint)
    }

    private func updatedRelation(draggingTo stagePt: CGPoint, isControl1: Bool) -> MindMapRelation {
        var updated = relation
        if updated.control1DX == nil || updated.control1DY == nil {
            updated.control1DX = Double(curveStage.c1.x - sourceStageRect.midX)
            updated.control1DY = Double(curveStage.c1.y - sourceStageRect.midY)
        }
        if updated.control2DX == nil || updated.control2DY == nil {
            updated.control2DX = Double(curveStage.c2.x - targetStageRect.midX)
            updated.control2DY = Double(curveStage.c2.y - targetStageRect.midY)
        }
        if isControl1 {
            updated.control1DX = Double(stagePt.x - sourceStageRect.midX)
            updated.control1DY = Double(stagePt.y - sourceStageRect.midY)
        } else {
            updated.control2DX = Double(stagePt.x - targetStageRect.midX)
            updated.control2DY = Double(stagePt.y - targetStageRect.midY)
        }
        return updated
    }

    private func commitLabel() {
        var updated = relation
        updated.label = draftLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        onCommit(updated)
    }
}

// MARK: - Interactive Node Width Drag Handle

struct NodeWidthResizeHandle: View {
    let nodeID: RowID
    let currentWidth: CGFloat
    let hasCustomWidth: Bool
    let zoomScale: CGFloat
    let tint: Color
    let onLiveWidth: (CGFloat?) -> Void
    let onCommitWidth: (Int?) -> Void

    @State private var dragStartWidth: CGFloat?

    var body: some View {
        Capsule()
            .fill(Color.white)
            .frame(width: 7.5, height: 24)
            .overlay(Capsule().strokeBorder(tint, lineWidth: 1.9))
            .shadow(color: .black.opacity(0.16), radius: 2.5)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .help("左右拖拽调整节点宽度（双击恢复自动宽度）")
            .onTapGesture(count: 2) {
                dragStartWidth = nil
                onLiveWidth(nil)
                onCommitWidth(nil)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let base = dragStartWidth ?? currentWidth
                        if dragStartWidth == nil { dragStartWidth = currentWidth }
                        let delta = value.translation.width / max(zoomScale, 0.2)
                        let clamped = min(max(base + delta, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max))
                        onLiveWidth(clamped)
                    }
                    .onEnded { value in
                        let base = dragStartWidth ?? currentWidth
                        let delta = value.translation.width / max(zoomScale, 0.2)
                        let clamped = Int(min(max(base + delta, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)).rounded())
                        dragStartWidth = nil
                        onLiveWidth(nil)
                        onCommitWidth(clamped)
                    }
            )
    }
}

#if os(macOS)
final class MacContextActionItem: NSMenuItem {
    private let callback: () -> Void

    init(title: String, action callback: @escaping () -> Void) {
        self.callback = callback
        super.init(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invoke(_ sender: Any?) {
        callback()
    }
}
#endif

// MARK: - Interactive Mind Map View (4-Pillar Scene Graph + Zero-Redraw Camera + 3 Floating Toolbars)

enum CanvasTapTarget: Equatable {
    case node(RowID)
    case virtualRoot
    case relation(String)
    case group(String)
    case emptyCanvas
}

struct InspectedNodeImage: Identifiable {
    let id = UUID()
    let nodeID: RowID
    let title: String
    let filename: String
    let width: CGFloat
}


extension GestureFrameSnapshot {
    @MainActor
    func NumericMatches(
        camera: PinchPanCamera,
        viewportSize: CGSize,
        layoutGeneration: UInt64,
        paintGeneration: UInt64
    ) -> Bool {
        camera.canReuseSnapshot(
            self,
            viewportSize: CGSize(width: round(viewportSize.width), height: round(viewportSize.height)),
            layoutGeneration: layoutGeneration,
            paintGeneration: paintGeneration
        )
    }
}

// MARK: - Interactive Bird's-Eye Corner Minimap

struct MindMapMinimapView: View {
    let layout: MindMapLayout.Result
    let naturalSize: CGSize
    let margin: CGPoint
    let visibleRect: CGRect
    let palette: MapPalette
    let selected: RowID?
    let onTapCanvasPoint: (CGPoint) -> Void

    private let minimapWidth: CGFloat = 152
    private let minimapHeight: CGFloat = 100
    private let inset: CGFloat = 8

    var body: some View {
        let safeW = max(naturalSize.width, 1)
        let safeH = max(naturalSize.height, 1)
        let innerW = minimapWidth - inset * 2
        let innerH = minimapHeight - inset * 2
        let fit = min(innerW / safeW, innerH / safeH)
        let offsetX = inset + (innerW - safeW * fit) * 0.5
        let offsetY = inset + (innerH - safeH * fit) * 0.5

        Canvas { ctx, _ in
            for key in layout.order {
                guard let frame = layout.frames[key] else { continue }
                let r = frame.rect.offsetBy(dx: margin.x, dy: margin.y)
                let miniRect = CGRect(
                    x: offsetX + r.minX * fit,
                    y: offsetY + r.minY * fit,
                    width: max(2.2, r.width * fit),
                    height: max(1.8, r.height * fit)
                )
                let color: Color = if frame.depth == 0 {
                    palette.rootFill
                } else if key == selected {
                    .orange
                } else {
                    palette.branchColor(frame.branchIndex).opacity(0.75)
                }
                ctx.fill(Path(roundedRect: miniRect, cornerRadius: 1.5), with: .color(color))
            }

            let clampedVis = CGRect(
                x: max(0, min(visibleRect.minX, safeW)),
                y: max(0, min(visibleRect.minY, safeH)),
                width: min(visibleRect.width, safeW),
                height: min(visibleRect.height, safeH)
            )
            let vpRect = CGRect(
                x: offsetX + clampedVis.minX * fit,
                y: offsetY + clampedVis.minY * fit,
                width: max(10, min(innerW, clampedVis.width * fit)),
                height: max(8, min(innerH, clampedVis.height * fit))
            )
            let vpPath = Path(roundedRect: vpRect, cornerRadius: 3)
            ctx.fill(vpPath, with: .color(palette.rootFill.opacity(0.14)))
            ctx.stroke(vpPath, with: .color(palette.rootFill), lineWidth: 1.2)
        }
        .frame(width: minimapWidth, height: minimapHeight)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let cx = (value.location.x - offsetX) / max(fit, 0.0001)
                    let cy = (value.location.y - offsetY) / max(fit, 0.0001)
                    onTapCanvasPoint(CGPoint(x: cx, y: cy))
                }
        )
        .nativeGlassSurface(
            in: RoundedRectangle(cornerRadius: 12, style: .continuous),
            interactive: true,
            overDarkCanvas: palette.isDark
        )
        .help("鸟瞰小地图（点击或拖拽快速定位导图分支）")
    }
}

/// Binary payload (PNG or Vector PDF) for `.fileExporter`.
struct BinaryExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png, .pdf, .data] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

typealias PNGDocument = BinaryExportDocument
