import MindAnkiCore
import SwiftUI

/// Renders each of the 54 graphical structure schematic cards (`9 directions × 2 node shapes × 3 connector styles`)
/// matching the visual gallery in the `[ 结构 | 配色 ]` inspector.
struct StructurePresetCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let preset: MapStructurePreset
    let isSelected: Bool
    let action: () -> Void

    private var monoSelectionInk: Color {
        colorScheme == .dark ? Color(hex: 0xF2F3F7) : Color(hex: 0x18191D)
    }

    private var rootColor: Color {
        if isSelected { return monoSelectionInk }
        return colorScheme == .dark ? Color(hex: 0xC8CDD8) : Color(hex: 0x3D424F)
    }

    private var lineColor: Color {
        if isSelected { return monoSelectionInk }
        return colorScheme == .dark ? Color(hex: 0xA8AEBC) : Color(hex: 0x4E5360)
    }

    private var childColor: Color {
        if isSelected { return monoSelectionInk.opacity(0.45) }
        return colorScheme == .dark ? Color(hex: 0x6E7482) : Color(hex: 0xB3B7C2)
    }

    private var tileBackground: Color {
        if isSelected {
            return Color.primary.opacity(colorScheme == .dark ? 0.15 : 0.08)
        }
        return colorScheme == .dark ? Color.white.opacity(0.05) : Color.white
    }

    var body: some View {
        Button(action: action) {
            Canvas { ctx, size in
                drawSchematic(ctx: ctx, size: size)
            }
            .frame(height: 62)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tileBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? monoSelectionInk
                            : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08),
                        lineWidth: isSelected ? 1.8 : 0.7
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.structure.title) · \(preset.nodeShape.title) · \(preset.edgeStyle.title)")
    }

    private func nodePath(_ rect: CGRect) -> Path {
        let radius: CGFloat = preset.nodeShape == .capsule ? min(rect.width, rect.height) * 0.5 : 2.0
        return Path(roundedRect: rect, cornerRadius: radius)
    }

    private func stroke(_ ctx: GraphicsContext, _ path: Path) {
        ctx.stroke(
            path,
            with: .color(lineColor),
            style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
        )
    }

    /// Draws a horizontal fan from `origin` (parent border) through `busX` to `targets`.
    private func drawHorizontalFan(_ ctx: GraphicsContext, origin: CGPoint, busX: CGFloat, targets: [CGPoint]) {
        var p = Path()
        switch preset.edgeStyle {
        case .orthogonal:
            p.move(to: origin)
            p.addLine(to: CGPoint(x: busX, y: origin.y))
            if let top = targets.map(\.y).min(), let bot = targets.map(\.y).max() {
                p.move(to: CGPoint(x: busX, y: top))
                p.addLine(to: CGPoint(x: busX, y: bot))
            }
            for t in targets {
                p.move(to: CGPoint(x: busX, y: t.y))
                p.addLine(to: t)
            }
        case .elbow:
            p.move(to: origin)
            p.addLine(to: CGPoint(x: busX, y: origin.y))
            for t in targets {
                var arm = Path()
                arm.move(to: CGPoint(x: busX, y: origin.y))
                if abs(t.y - origin.y) < 0.8 {
                    arm.addLine(to: t)
                } else {
                    let r = min(4.5, abs(t.y - origin.y) * 0.5, abs(t.x - busX) * 0.8)
                    let corner = CGPoint(x: busX, y: t.y)
                    arm.addArc(tangent1End: corner, tangent2End: t, radius: r)
                    arm.addLine(to: t)
                }
                p.addPath(arm)
            }
        case .curve:
            let fork = CGPoint(x: origin.x + (busX - origin.x) * 0.45, y: origin.y)
            p.move(to: origin)
            p.addLine(to: fork)
            for t in targets {
                var c = Path()
                c.move(to: fork)
                let dx = (t.x - fork.x) * 0.55
                c.addCurve(
                    to: t,
                    control1: CGPoint(x: fork.x + dx, y: fork.y),
                    control2: CGPoint(x: t.x - dx, y: t.y)
                )
                p.addPath(c)
            }
        case .flower:
            for t in targets {
                var c = Path()
                c.move(to: origin)
                let dy = t.y - origin.y
                let dx = t.x - origin.x
                c.addCurve(
                    to: t,
                    control1: CGPoint(x: origin.x + dx * 0.20, y: origin.y + dy * 0.82),
                    control2: CGPoint(x: origin.x + dx * 0.68, y: t.y)
                )
                p.addPath(c)
            }
        case .oblique:
            let k1 = origin.x + (busX - origin.x) * 0.4
            let k2 = busX + ((targets.first?.x ?? busX) - busX) * 0.55
            for t in targets {
                p.move(to: origin)
                p.addLine(to: CGPoint(x: k1, y: origin.y))
                p.addLine(to: CGPoint(x: k2, y: t.y))
                p.addLine(to: t)
            }
        }
        stroke(ctx, p)
    }

    /// Draws a vertical fan from `origin` through `busY` to `targets`.
    private func drawVerticalFan(_ ctx: GraphicsContext, origin: CGPoint, busY: CGFloat, targets: [CGPoint]) {
        var p = Path()
        switch preset.edgeStyle {
        case .orthogonal:
            p.move(to: origin)
            p.addLine(to: CGPoint(x: origin.x, y: busY))
            if let left = targets.map(\.x).min(), let right = targets.map(\.x).max() {
                p.move(to: CGPoint(x: left, y: busY))
                p.addLine(to: CGPoint(x: right, y: busY))
            }
            for t in targets {
                p.move(to: CGPoint(x: t.x, y: busY))
                p.addLine(to: t)
            }
        case .elbow:
            p.move(to: origin)
            p.addLine(to: CGPoint(x: origin.x, y: busY))
            for t in targets {
                var arm = Path()
                arm.move(to: CGPoint(x: origin.x, y: busY))
                if abs(t.x - origin.x) < 0.8 {
                    arm.addLine(to: t)
                } else {
                    let r = min(4.5, abs(t.x - origin.x) * 0.5, abs(t.y - busY) * 0.8)
                    let corner = CGPoint(x: t.x, y: busY)
                    arm.addArc(tangent1End: corner, tangent2End: t, radius: r)
                    arm.addLine(to: t)
                }
                p.addPath(arm)
            }
        case .curve:
            let fork = CGPoint(x: origin.x, y: origin.y + (busY - origin.y) * 0.42)
            p.move(to: origin)
            p.addLine(to: fork)
            for t in targets {
                var c = Path()
                c.move(to: fork)
                let dy = (t.y - fork.y) * 0.58
                c.addCurve(
                    to: t,
                    control1: CGPoint(x: fork.x, y: fork.y + dy),
                    control2: CGPoint(x: t.x, y: t.y - dy)
                )
                p.addPath(c)
            }
        case .flower:
            for t in targets {
                var c = Path()
                c.move(to: origin)
                let dx = t.x - origin.x
                let dy = t.y - origin.y
                c.addCurve(
                    to: t,
                    control1: CGPoint(x: origin.x + dx * 0.82, y: origin.y + dy * 0.20),
                    control2: CGPoint(x: t.x, y: origin.y + dy * 0.68)
                )
                p.addPath(c)
            }
        case .oblique:
            let k1 = origin.y + (busY - origin.y) * 0.4
            let k2 = busY + ((targets.first?.y ?? busY) - busY) * 0.55
            for t in targets {
                p.move(to: origin)
                p.addLine(to: CGPoint(x: origin.x, y: k1))
                p.addLine(to: CGPoint(x: t.x, y: k2))
                p.addLine(to: t)
            }
        }
        stroke(ctx, p)
    }

    private func drawLBranch(_ ctx: GraphicsContext, from s: CGPoint, to e: CGPoint, verticalFirst: Bool = true) {
        var p = Path()
        p.move(to: s)
        let corner = verticalFirst ? CGPoint(x: s.x, y: e.y) : CGPoint(x: e.x, y: s.y)
        switch preset.edgeStyle {
        case .orthogonal:
            p.addLine(to: corner)
            p.addLine(to: e)
        case .elbow:
            let r = min(5.0, abs(e.x - s.x) * 0.65, abs(e.y - s.y) * 0.65)
            p.addArc(tangent1End: corner, tangent2End: e, radius: max(0.5, r))
            p.addLine(to: e)
        case .curve, .flower:
            p.addQuadCurve(to: e, control: corner)
        case .oblique:
            let mid = CGPoint(x: s.x + (e.x - s.x) * 0.45, y: e.y)
            p.addLine(to: mid)
            p.addLine(to: e)
        }
        stroke(ctx, p)
    }

    private func drawSchematic(ctx: GraphicsContext, size: CGSize) {
        let cx = size.width * 0.5
        let cy = size.height * 0.5

        switch preset.structure {
        case .balanced:
            let root = CGRect(x: cx - 8.5, y: cy - 4.5, width: 17, height: 9)
            ctx.fill(nodePath(root), with: .color(rootColor))
            let ys: [CGFloat] = [cy - 10, cy, cy + 10]
            var rightTargets: [CGPoint] = []
            var leftTargets: [CGPoint] = []
            for y in ys {
                let rr = CGRect(x: cx + 19, y: y - 2.6, width: 9.5, height: 5.2)
                let lr = CGRect(x: cx - 28.5, y: y - 2.6, width: 9.5, height: 5.2)
                ctx.fill(nodePath(rr), with: .color(childColor))
                ctx.fill(nodePath(lr), with: .color(childColor))
                rightTargets.append(CGPoint(x: rr.minX - 1, y: y))
                leftTargets.append(CGPoint(x: lr.maxX + 1, y: y))
            }
            drawHorizontalFan(ctx, origin: CGPoint(x: root.maxX, y: cy), busX: cx + 13.5, targets: rightTargets)
            drawHorizontalFan(ctx, origin: CGPoint(x: root.minX, y: cy), busX: cx - 13.5, targets: leftTargets)

        case .right:
            let root = CGRect(x: cx - 22, y: cy - 5, width: 18, height: 10)
            ctx.fill(nodePath(root), with: .color(rootColor))
            let ys: [CGFloat] = [cy - 10, cy, cy + 10]
            var targets: [CGPoint] = []
            for y in ys {
                let cr = CGRect(x: cx + 11, y: y - 2.8, width: 11, height: 5.6)
                ctx.fill(nodePath(cr), with: .color(childColor))
                targets.append(CGPoint(x: cr.minX - 1, y: y))
            }
            drawHorizontalFan(ctx, origin: CGPoint(x: root.maxX, y: cy), busX: cx + 4, targets: targets)

        case .left:
            let root = CGRect(x: cx + 4, y: cy - 5, width: 18, height: 10)
            ctx.fill(nodePath(root), with: .color(rootColor))
            let ys: [CGFloat] = [cy - 10, cy, cy + 10]
            var targets: [CGPoint] = []
            for y in ys {
                let cr = CGRect(x: cx - 22, y: y - 2.8, width: 11, height: 5.6)
                ctx.fill(nodePath(cr), with: .color(childColor))
                targets.append(CGPoint(x: cr.maxX + 1, y: y))
            }
            drawHorizontalFan(ctx, origin: CGPoint(x: root.minX, y: cy), busX: cx - 4, targets: targets)

        case .down:
            let root = CGRect(x: cx - 9.5, y: cy - 16, width: 19, height: 9.5)
            ctx.fill(nodePath(root), with: .color(rootColor))
            let xs: [CGFloat] = [cx - 14, cx, cx + 14]
            var targets: [CGPoint] = []
            for x in xs {
                let cr = CGRect(x: x - 5.2, y: cy + 8, width: 10.4, height: 6)
                ctx.fill(nodePath(cr), with: .color(childColor))
                targets.append(CGPoint(x: x, y: cr.minY - 1))
            }
            drawVerticalFan(ctx, origin: CGPoint(x: cx, y: root.maxY), busY: cy + 1.5, targets: targets)

        case .up:
            let root = CGRect(x: cx - 9.5, y: cy + 6.5, width: 19, height: 9.5)
            ctx.fill(nodePath(root), with: .color(rootColor))
            let xs: [CGFloat] = [cx - 14, cx, cx + 14]
            var targets: [CGPoint] = []
            for x in xs {
                let cr = CGRect(x: x - 5.2, y: cy - 14, width: 10.4, height: 6)
                ctx.fill(nodePath(cr), with: .color(childColor))
                targets.append(CGPoint(x: x, y: cr.maxY + 1))
            }
            drawVerticalFan(ctx, origin: CGPoint(x: cx, y: root.minY), busY: cy - 1.5, targets: targets)

        case .timelineHorizontal:
            let root = CGRect(x: cx - 23, y: cy - 4.5, width: 15, height: 9)
            let topChild = CGRect(x: cx - 5, y: cy - 15.5, width: 12, height: 6.5)
            let midChild = CGRect(x: cx - 2, y: cy - 3.3, width: 12, height: 6.6)
            let endChild = CGRect(x: cx + 15, y: cy - 3.3, width: 11, height: 6.6)
            let botChild = CGRect(x: cx + 12, y: cy + 9, width: 12, height: 6.5)

            var spine = Path()
            spine.move(to: CGPoint(x: root.maxX, y: cy))
            spine.addLine(to: CGPoint(x: midChild.minX, y: cy))
            spine.move(to: CGPoint(x: midChild.maxX, y: cy))
            spine.addLine(to: CGPoint(x: endChild.minX, y: cy))
            stroke(ctx, spine)

            drawLBranch(ctx, from: CGPoint(x: root.midX + 1, y: root.minY), to: CGPoint(x: topChild.minX - 1, y: topChild.midY))
            drawLBranch(ctx, from: CGPoint(x: midChild.midX, y: midChild.maxY), to: CGPoint(x: botChild.minX - 1, y: botChild.midY))

            ctx.fill(nodePath(root), with: .color(rootColor))
            for c in [topChild, midChild, endChild, botChild] {
                ctx.fill(nodePath(c), with: .color(childColor))
            }

        case .timelineVertical:
            let root = CGRect(x: cx - 18, y: cy - 17, width: 16, height: 8.5)
            let m1 = CGRect(x: cx - 16, y: cy - 3.2, width: 12, height: 6.4)
            let m2 = CGRect(x: cx - 16, y: cy + 10, width: 12, height: 6.4)
            let r1 = CGRect(x: cx + 9, y: cy - 9.5, width: 12, height: 6.4)
            let r2 = CGRect(x: cx + 9, y: cy + 2.5, width: 12, height: 6.4)

            var spine = Path()
            spine.move(to: CGPoint(x: root.midX, y: root.maxY))
            spine.addLine(to: CGPoint(x: m1.midX, y: m1.minY))
            spine.move(to: CGPoint(x: m1.midX, y: m1.maxY))
            spine.addLine(to: CGPoint(x: m2.midX, y: m2.minY))
            stroke(ctx, spine)

            drawHorizontalFan(
                ctx,
                origin: CGPoint(x: m1.maxX, y: m1.midY),
                busX: cx + 2.5,
                targets: [CGPoint(x: r1.minX - 1, y: r1.midY), CGPoint(x: r2.minX - 1, y: r2.midY)]
            )

            ctx.fill(nodePath(root), with: .color(rootColor))
            for c in [m1, m2, r1, r2] {
                ctx.fill(nodePath(c), with: .color(childColor))
            }

        case .tree:
            let root = CGRect(x: cx - 17, y: cy - 16, width: 18, height: 9)
            let c1 = CGRect(x: cx + 4, y: cy - 2.5, width: 13, height: 6.5)
            let c2 = CGRect(x: cx + 4, y: cy + 9, width: 13, height: 6.5)
            let trunkX = root.midX
            var stem = Path()
            stem.move(to: CGPoint(x: trunkX, y: root.maxY))
            stem.addLine(to: CGPoint(x: trunkX, y: c1.midY))
            stem.addLine(to: CGPoint(x: c1.minX - 1, y: c1.midY))
            stroke(ctx, stem)
            drawLBranch(ctx, from: CGPoint(x: trunkX, y: c1.midY), to: CGPoint(x: c2.minX - 1, y: c2.midY))

            ctx.fill(nodePath(root), with: .color(rootColor))
            ctx.fill(nodePath(c1), with: .color(childColor))
            ctx.fill(nodePath(c2), with: .color(childColor))

        case .treeLeft:
            let root = CGRect(x: cx - 1, y: cy - 16, width: 18, height: 9)
            let c1 = CGRect(x: cx - 17, y: cy - 2.5, width: 13, height: 6.5)
            let c2 = CGRect(x: cx - 17, y: cy + 9, width: 13, height: 6.5)
            let trunkX = root.midX
            var stem = Path()
            stem.move(to: CGPoint(x: trunkX, y: root.maxY))
            stem.addLine(to: CGPoint(x: trunkX, y: c1.midY))
            stem.addLine(to: CGPoint(x: c1.maxX + 1, y: c1.midY))
            stroke(ctx, stem)
            drawLBranch(ctx, from: CGPoint(x: trunkX, y: c1.midY), to: CGPoint(x: c2.maxX + 1, y: c2.midY))

            ctx.fill(nodePath(root), with: .color(rootColor))
            ctx.fill(nodePath(c1), with: .color(childColor))
            ctx.fill(nodePath(c2), with: .color(childColor))
        }
    }
}
