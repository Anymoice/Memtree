import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 12 Built-in Vector Cartoon Avatar Presets

enum CartoonAvatarPreset: String, CaseIterable, Identifiable {
    case cat
    case fox
    case panda
    case bunny
    case bear
    case shiba
    case owl
    case koala
    case penguin
    case frog
    case deer
    case chick

    var id: String { rawValue }
    var spec: String { "cartoon:\(rawValue)" }

    static func parse(_ spec: String) -> CartoonAvatarPreset? {
        guard spec.hasPrefix("cartoon:") else { return nil }
        return CartoonAvatarPreset(rawValue: String(spec.dropFirst("cartoon:".count)))
    }

    var title: String {
        switch self {
        case .cat: "橘猫"
        case .fox: "小狐"
        case .panda: "熊猫"
        case .bunny: "白兔"
        case .bear: "小熊"
        case .shiba: "柴犬"
        case .owl: "猫头鹰"
        case .koala: "考拉"
        case .penguin: "企鹅"
        case .frog: "小蛙"
        case .deer: "小鹿"
        case .chick: "小鸡"
        }
    }

    var backgroundColors: (Color, Color) {
        switch self {
        case .cat: (Color(hex: 0xFFF2DF), Color(hex: 0xFBD9B1))
        case .fox: (Color(hex: 0xFFEDE3), Color(hex: 0xFCCBB3))
        case .panda: (Color(hex: 0xEAF6EE), Color(hex: 0xC8EAD5))
        case .bunny: (Color(hex: 0xFCEBF2), Color(hex: 0xF9CFE1))
        case .bear: (Color(hex: 0xF7EFE6), Color(hex: 0xE6D1BA))
        case .shiba: (Color(hex: 0xFFF7DC), Color(hex: 0xFBE4A4))
        case .owl: (Color(hex: 0xECEBFF), Color(hex: 0xD2CFFA))
        case .koala: (Color(hex: 0xEAF3FA), Color(hex: 0xCBE2F5))
        case .penguin: (Color(hex: 0xE7F6FD), Color(hex: 0xC1E8FA))
        case .frog: (Color(hex: 0xEEF9E4), Color(hex: 0xD1EEB8))
        case .deer: (Color(hex: 0xF9F0E3), Color(hex: 0xEBD4B5))
        case .chick: (Color(hex: 0xFFF9D9), Color(hex: 0xFCEB9B))
        }
    }
}

// MARK: - Custom Photo Avatar Codec (192x192 Square JPEG Data URI + In-Memory Cache)

@MainActor
enum UserAvatarImageCodec {
    static let dataPrefix = "data:image/jpeg;base64,"
    private static var decodedCache: [Int: Image] = [:]

    static func isCustomPhoto(_ spec: String) -> Bool {
        spec.hasPrefix(dataPrefix)
    }

    static func cachedImage(for spec: String) -> Image? {
        guard isCustomPhoto(spec) else { return nil }
        let key = spec.hashValue
        if let hit = decodedCache[key] { return hit }
        let b64 = String(spec.dropFirst(dataPrefix.count))
        guard let data = Data(base64Encoded: b64) else { return nil }
        #if os(macOS)
        guard let nsImage = NSImage(data: data) else { return nil }
        let img = Image(nsImage: nsImage)
        #else
        guard let uiImage = UIImage(data: data) else { return nil }
        let img = Image(uiImage: uiImage)
        #endif
        if decodedCache.count > 16 { decodedCache.removeAll(keepingCapacity: true) }
        decodedCache[key] = img
        return img
    }

    /// Center-crops raw image bytes into a crisp 192×192 JPEG data URI (~8-14 KB) that syncs cleanly via `UserProfile`.
    static func encodeCustomPhoto(from rawData: Data) -> String? {
        #if os(macOS)
        guard let source = NSImage(data: rawData) else { return nil }
        let targetSide: CGFloat = 192
        let srcSize = source.size
        guard srcSize.width > 0, srcSize.height > 0 else { return nil }
        let minSide = min(srcSize.width, srcSize.height)
        let cropRect = NSRect(
            x: (srcSize.width - minSide) * 0.5,
            y: (srcSize.height - minSide) * 0.5,
            width: minSide,
            height: minSide
        )
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(targetSide),
            pixelsHigh: Int(targetSide),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(
            in: NSRect(x: 0, y: 0, width: targetSide, height: targetSide),
            from: cropRect,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.76]) else {
            return nil
        }
        return dataPrefix + jpeg.base64EncodedString()
        #else
        guard let source = UIImage(data: rawData) else { return nil }
        let targetSide: CGFloat = 192
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSide, height: targetSide), format: format)
        let rendered = renderer.image { _ in
            let w = source.size.width
            let h = source.size.height
            guard w > 0, h > 0 else { return }
            let scale = max(targetSide / w, targetSide / h)
            let drawW = w * scale
            let drawH = h * scale
            source.draw(in: CGRect(
                x: (targetSide - drawW) * 0.5,
                y: (targetSide - drawH) * 0.5,
                width: drawW,
                height: drawH
            ))
        }
        guard let jpeg = rendered.jpegData(compressionQuality: 0.76) else { return nil }
        return dataPrefix + jpeg.base64EncodedString()
        #endif
    }
}

// MARK: - Unified User Avatar View (Custom Photo / Vector Cartoon / Emoji)

struct UserAvatarView: View {
    @Environment(\.colorScheme) private var colorScheme
    let spec: String
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let photo = UserAvatarImageCodec.cachedImage(for: spec) {
                photo
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else if let cartoon = CartoonAvatarPreset.parse(spec) {
                CartoonAvatarCanvas(preset: cartoon)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                ZStack {
                    Circle()
                        .fill(Theme.monoInk(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.08))
                    Text(spec.isEmpty ? "🌱" : spec)
                        .font(.system(size: size * 0.50))
                }
                .frame(width: size, height: size)
            }
        }
        .overlay(
            Circle()
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.8)
        )
    }
}

// MARK: - Original Vector Cartoon Character Renderer

private struct CartoonAvatarCanvas: View {
    let preset: CartoonAvatarPreset

    var body: some View {
        let (c1, c2) = preset.backgroundColors
        ZStack {
            LinearGradient(colors: [c1, c2], startPoint: .topLeading, endPoint: .bottomTrailing)

            Canvas { ctx, size in
                let s = min(size.width, size.height)
                let cx = size.width * 0.5
                let cy = size.height * 0.54

                func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                    Path(ellipseIn: CGRect(x: cx + x * s - w * s * 0.5, y: cy + y * s - h * s * 0.5, width: w * s, height: h * s))
                }

                func triangle(_ p1: (CGFloat, CGFloat), _ p2: (CGFloat, CGFloat), _ p3: (CGFloat, CGFloat)) -> Path {
                    var p = Path()
                    p.move(to: CGPoint(x: cx + p1.0 * s, y: cy + p1.1 * s))
                    p.addLine(to: CGPoint(x: cx + p2.0 * s, y: cy + p2.1 * s))
                    p.addLine(to: CGPoint(x: cx + p3.0 * s, y: cy + p3.1 * s))
                    p.closeSubpath()
                    return p
                }

                func drawStandardEyes(y: CGFloat = -0.02, sep: CGFloat = 0.13, r: CGFloat = 0.075) {
                    let eyeColor = Color(hex: 0x22242C)
                    ctx.fill(oval(-sep, y, r, r * 1.12), with: .color(eyeColor))
                    ctx.fill(oval(sep, y, r, r * 1.12), with: .color(eyeColor))
                    ctx.fill(oval(-sep - r * 0.16, y - r * 0.22, r * 0.34, r * 0.34), with: .color(.white))
                    ctx.fill(oval(sep - r * 0.16, y - r * 0.22, r * 0.34, r * 0.34), with: .color(.white))
                }

                func drawBlush(y: CGFloat = 0.08, sep: CGFloat = 0.20, color: Color = Color(hex: 0xFF8FA3)) {
                    ctx.fill(oval(-sep, y, 0.11, 0.065), with: .color(color.opacity(0.45)))
                    ctx.fill(oval(sep, y, 0.11, 0.065), with: .color(color.opacity(0.45)))
                }

                func drawCatMouth(y: CGFloat = 0.095, color: Color = Color(hex: 0x3A2E2B)) {
                    var m = Path()
                    let my = cy + y * s
                    m.move(to: CGPoint(x: cx - 0.06 * s, y: my))
                    m.addQuadCurve(to: CGPoint(x: cx, y: my), control: CGPoint(x: cx - 0.03 * s, y: my + 0.045 * s))
                    m.addQuadCurve(to: CGPoint(x: cx + 0.06 * s, y: my), control: CGPoint(x: cx + 0.03 * s, y: my + 0.045 * s))
                    ctx.stroke(m, with: .color(color), style: StrokeStyle(lineWidth: max(1.3, s * 0.028), lineCap: .round, lineJoin: .round))
                }

                func drawSmile(y: CGFloat = 0.10, width: CGFloat = 0.09, color: Color = Color(hex: 0x3A2E2B)) {
                    var m = Path()
                    let my = cy + y * s
                    m.move(to: CGPoint(x: cx - width * s * 0.5, y: my))
                    m.addQuadCurve(to: CGPoint(x: cx + width * s * 0.5, y: my), control: CGPoint(x: cx, y: my + 0.055 * s))
                    ctx.stroke(m, with: .color(color), style: StrokeStyle(lineWidth: max(1.3, s * 0.028), lineCap: .round))
                }

                switch preset {
                case .cat:
                    let fur = Color(hex: 0xF5A456)
                    let inner = Color(hex: 0xFFCFB5)
                    ctx.fill(triangle((-0.27, -0.10), (-0.23, -0.37), (-0.06, -0.22)), with: .color(fur))
                    ctx.fill(triangle((0.27, -0.10), (0.23, -0.37), (0.06, -0.22)), with: .color(fur))
                    ctx.fill(triangle((-0.23, -0.13), (-0.21, -0.30), (-0.10, -0.20)), with: .color(inner))
                    ctx.fill(triangle((0.23, -0.13), (0.21, -0.30), (0.10, -0.20)), with: .color(inner))
                    ctx.fill(oval(0, 0.02, 0.62, 0.54), with: .color(fur))
                    ctx.fill(oval(0, 0.12, 0.30, 0.20), with: .color(Color(hex: 0xFFF5E9)))
                    // Forehead stripes
                    ctx.fill(oval(0, -0.18, 0.04, 0.10), with: .color(Color(hex: 0xD97D2E)))
                    ctx.fill(oval(-0.07, -0.17, 0.032, 0.08), with: .color(Color(hex: 0xD97D2E)))
                    ctx.fill(oval(0.07, -0.17, 0.032, 0.08), with: .color(Color(hex: 0xD97D2E)))
                    drawStandardEyes(y: 0.00, sep: 0.13)
                    drawBlush(y: 0.09, sep: 0.21)
                    ctx.fill(triangle((-0.03, 0.05), (0.03, 0.05), (0, 0.085)), with: .color(Color(hex: 0xE66D7A)))
                    drawCatMouth(y: 0.10)

                case .fox:
                    let fur = Color(hex: 0xED7842)
                    let cream = Color(hex: 0xFFF7EE)
                    ctx.fill(triangle((-0.29, -0.06), (-0.25, -0.40), (-0.05, -0.21)), with: .color(fur))
                    ctx.fill(triangle((0.29, -0.06), (0.25, -0.40), (0.05, -0.21)), with: .color(fur))
                    ctx.fill(triangle((-0.24, -0.11), (-0.22, -0.32), (-0.09, -0.20)), with: .color(Color(hex: 0x3D2B24)))
                    ctx.fill(triangle((0.24, -0.11), (0.22, -0.32), (0.09, -0.20)), with: .color(Color(hex: 0x3D2B24)))
                    ctx.fill(oval(0, 0.02, 0.62, 0.52), with: .color(fur))
                    ctx.fill(oval(-0.14, 0.12, 0.32, 0.26), with: .color(cream))
                    ctx.fill(oval(0.14, 0.12, 0.32, 0.26), with: .color(cream))
                    ctx.fill(oval(0, 0.16, 0.30, 0.22), with: .color(cream))
                    drawStandardEyes(y: -0.01, sep: 0.13)
                    drawBlush(y: 0.08, sep: 0.21)
                    ctx.fill(oval(0, 0.065, 0.07, 0.052), with: .color(Color(hex: 0x2B2524)))
                    drawCatMouth(y: 0.11)

                case .panda:
                    let dark = Color(hex: 0x2A2D34)
                    ctx.fill(oval(-0.23, -0.22, 0.20, 0.20), with: .color(dark))
                    ctx.fill(oval(0.23, -0.22, 0.20, 0.20), with: .color(dark))
                    ctx.fill(oval(0, 0.02, 0.64, 0.56), with: .color(.white))
                    ctx.fill(oval(-0.14, 0.01, 0.19, 0.16), with: .color(dark))
                    ctx.fill(oval(0.14, 0.01, 0.19, 0.16), with: .color(dark))
                    ctx.fill(oval(-0.13, 0.00, 0.055, 0.055), with: .color(.white))
                    ctx.fill(oval(0.13, 0.00, 0.055, 0.055), with: .color(.white))
                    ctx.fill(oval(-0.13, 0.00, 0.026, 0.026), with: .color(dark))
                    ctx.fill(oval(0.13, 0.00, 0.026, 0.026), with: .color(dark))
                    drawBlush(y: 0.11, sep: 0.21)
                    ctx.fill(oval(0, 0.07, 0.08, 0.055), with: .color(dark))
                    drawCatMouth(y: 0.115)

                case .bunny:
                    let white = Color(hex: 0xFFFFFF)
                    let pink = Color(hex: 0xF9B3C7)
                    ctx.fill(oval(-0.14, -0.28, 0.16, 0.42), with: .color(white))
                    ctx.fill(oval(0.14, -0.28, 0.16, 0.42), with: .color(white))
                    ctx.fill(oval(-0.14, -0.27, 0.085, 0.30), with: .color(pink))
                    ctx.fill(oval(0.14, -0.27, 0.085, 0.30), with: .color(pink))
                    ctx.fill(oval(0, 0.06, 0.60, 0.52), with: .color(white))
                    drawStandardEyes(y: 0.04, sep: 0.13)
                    drawBlush(y: 0.12, sep: 0.20, color: Color(hex: 0xFF8AA8))
                    ctx.fill(oval(0, 0.095, 0.055, 0.042), with: .color(Color(hex: 0xF0718D)))
                    drawCatMouth(y: 0.13)

                case .bear:
                    let brown = Color(hex: 0xB57A4B)
                    let muzzle = Color(hex: 0xF0D2B2)
                    ctx.fill(oval(-0.23, -0.21, 0.20, 0.20), with: .color(brown))
                    ctx.fill(oval(0.23, -0.21, 0.20, 0.20), with: .color(brown))
                    ctx.fill(oval(-0.23, -0.21, 0.10, 0.10), with: .color(muzzle))
                    ctx.fill(oval(0.23, -0.21, 0.10, 0.10), with: .color(muzzle))
                    ctx.fill(oval(0, 0.02, 0.62, 0.56), with: .color(brown))
                    ctx.fill(oval(0, 0.11, 0.26, 0.20), with: .color(muzzle))
                    drawStandardEyes(y: -0.02, sep: 0.13)
                    drawBlush(y: 0.08, sep: 0.21)
                    ctx.fill(oval(0, 0.065, 0.085, 0.06), with: .color(Color(hex: 0x3D2618)))
                    drawSmile(y: 0.12, width: 0.10)

                case .shiba:
                    let gold = Color(hex: 0xE69E45)
                    let cream = Color(hex: 0xFFF5E2)
                    ctx.fill(triangle((-0.26, -0.09), (-0.21, -0.36), (-0.06, -0.21)), with: .color(gold))
                    ctx.fill(triangle((0.26, -0.09), (0.21, -0.36), (0.06, -0.21)), with: .color(gold))
                    ctx.fill(oval(0, 0.02, 0.64, 0.56), with: .color(gold))
                    ctx.fill(oval(0, 0.13, 0.50, 0.30), with: .color(cream))
                    // Cute Shiba white eyebrows
                    ctx.fill(oval(-0.12, -0.10, 0.08, 0.045), with: .color(cream))
                    ctx.fill(oval(0.12, -0.10, 0.08, 0.045), with: .color(cream))
                    drawStandardEyes(y: -0.01, sep: 0.13)
                    drawBlush(y: 0.09, sep: 0.22)
                    ctx.fill(oval(0, 0.065, 0.08, 0.055), with: .color(Color(hex: 0x2E241E)))
                    drawCatMouth(y: 0.11)

                case .owl:
                    let feather = Color(hex: 0x7A68C8)
                    let belly = Color(hex: 0xE7E2FA)
                    ctx.fill(triangle((-0.26, -0.16), (-0.24, -0.35), (-0.08, -0.23)), with: .color(feather))
                    ctx.fill(triangle((0.26, -0.16), (0.24, -0.35), (0.08, -0.23)), with: .color(feather))
                    ctx.fill(oval(0, 0.02, 0.62, 0.58), with: .color(feather))
                    ctx.fill(oval(0, 0.17, 0.36, 0.24), with: .color(belly))
                    // Big round spectacles-like owl eye discs
                    ctx.fill(oval(-0.13, -0.02, 0.23, 0.23), with: .color(.white))
                    ctx.fill(oval(0.13, -0.02, 0.23, 0.23), with: .color(.white))
                    drawStandardEyes(y: -0.02, sep: 0.13, r: 0.095)
                    ctx.fill(triangle((-0.05, 0.05), (0.05, 0.05), (0, 0.13)), with: .color(Color(hex: 0xF5A623)))

                case .koala:
                    let gray = Color(hex: 0x93A2B3)
                    let light = Color(hex: 0xDCE4ED)
                    ctx.fill(oval(-0.28, -0.09, 0.24, 0.26), with: .color(gray))
                    ctx.fill(oval(0.28, -0.09, 0.24, 0.26), with: .color(gray))
                    ctx.fill(oval(-0.28, -0.09, 0.14, 0.16), with: .color(light))
                    ctx.fill(oval(0.28, -0.09, 0.14, 0.16), with: .color(light))
                    ctx.fill(oval(0, 0.02, 0.58, 0.54), with: .color(gray))
                    drawStandardEyes(y: -0.02, sep: 0.14)
                    drawBlush(y: 0.09, sep: 0.20)
                    ctx.fill(oval(0, 0.045, 0.12, 0.16), with: .color(Color(hex: 0x3D4652)))
                    drawSmile(y: 0.15, width: 0.08)

                case .penguin:
                    let navy = Color(hex: 0x334863)
                    ctx.fill(oval(0, 0.02, 0.62, 0.58), with: .color(navy))
                    ctx.fill(oval(-0.11, 0.06, 0.30, 0.36), with: .color(.white))
                    ctx.fill(oval(0.11, 0.06, 0.30, 0.36), with: .color(.white))
                    ctx.fill(oval(0, 0.14, 0.44, 0.32), with: .color(.white))
                    drawStandardEyes(y: 0.00, sep: 0.13)
                    drawBlush(y: 0.09, sep: 0.20)
                    ctx.fill(oval(0, 0.075, 0.14, 0.085), with: .color(Color(hex: 0xF7A336)))

                case .frog:
                    let green = Color(hex: 0x6EC45C)
                    let light = Color(hex: 0xDCF5CC)
                    ctx.fill(oval(-0.18, -0.19, 0.22, 0.22), with: .color(green))
                    ctx.fill(oval(0.18, -0.19, 0.22, 0.22), with: .color(green))
                    ctx.fill(oval(-0.18, -0.19, 0.14, 0.14), with: .color(.white))
                    ctx.fill(oval(0.18, -0.19, 0.14, 0.14), with: .color(.white))
                    drawStandardEyes(y: -0.19, sep: 0.18, r: 0.072)
                    ctx.fill(oval(0, 0.05, 0.66, 0.48), with: .color(green))
                    ctx.fill(oval(0, 0.14, 0.44, 0.22), with: .color(light))
                    drawBlush(y: 0.06, sep: 0.22)
                    drawSmile(y: 0.09, width: 0.18, color: Color(hex: 0x2F5E27))

                case .deer:
                    let tan = Color(hex: 0xC98D57)
                    let cream = Color(hex: 0xFCEFD9)
                    let antler = Color(hex: 0x7D5031)
                    // Antlers
                    var a = Path()
                    a.move(to: CGPoint(x: cx - 0.12 * s, y: cy - 0.22 * s))
                    a.addLine(to: CGPoint(x: cx - 0.20 * s, y: cy - 0.38 * s))
                    a.move(to: CGPoint(x: cx - 0.16 * s, y: cy - 0.30 * s))
                    a.addLine(to: CGPoint(x: cx - 0.09 * s, y: cy - 0.35 * s))
                    a.move(to: CGPoint(x: cx + 0.12 * s, y: cy - 0.22 * s))
                    a.addLine(to: CGPoint(x: cx + 0.20 * s, y: cy - 0.38 * s))
                    a.move(to: CGPoint(x: cx + 0.16 * s, y: cy - 0.30 * s))
                    a.addLine(to: CGPoint(x: cx + 0.09 * s, y: cy - 0.35 * s))
                    ctx.stroke(a, with: .color(antler), style: StrokeStyle(lineWidth: max(2, s * 0.042), lineCap: .round))
                    ctx.fill(oval(-0.27, -0.12, 0.18, 0.11), with: .color(tan))
                    ctx.fill(oval(0.27, -0.12, 0.18, 0.11), with: .color(tan))
                    ctx.fill(oval(0, 0.03, 0.56, 0.54), with: .color(tan))
                    ctx.fill(oval(0, 0.12, 0.26, 0.20), with: .color(cream))
                    drawStandardEyes(y: -0.01, sep: 0.13)
                    drawBlush(y: 0.08, sep: 0.20)
                    ctx.fill(oval(0, 0.075, 0.085, 0.065), with: .color(Color(hex: 0xD94B4B)))
                    drawSmile(y: 0.13, width: 0.08)

                case .chick:
                    let yellow = Color(hex: 0xFFD447)
                    // Little top tuft
                    ctx.fill(oval(0, -0.28, 0.08, 0.12), with: .color(yellow))
                    ctx.fill(oval(-0.06, -0.26, 0.07, 0.10), with: .color(yellow))
                    ctx.fill(oval(0.06, -0.26, 0.07, 0.10), with: .color(yellow))
                    ctx.fill(oval(0, 0.03, 0.62, 0.56), with: .color(yellow))
                    drawStandardEyes(y: 0.00, sep: 0.14)
                    drawBlush(y: 0.09, sep: 0.21, color: Color(hex: 0xFF7B6B))
                    ctx.fill(triangle((-0.06, 0.06), (0.06, 0.06), (0, 0.135)), with: .color(Color(hex: 0xF27D24)))
                }
            }
        }
    }
}
