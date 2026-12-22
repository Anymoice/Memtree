import CoreGraphics
import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Node Typography & Cached Measurement

/// Typography / padding of one mind-map node, derived from its depth, the
/// map structure, theme template, custom width, XMind markers/numbering, and inline note.
struct MapNodeStyle: Hashable {
    var depth: Int
    var theme: MapTheme = .ocean
    var compact: Bool = false
    var heading: Int = 0
    var textStyle: NodeTextStyle = []
    var underlineTopic = false
    /// Primary topic (`depth == 1`) in `.underline` template (`image1.png`): unboxed bold text over a thick colored bar.
    var thickPrimaryUnderline = false
    /// Root or primary topic (`depth <= 1`) in `.capsule` template (`image2.png`): full pill capsule.
    var fullCapsule = false
    var isDone = false
    var markerCount: Int = 0
    var numberPrefix: String?
    var noteText: String?
    var imageFilenames: [String] = []
    var isEditingNote = false
    var customWidth: CGFloat?

    static let imageThumbnailHeight: CGFloat = 86

    init(
        depth: Int,
        node: OutlineNode?,
        structure: MapStructure,
        theme: MapTheme = .ocean,
        compact: Bool = false,
        numberPrefix: String? = nil,
        overrideWidth: CGFloat? = nil,
        isEditingNote: Bool = false
    ) {
        self.depth = depth
        self.theme = theme
        self.compact = compact
        heading = node?.heading ?? 0
        textStyle = node?.textStyle ?? []
        isDone = node?.isDone ?? false
        markerCount = node?.markerList.count ?? 0
        self.numberPrefix = numberPrefix
        self.isEditingNote = isEditingNote
        imageFilenames = node.map { MathAndMediaFormatter.extractImageFilenames($0.content) } ?? []
        if let rawNote = node?.note?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNote.isEmpty {
            let formattedNote = MathAndMediaFormatter.formatInlineMath(MathAndMediaFormatter.stripImageMarkdown(rawNote))
            noteText = formattedNote.isEmpty ? rawNote : formattedNote
        } else {
            noteText = nil
        }
        if let overrideWidth {
            customWidth = overrideWidth
        } else if let w = node?.customWidth {
            customWidth = CGFloat(NodeWidth.clamp(w))
        } else {
            customWidth = nil
        }
        let plainSingleBlock = noteText == nil && imageFilenames.isEmpty && !isEditingNote
        thickPrimaryUnderline = theme.isUnderlineTemplate && depth == 1 && structure.usesUnderlineTopics && plainSingleBlock
        fullCapsule = theme.isCapsuleTemplate && (depth == 0 || depth == 1)
        underlineTopic = (depth >= 2 && structure.usesUnderlineTopics && plainSingleBlock) || thickPrimaryUnderline
    }

    var fontSize: CGFloat {
        let base: CGFloat = switch depth {
        case 0: 18
        case 1: 15
        default: 13.5
        }
        return base + NodeHeading.sizeBoost(heading)
    }

    static let noteFontSize: CGFloat = 11.5

    var isBold: Bool { depth == 0 || thickPrimaryUnderline || (fullCapsule && depth == 1) || textStyle.contains(.bold) }
    var isSemibold: Bool { depth == 1 || heading > 0 }

    var font: Font {
        var f = Font.system(size: fontSize, weight: isBold ? .bold : isSemibold ? .semibold : .regular, design: .rounded)
        if textStyle.contains(.italic) { f = f.italic() }
        return f
    }

    var platformFont: PlatformFont {
        let weight: PlatformFont.Weight = isBold ? .bold : isSemibold ? .semibold : .regular
        return PlatformFont.systemFont(ofSize: fontSize, weight: weight)
    }

    static var notePlatformFont: PlatformFont {
        PlatformFont.systemFont(ofSize: noteFontSize, weight: .regular)
    }

    var padding: CGSize {
        let vTrim: CGFloat = compact ? 2 : 0
        if depth == 0 {
            return CGSize(width: fullCapsule ? 24 : 20, height: max(8, 12 - vTrim))
        }
        if thickPrimaryUnderline {
            return CGSize(width: 8, height: max(5, 7 - vTrim))
        }
        if depth == 1 {
            return CGSize(width: fullCapsule ? 18 : 14, height: max(6, 8 - vTrim))
        }
        if underlineTopic {
            return CGSize(width: 7, height: max(3.5, 5 - vTrim * 0.7))
        }
        return CGSize(width: 11, height: max(5, 7 - vTrim))
    }

    var cornerRadius: CGFloat {
        if fullCapsule { return 999 }
        return switch depth {
        case 0: 12
        case 1: 10
        default: 8
        }
    }

    /// Leading width occupied by completion checkmark + XMind markers + sequence number prefix.
    var leadingAccessoryWidth: CGFloat {
        var w: CGFloat = 0
        if isDone { w += 19 }
        if markerCount > 0 { w += CGFloat(markerCount) * 18 + 2 }
        if let prefix = numberPrefix, !prefix.isEmpty {
            w += CGFloat(prefix.count) * (fontSize * 0.58) + 8
        }
        return w
    }
}

/// Fast cached node measurer supporting multi-thousand-node mind maps.
@MainActor
final class MindMapMeasurer {
    private struct NodeFastKey: Hashable {
        var nodeID: RowID
        var updatedAt: Double
        var depthBucket: Int
        var themeKind: Int
        var compact: Bool
        var underline: Bool
        var numberPrefix: String?
        var customWidth: Int
        var isEditingNote: Bool
    }

    static let shared = MindMapMeasurer()
    private var cache: [String: CGSize] = [:]
    private var fastNodeCache: [NodeFastKey: CGSize] = [:]
    let defaultMaxWidth: CGFloat = 260
    let maxNoteHeight: CGFloat = 72

    func sizeForNode(_ node: OutlineNode, plainLabel: String, style: MapNodeStyle, fastEstimate: Bool = false) -> CGSize {
        let themeKind = style.fullCapsule ? 2 : (style.thickPrimaryUnderline ? 1 : 0)
        if let id = node.id {
            let fKey = NodeFastKey(
                nodeID: id,
                updatedAt: node.updatedAt.timeIntervalSince1970,
                depthBucket: min(style.depth, 2),
                themeKind: themeKind,
                compact: style.compact,
                underline: style.underlineTopic,
                numberPrefix: style.numberPrefix,
                customWidth: style.customWidth.map { Int($0.rounded()) } ?? -1,
                isEditingNote: style.isEditingNote
            )
            if let hit = fastNodeCache[fKey] { return hit }
            let computed = (fastEstimate && !style.isEditingNote && style.noteText == nil && style.imageFilenames.isEmpty)
                ? fastEstimatedSize(plainLabel, style: style)
                : size(plainLabel, style: style)
            if fastNodeCache.count > 16_000 { fastNodeCache.removeAll(keepingCapacity: true) }
            fastNodeCache[fKey] = computed
            return computed
        }
        return size(plainLabel, style: style)
    }

    /// Sub-millisecond O(L) glyph advance estimator used on initial open of 450+ node mind maps
    /// so 2,000–5,000 node maps lay out in < 15ms without thousands of CoreText allocations.
    private func fastEstimatedSize(_ text: String, style: MapNodeStyle) -> CGSize {
        let pad = style.padding
        let fixedOuterWidth = style.customWidth.map { min(max($0, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)) }
        let availableContentWidth = fixedOuterWidth.map { max(44, $0 - pad.width * 2 - 4) } ?? defaultMaxWidth
        let titleAvailWidth = max(36, availableContentWidth - style.leadingAccessoryWidth)

        let fs = style.fontSize * (style.isBold ? 1.04 : 1.0)
        let lineHeight = ceil(style.fontSize * 1.32)
        var maxLineWidth: CGFloat = 0
        var totalLines = 0

        let paragraphs = text.isEmpty ? [" "[...]] : text.split(separator: "\n", omittingEmptySubsequences: false)
        for para in paragraphs {
            var lineW: CGFloat = 0
            for scalar in para.unicodeScalars {
                let adv: CGFloat
                if scalar.value <= 0x007F {
                    adv = fs * 0.56
                } else if scalar.value >= 0x2E80 {
                    adv = fs * 1.03
                } else {
                    adv = fs * 0.72
                }
                lineW += adv
            }
            let wrapped = max(1, Int(ceil(max(lineW, 1) / titleAvailWidth)))
            totalLines += wrapped
            maxLineWidth = max(maxLineWidth, min(lineW, titleAvailWidth))
        }

        let contentWidth = ceil(max(maxLineWidth, fs)) + style.leadingAccessoryWidth
        let contentHeight = max(CGFloat(max(totalLines, 1)) * lineHeight, style.markerCount > 0 ? 18 : 0)
        let finalWidth = fixedOuterWidth ?? (contentWidth + pad.width * 2 + 8)
        let finalHeight = contentHeight + pad.height * 2
        return CGSize(width: ceil(finalWidth), height: ceil(finalHeight))
    }

    func size(_ text: String, style: MapNodeStyle) -> CGSize {
        let widthTag = style.customWidth.map { "\(Int($0.rounded()))" } ?? "auto"
        let key = "\(style.fontSize)|\(style.isBold)|\(style.isSemibold)|\(Int(style.leadingAccessoryWidth))|\(style.depth)|\(style.padding.width)x\(style.padding.height)|\(style.underlineTopic)|\(style.isEditingNote)|\(style.imageFilenames.count)|\(widthTag)|\(text)|\(style.noteText ?? "")"
        if let cached = cache[key] { return cached }

        let pad = style.padding
        let fixedOuterWidth = style.customWidth.map { min(max($0, CGFloat(NodeWidth.min)), CGFloat(NodeWidth.max)) }
        let availableContentWidth: CGFloat
        if let fixedOuterWidth {
            availableContentWidth = max(44, fixedOuterWidth - pad.width * 2 - 4)
        } else {
            availableContentWidth = defaultMaxWidth
        }

        let titleAvailWidth = max(36, availableContentWidth - style.leadingAccessoryWidth)
        let label = text.isEmpty ? " " : text
        let titleRect = NSAttributedString(string: label, attributes: [.font: style.platformFont])
            .boundingRect(
                with: CGSize(width: titleAvailWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )

        var contentWidth = ceil(min(titleRect.width, titleAvailWidth)) + style.leadingAccessoryWidth
        var contentHeight = max(ceil(titleRect.height), style.markerCount > 0 ? 18 : 0)

        if !style.imageFilenames.isEmpty {
            contentWidth = max(contentWidth, min(availableContentWidth, 148))
            contentHeight += 6 + MapNodeStyle.imageThumbnailHeight
        }

        if style.isEditingNote {
            let editorNote = style.noteText ?? "输入备注…"
            let noteAvailWidth = max(176, availableContentWidth - 14)
            let noteRect = NSAttributedString(string: editorNote, attributes: [.font: MapNodeStyle.notePlatformFont])
                .boundingRect(
                    with: CGSize(width: noteAvailWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
            contentWidth = max(contentWidth, 210)
            contentHeight += 8 + max(56, min(ceil(noteRect.height) + 32, 148))
        } else if let note = style.noteText, !note.isEmpty {
            let noteAvailWidth = max(56, availableContentWidth - 14)
            let noteRect = NSAttributedString(string: note, attributes: [.font: MapNodeStyle.notePlatformFont])
                .boundingRect(
                    with: CGSize(width: noteAvailWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
            let noteBoxWidth = ceil(min(noteRect.width, noteAvailWidth)) + 16
            let noteBoxHeight = min(ceil(noteRect.height), maxNoteHeight) + 10
            contentWidth = max(contentWidth, noteBoxWidth)
            contentHeight += 6 + noteBoxHeight
        }

        let finalWidth = fixedOuterWidth ?? (contentWidth + pad.width * 2 + 6)
        let finalHeight = contentHeight + pad.height * 2

        let result = CGSize(width: ceil(finalWidth), height: ceil(finalHeight))
        if cache.count > 12_000 { cache.removeAll(keepingCapacity: true) }
        cache[key] = result
        return result
    }
}

// MARK: - Isolated Inline Title & Inline Note Editors (Zero-Lag, Bounded Height, Paste-Filtered)

/// Native AppKit/UIKit inline node title editor with full CJK IME support and paste-filtered typing stats.
private struct InlineNodeEditorView: View {
    let nodeID: RowID
    let initialText: String
    let initialSeed: String?
    let fontSize: CGFloat
    let isBold: Bool
    let isSemibold: Bool
    let isItalic: Bool
    let textColor: Color
    let onCommit: (RowID, String, Int) -> Void
    let onCancel: () -> Void
    let onSwitchToNote: () -> Void

    @State private var draft: String
    @State private var typedCount = 0
    @State private var didFinish = false

    init(
        nodeID: RowID,
        initialText: String,
        initialSeed: String? = nil,
        fontSize: CGFloat,
        isBold: Bool,
        isSemibold: Bool,
        isItalic: Bool,
        textColor: Color,
        onCommit: @escaping (RowID, String, Int) -> Void,
        onCancel: @escaping () -> Void,
        onSwitchToNote: @escaping () -> Void
    ) {
        self.nodeID = nodeID
        self.initialText = initialText
        self.initialSeed = initialSeed
        self.fontSize = fontSize
        self.isBold = isBold
        self.isSemibold = isSemibold
        self.isItalic = isItalic
        self.textColor = textColor
        self.onCommit = onCommit
        self.onCancel = onCancel
        self.onSwitchToNote = onSwitchToNote
        _draft = State(initialValue: initialText)
    }

    var body: some View {
        MindMapNativeTextEditor(
            text: $draft,
            placeholder: "输入主题…",
            fontSize: fontSize,
            isBold: isBold,
            isSemibold: isSemibold,
            isItalic: isItalic,
            textColor: textColor,
            commitsOnReturn: true,
            initialSeed: initialSeed,
            maxHeight: 112,
            onTypedDelta: { typedCount += $0 },
            onCommit: { finishCommit() },
            onCancel: {
                didFinish = true
                onCancel()
            },
            onSwitchToNote: {
                finishCommit()
                onSwitchToNote()
            }
        )
        .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear {
            if !didFinish {
                didFinish = true
                onCommit(nodeID, draft, typedCount)
            }
        }
    }

    private func finishCommit() {
        guard !didFinish else { return }
        didFinish = true
        onCommit(nodeID, draft, typedCount)
    }
}

/// Direct inline note editor embedded right inside the Mind Map node card with strict height cap (`<= 140pt`).
private struct InlineNoteEditorView: View {
    let nodeID: RowID
    let initialNote: String
    let fontSize: CGFloat
    let isRoot: Bool
    let isDark: Bool
    let textColor: Color
    let onCommit: (RowID, String, Int) -> Void
    let onCancel: () -> Void
    let onSwitchToTitle: () -> Void

    @State private var draft: String
    @State private var typedCount = 0
    @State private var didFinish = false

    init(
        nodeID: RowID,
        initialNote: String,
        fontSize: CGFloat,
        isRoot: Bool,
        isDark: Bool,
        textColor: Color,
        onCommit: @escaping (RowID, String, Int) -> Void,
        onCancel: @escaping () -> Void,
        onSwitchToTitle: @escaping () -> Void
    ) {
        self.nodeID = nodeID
        self.initialNote = initialNote
        self.fontSize = fontSize
        self.isRoot = isRoot
        self.isDark = isDark
        self.textColor = textColor
        self.onCommit = onCommit
        self.onCancel = onCancel
        self.onSwitchToTitle = onSwitchToTitle
        _draft = State(initialValue: initialNote)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(isRoot ? Color.white.opacity(0.8) : Color.orange)
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("备注")
                        .font(.system(size: max(10, fontSize * 0.85), weight: .bold))
                        .foregroundStyle(isRoot ? Color.white.opacity(0.9) : Color.orange)
                    Spacer(minLength: 4)
                    if !draft.isEmpty {
                        Button {
                            draft = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: max(11, fontSize * 0.95)))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("清空备注")
                    }
                    Button {
                        finishCommit()
                    } label: {
                        Text("完成")
                            .font(.system(size: max(10, fontSize * 0.85), weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange))
                    }
                    .buttonStyle(.plain)
                }

                MindMapNativeTextEditor(
                    text: $draft,
                    placeholder: "直接在此输入备注…",
                    fontSize: fontSize,
                    isBold: false,
                    isSemibold: false,
                    isItalic: false,
                    textColor: textColor,
                    commitsOnReturn: false,
                    initialSeed: nil,
                    maxHeight: max(76, min(124, fontSize * 8.5)),
                    onTypedDelta: { typedCount += $0 },
                    onCommit: { finishCommit() },
                    onCancel: {
                        didFinish = true
                        onCancel()
                    },
                    onSwitchToNote: {
                        finishCommit()
                        onSwitchToTitle()
                    }
                )
                .frame(minWidth: 140, maxWidth: .infinity, minHeight: max(26, fontSize * 1.9), alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isRoot ? Color.white.opacity(0.18) : Color.orange.opacity(isDark ? 0.18 : 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.55), lineWidth: 1)
        )
        .onDisappear {
            if !didFinish {
                didFinish = true
                onCommit(nodeID, draft, typedCount)
            }
        }
    }

    private func finishCommit() {
        guard !didFinish else { return }
        didFinish = true
        onCommit(nodeID, draft, typedCount)
    }
}

// MARK: - Connectors & Trunk Stem Geometry

enum MindMapEdges {
    /// Short trunk stem length exiting parents that have children so fanning branches
    /// never slice across tall parent corners or card badges.
    static let trunkStemLength: CGFloat = 14

    static func anchors(
        parent a: CGRect,
        parentUnderline: Bool,
        parentHasStem: Bool,
        child b: CGRect,
        childUnderline: Bool,
        direction: MindMapLayout.Direction
    ) -> (border: CGPoint, fork: CGPoint, target: CGPoint) {
        let ay = parentUnderline ? a.maxY : a.midY
        let by = childUnderline ? b.maxY : b.midY
        let stem: CGFloat = parentHasStem ? trunkStemLength : 0
        switch direction {
        case .right:
            let border = CGPoint(x: a.maxX, y: ay)
            let fork = CGPoint(x: min(a.maxX + stem, b.minX - 6), y: ay)
            return (border, fork, CGPoint(x: b.minX, y: by))
        case .left:
            let border = CGPoint(x: a.minX, y: ay)
            let fork = CGPoint(x: max(a.minX - stem, b.maxX + 6), y: ay)
            return (border, fork, CGPoint(x: b.maxX, y: by))
        case .down:
            let border = CGPoint(x: a.midX, y: a.maxY)
            let fork = CGPoint(x: a.midX, y: min(a.maxY + stem, b.minY - 6))
            return (border, fork, CGPoint(x: b.midX, y: b.minY))
        case .indent:
            let border = CGPoint(x: a.minX + 14, y: a.maxY)
            return (border, border, CGPoint(x: b.minX, y: b.midY))
        }
    }

    static func controls(_ s: CGPoint, _ e: CGPoint, _ direction: MindMapLayout.Direction) -> (CGPoint, CGPoint) {
        switch direction {
        case .down:
            let dy = (e.y - s.y) * 0.52
            return (CGPoint(x: s.x, y: s.y + dy), CGPoint(x: e.x, y: e.y - dy))
        default:
            let dx = (e.x - s.x) * 0.52
            return (CGPoint(x: s.x + dx, y: s.y), CGPoint(x: e.x - dx, y: e.y))
        }
    }

    static func path(border: CGPoint, fork s: CGPoint, target e: CGPoint, direction: MindMapLayout.Direction, style: MapEdgeStyle) -> Path {
        var p = Path()
        p.move(to: border)
        if border != s {
            p.addLine(to: s)
        }
        if direction == .indent {
            let corner = CGPoint(x: s.x, y: e.y)
            if style == .straight {
                p.addLine(to: corner)
            } else {
                let r = min(7, abs(e.y - s.y), abs(e.x - s.x))
                p.addArc(tangent1End: corner, tangent2End: e, radius: max(r, 0.1))
            }
            p.addLine(to: e)
            return p
        }
        switch style {
        case .curve, .tapered:
            let (c1, c2) = controls(s, e, direction)
            p.addCurve(to: e, control1: c1, control2: c2)
        case .straight:
            p.addLine(to: e)
        case .elbow:
            if direction == .down {
                let midY = s.y + (e.y - s.y) * 0.5
                if abs(e.x - s.x) < 0.5 { p.addLine(to: e); return p }
                let r = min(8, abs(e.x - s.x) / 2, abs(midY - s.y))
                p.addArc(tangent1End: CGPoint(x: s.x, y: midY), tangent2End: CGPoint(x: e.x, y: midY), radius: r)
                p.addArc(tangent1End: CGPoint(x: e.x, y: midY), tangent2End: e, radius: r)
            } else {
                let midX = s.x + (e.x - s.x) * 0.5
                if abs(e.y - s.y) < 0.5 { p.addLine(to: e); return p }
                let r = min(8, abs(e.y - s.y) / 2, abs(midX - s.x))
                p.addArc(tangent1End: CGPoint(x: midX, y: s.y), tangent2End: CGPoint(x: midX, y: e.y), radius: r)
                p.addArc(tangent1End: CGPoint(x: midX, y: e.y), tangent2End: e, radius: r)
            }
            p.addLine(to: e)
        }
        return p
    }

    static func tapered(_ s: CGPoint, _ e: CGPoint, direction: MindMapLayout.Direction, w0: CGFloat, w1: CGFloat) -> Path {
        let (c1, c2) = controls(s, e, direction)
        let n = 16
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        left.reserveCapacity(n + 1)
        right.reserveCapacity(n + 1)
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), u = 1 - t
            let pt = CGPoint(
                x: u * u * u * s.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * e.x,
                y: u * u * u * s.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * e.y
            )
            var d = CGPoint(
                x: 3 * u * u * (c1.x - s.x) + 6 * u * t * (c2.x - c1.x) + 3 * t * t * (e.x - c2.x),
                y: 3 * u * u * (c1.y - s.y) + 6 * u * t * (c2.y - c1.y) + 3 * t * t * (e.y - c2.y)
            )
            let len = max(hypot(d.x, d.y), 0.0001)
            d = CGPoint(x: d.x / len, y: d.y / len)
            let half = (w0 + (w1 - w0) * t) / 2
            left.append(CGPoint(x: pt.x - d.y * half, y: pt.y + d.x * half))
            right.append(CGPoint(x: pt.x + d.y * half, y: pt.y - d.x * half))
        }
        var p = Path()
        p.addLines(left)
        p.addLines(right.reversed())
        p.closeSubpath()
        return p
    }

    static func lineWidth(childDepth: Int) -> CGFloat {
        switch childDepth {
        case 1: 2.4
        case 2: 1.8
        default: 1.4
        }
    }

    static func relationCurve(from a: CGRect, to b: CGRect, curvature: Double) -> (start: CGPoint, control: CGPoint, end: CGPoint, mid: CGPoint) {
        let dx = b.midX - a.midX
        let dy = b.midY - a.midY
        let start: CGPoint
        let end: CGPoint
        if abs(dx) >= abs(dy) * 0.85 {
            start = CGPoint(x: dx >= 0 ? a.maxX : a.minX, y: a.midY)
            end = CGPoint(x: dx >= 0 ? b.minX : b.maxX, y: b.midY)
        } else {
            start = CGPoint(x: a.midX, y: dy >= 0 ? a.maxY : a.minY)
            end = CGPoint(x: b.midX, y: dy >= 0 ? b.minY : b.maxY)
        }
        let vx = end.x - start.x
        let vy = end.y - start.y
        let dist = max(hypot(vx, vy), 1)
        let nx = -vy / dist
        let ny = vx / dist
        let offset = max(36, dist * CGFloat(abs(curvature))) * (curvature >= 0 ? 1 : -1)
        let control = CGPoint(
            x: (start.x + end.x) * 0.5 + nx * offset,
            y: (start.y + end.y) * 0.5 + ny * offset
        )
        let mid = CGPoint(
            x: 0.25 * start.x + 0.5 * control.x + 0.25 * end.x,
            y: 0.25 * start.y + 0.5 * control.y + 0.25 * end.y
        )
        return (start, control, end, mid)
    }
}

// MARK: - High-Performance GPU Canvas + Viewport-Culled Active Overlays

/// Renders the entire mind map inside a single hardware-accelerated `Canvas` with
/// viewport culling (so 2,000–5,000+ nodes never freeze SwiftUI!) and mounts live
/// SwiftUI overlays only for the active/selected node and visible context targets.
struct MindMapCanvas: View {
    let tree: OutlineTree
    let root: RowID?
    let rootTitle: String
    var structure: MapStructure = .right
    var theme: MapTheme = .ocean
    var edgeStyle: MapEdgeStyle = .curve
    var uniformWidth = false
    var compact = false
    var relations: [MindMapRelation] = []
    var groups: [MindMapGroup] = []
    var liveWidths: [RowID: CGFloat] = [:]
    var mastery: [RowID: MasteryLevel] = [:]
    var heatmap = false
    var showGrid = false
    var selected: RowID?
    var highlight: Set<RowID> = []
    var isSearchActive = false
    var searchMatches: Set<RowID> = []
    var activeSearchMatch: RowID? = nil
    var isRecallMode = false
    var revealedRecallNodes: Set<RowID> = []
    var editing: RowID?
    var noteEditing: RowID?
    var initialEditSeed: String? = nil
    var precomputedLayout: MindMapLayout.Result? = nil
    /// Unscaled visible canvas rect for viewport culling (`nil` = draw everything, e.g. PNG export).
    var visibleCanvasRect: CGRect? = nil
    var drawsBackground = true
    var zoomScale: CGFloat = 1
    var showQuickAddButtons = false
    var onSpatialTap: ((CGPoint) -> Void)? = nil
    var onSelectNode: (RowID?) -> Void = { _ in }
    var onToggleCollapse: (RowID) -> Void = { _ in }
    var onQuickAddChild: ((RowID) -> Void)? = nil
    var onQuickAddSibling: ((RowID) -> Void)? = nil
    var onCommitEdit: (RowID, String, Int) -> Void = { _, _, _ in }
    var onCancelEdit: () -> Void = {}
    var onCommitNoteEdit: (RowID, String, Int) -> Void = { _, _, _ in }
    var onCancelNoteEdit: () -> Void = {}
    var onSwitchToNoteEdit: (RowID) -> Void = { _ in }
    var onSwitchToTitleEdit: (RowID) -> Void = { _ in }
    var onLiveResizeWidth: ((RowID, CGFloat?) -> Void)? = nil
    var onCommitResizeWidth: ((RowID, Int?) -> Void)? = nil
    var onSelectRelation: ((MindMapRelation) -> Void)? = nil
    var onSelectGroup: ((MindMapGroup) -> Void)? = nil
    var onDrop: ((RowID, RowID?) -> Void)?
    var contextMenu: ((RowID) -> AnyView)?

    static let margin: CGFloat = 84
    /// Sky-blue accent used for marquee box selection and quick `+` handles (`image3.png` & `image4.png`).
    static let selectionSkyBlue = Color(hex: 0x2AA8F2)
    static let quickPlusBlue = Color(hex: 0x389BFF)
    /// Maximum scaled tile dimension (`2048 pt` = `6144 px` on `@3x` iOS, strictly well under
    /// Metal / CoreAnimation's `16,384 px` texture hardware limit so 2,000–5,000+ expanded
    /// nodes NEVER clip, fracture, or drop backing textures).
    private static let tilePixelSpan: CGFloat = 2048

    private struct CanvasTileSpec: Hashable, Identifiable {
        var col: Int
        var row: Int
        var rect: CGRect
        var id: String { "\(col)_\(row)" }
    }

    private var palette: MapPalette { theme.palette }

    static func nodeLabel(_ id: RowID, in tree: OutlineTree) -> String {
        guard let n = tree[id] else { return "" }
        let stripped = MathAndMediaFormatter.stripImageMarkdown(ClozeRenderer.plainText(n.content))
        let formatted = MathAndMediaFormatter.formatInlineMath(stripped)
        if formatted.isEmpty {
            return MathAndMediaFormatter.extractImageFilenames(n.content).isEmpty ? " " : "📷 图片"
        }
        return formatted
    }

    @MainActor
    static func computeLayout(
        tree: OutlineTree,
        root: RowID?,
        rootTitle: String,
        structure: MapStructure,
        theme: MapTheme = .ocean,
        uniformWidth: Bool = false,
        compact: Bool = false,
        liveWidths: [RowID: CGFloat] = [:],
        noteEditing: RowID? = nil
    ) -> MindMapLayout.Result {
        let measurer = MindMapMeasurer.shared
        let useFastEstimate = tree.nodes.count > 420
        // Precompute visible depths in a single O(N) walk instead of O(N * D) ancestor walks.
        var depthByID: [RowID: Int] = [:]
        depthByID.reserveCapacity(min(tree.nodes.count, 8192))
        func recordDepths(parent: RowID?, depth: Int) {
            if let parent {
                depthByID[parent] = depth
                if depth > 0 && tree[parent]?.isCollapsed == true { return }
            }
            for kid in tree.children(of: parent) {
                recordDepths(parent: kid, depth: depth + 1)
            }
        }
        recordDepths(parent: root, depth: 0)

        let rootNode = root.flatMap { tree[$0] }
        let rootStyle = MapNodeStyle(
            depth: 0,
            node: rootNode,
            structure: structure,
            theme: theme,
            compact: compact,
            numberPrefix: nil,
            overrideWidth: root.flatMap { liveWidths[$0] },
            isEditingNote: root != nil && root == noteEditing
        )
        return MindMapLayout.layout(
            tree: tree,
            root: root,
            rootSize: measurer.size(rootTitle, style: rootStyle),
            config: MindMapLayout.Config(
                horizontalGap: structure == .tree ? 44 : 62,
                verticalGap: structure.usesUnderlineTopics ? 15 : 18,
                structure: structure,
                treeIndent: 36,
                uniformSiblingWidth: uniformWidth,
                compact: compact
            )
        ) { id in
            let depth = depthByID[id] ?? 1
            let node = tree[id]
            let style = MapNodeStyle(
                depth: depth,
                node: node,
                structure: structure,
                theme: theme,
                compact: compact,
                numberPrefix: depth == 0 ? nil : tree.numberPrefix(for: id),
                overrideWidth: liveWidths[id],
                isEditingNote: id == noteEditing
            )
            let plain = nodeLabel(id, in: tree)
            if let node {
                return measurer.sizeForNode(node, plainLabel: plain, style: style, fastEstimate: useFastEstimate)
            }
            return measurer.size(plain, style: style)
        }
    }

    func style(for key: RowID?, depth: Int) -> MapNodeStyle {
        MapNodeStyle(
            depth: depth,
            node: key.flatMap { tree[$0] },
            structure: structure,
            theme: theme,
            compact: compact,
            numberPrefix: (depth == 0 || key == nil) ? nil : key.flatMap { tree.numberPrefix(for: $0) },
            overrideWidth: key.flatMap { liveWidths[$0] },
            isEditingNote: key != nil && key == noteEditing
        )
    }

    var layout: MindMapLayout.Result {
        if let precomputedLayout { return precomputedLayout }
        return Self.computeLayout(
            tree: tree,
            root: root,
            rootTitle: rootTitle,
            structure: structure,
            theme: theme,
            uniformWidth: uniformWidth,
            compact: compact,
            liveWidths: liveWidths,
            noteEditing: noteEditing
        )
    }

    func label(_ id: RowID) -> String {
        Self.nodeLabel(id, in: tree)
    }

    static func collapsePillCenter(for frame: MindMapLayout.Frame, isUnderline: Bool, margin m: CGFloat) -> CGPoint {
        let r = frame.rect.offsetBy(dx: m, dy: m)
        let anchorY = isUnderline ? r.maxY : r.midY
        switch frame.direction {
        case .right: return CGPoint(x: r.maxX + 11, y: anchorY)
        case .left: return CGPoint(x: r.minX - 11, y: anchorY)
        case .down: return CGPoint(x: r.midX, y: r.maxY + 11)
        case .indent: return CGPoint(x: r.minX - 12, y: r.midY)
        }
    }

    static func quickAddChildCenter(
        for id: RowID,
        frame: MindMapLayout.Frame,
        tree: OutlineTree,
        structure: MapStructure,
        isUnderline: Bool,
        margin m: CGFloat
    ) -> CGPoint {
        let r = frame.rect.offsetBy(dx: m, dy: m)
        let hasCollapse = frame.depth > 0 && tree.hasChildren(id)
        if frame.depth == 0 {
            switch structure {
            case .left: return CGPoint(x: r.minX - 16, y: r.midY)
            case .down: return CGPoint(x: r.midX, y: r.maxY + 16)
            case .balanced, .right, .tree: return CGPoint(x: r.maxX + 16, y: r.midY)
            }
        }
        let anchorY = isUnderline ? r.maxY : r.midY
        switch frame.direction {
        case .left:
            return CGPoint(x: r.minX - (hasCollapse ? 31 : 15), y: anchorY)
        case .down:
            return CGPoint(x: r.midX, y: r.maxY + (hasCollapse ? 31 : 15))
        case .right, .indent:
            return CGPoint(x: r.maxX + (hasCollapse ? 31 : 15), y: anchorY)
        }
    }

    static func quickAddSiblingCenter(
        frame: MindMapLayout.Frame,
        margin m: CGFloat
    ) -> CGPoint? {
        guard frame.depth > 0 else { return nil }
        let r = frame.rect.offsetBy(dx: m, dy: m)
        if frame.direction == .down {
            return CGPoint(x: r.maxX + 15, y: r.midY)
        }
        return CGPoint(x: r.midX, y: r.maxY + 15)
    }

    private func groupIsLeftBranch(_ group: MindMapGroup, result: MindMapLayout.Result) -> Bool {
        let frames = group.nodeIDs.compactMap { result.frames[$0] }
        guard !frames.isEmpty else { return false }
        return frames.allSatisfy { $0.direction == .left }
    }

    private func groupBoundingRect(_ group: MindMapGroup, result: MindMapLayout.Result, margin m: CGFloat) -> CGRect? {
        var ids = Set<RowID>()
        for nid in group.nodeIDs {
            if group.includeSubtrees {
                ids.formUnion(tree.subtree(of: nid))
            } else {
                ids.insert(nid)
            }
        }
        var unionRect: CGRect?
        for nid in ids {
            guard let frame = result.frames[nid] else { continue }
            let r = frame.rect.offsetBy(dx: m, dy: m)
            unionRect = unionRect.map { $0.union(r) } ?? r
        }
        guard var box = unionRect else { return nil }
        let topExtra: CGFloat = (group.kind == .summary || group.title.isEmpty) ? 8 : 20
        box = CGRect(
            x: box.minX - 12,
            y: box.minY - topExtra,
            width: box.width + 24,
            height: box.height + topExtra + 8
        )
        return box
    }

    private func computeVisibleTiles(scaledSize: CGSize, scale s: CGFloat, cullRect: CGRect?) -> [CanvasTileSpec] {
        let totalW = max(scaledSize.width, 1)
        let totalH = max(scaledSize.height, 1)
        let span = Self.tilePixelSpan
        let maxCol = max(0, Int(ceil(totalW / span)) - 1)
        let maxRow = max(0, Int(ceil(totalH / span)) - 1)

        let minCol: Int
        let endCol: Int
        let minRow: Int
        let endRow: Int

        if let cullRect {
            let scaledWindow = CGRect(
                x: cullRect.minX * s,
                y: cullRect.minY * s,
                width: cullRect.width * s,
                height: cullRect.height * s
            )
            minCol = min(maxCol, max(0, Int(floor(scaledWindow.minX / span))))
            endCol = min(maxCol, max(minCol, Int(floor(max(scaledWindow.minX, scaledWindow.maxX - 0.01) / span))))
            minRow = min(maxRow, max(0, Int(floor(scaledWindow.minY / span))))
            endRow = min(maxRow, max(minRow, Int(floor(max(scaledWindow.minY, scaledWindow.maxY - 0.01) / span))))
        } else {
            minCol = 0
            endCol = maxCol
            minRow = 0
            endRow = maxRow
        }

        var tiles: [CanvasTileSpec] = []
        tiles.reserveCapacity((endCol - minCol + 1) * (endRow - minRow + 1))
        for r in minRow...endRow {
            for c in minCol...endCol {
                let x = CGFloat(c) * span
                let y = CGFloat(r) * span
                let w = min(span, totalW - x)
                let h = min(span, totalH - y)
                if w > 0.5 && h > 0.5 {
                    tiles.append(CanvasTileSpec(col: c, row: r, rect: CGRect(x: x, y: y, width: w, height: h)))
                }
            }
        }
        return tiles
    }

    var body: some View {
        let result = layout
        let m = Self.margin
        let s = max(zoomScale, 0.04)
        let naturalSize = CGSize(width: result.bounds.width + m * 2, height: result.bounds.height + m * 2)
        let scaledSize = CGSize(width: naturalSize.width * s, height: naturalSize.height * s)
        // Mount 100% of tiles with zero culling whenever the entire scaled canvas fits in <= 16 tiles
        // (up to 8,192 x 8,192 scaled pt — covering all medium maps AND zoomed-out overviews of 5,000-node maps!),
        // eliminating any possibility of stale scroll-offset clipping!
        let totalTileCount = max(1, Int(ceil(max(scaledSize.width, 1) / Self.tilePixelSpan)))
            * max(1, Int(ceil(max(scaledSize.height, 1) / Self.tilePixelSpan)))
        let safetyPad = max(960, 960 / s)
        let cullRect: CGRect? = totalTileCount <= 16 ? nil : visibleCanvasRect?.insetBy(dx: -safetyPad, dy: -safetyPad)
        let tiles = computeVisibleTiles(scaledSize: scaledSize, scale: s, cullRect: cullRect)

        ZStack(alignment: .topLeading) {
            // 0. Zero-VRAM full-extent hit surface for scrolling and O(1) spatial tap hit-testing
            Color.clear
                .frame(width: scaledSize.width, height: scaledSize.height)
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(count: 1)
                        .onEnded { value in
                            let unscaled = CGPoint(x: value.location.x / s, y: value.location.y / s)
                            if let onSpatialTap {
                                onSpatialTap(unscaled)
                            }
                        }
                )

            // 1. Virtualized 2048x2048pt GPU Canvas Tiles — eliminates Metal's 16,384px texture cutoff
            //    so 2,000–5,000+ fully expanded nodes render 100% crisp from top to bottom at 120fps!
            ForEach(tiles) { tile in
                let tileUnscaled = CGRect(
                    x: tile.rect.minX / s,
                    y: tile.rect.minY / s,
                    width: tile.rect.width / s,
                    height: tile.rect.height / s
                )
                let tileCull = tileUnscaled.insetBy(dx: -220, dy: -220)
                Canvas { ctx, _ in
                    ctx.translateBy(x: -tile.rect.minX, y: -tile.rect.minY)
                    ctx.scaleBy(x: s, y: s)
                    if showGrid {
                        drawDotGrid(ctx, size: naturalSize, cullRect: tileCull)
                    }
                    drawGroups(ctx, result: result, margin: m, cullRect: tileCull)
                    drawEdges(ctx, result: result, margin: m, cullRect: tileCull)
                    drawNodes(ctx, result: result, margin: m, cullRect: tileCull)
                    drawCollapsePills(ctx, result: result, margin: m, cullRect: tileCull)
                    drawRelations(ctx, result: result, margin: m, cullRect: tileCull)
                }
                .frame(width: tile.rect.width, height: tile.rect.height)
                .position(x: tile.rect.midX, y: tile.rect.midY)
                .allowsHitTesting(false)
            }

            // 2. Scroll anchors for programmatic ScrollViewReader centering
            Color.clear
                .frame(width: 1, height: 1)
                .position(
                    x: ((result.frames[root]?.rect.midX ?? naturalSize.width / 2) + m) * s,
                    y: ((result.frames[root]?.rect.midY ?? naturalSize.height / 2) + m) * s
                )
                .id("root")
                .allowsHitTesting(false)

            if let sel = selected, let selFrame = result.frames[sel] {
                Color.clear
                    .frame(width: 1, height: 1)
                    .position(x: (selFrame.rect.midX + m) * s, y: (selFrame.rect.midY + m) * s)
                    .id("n\(sel)")
                    .allowsHitTesting(false)
            }

            // 3. Lightweight viewport-culled context-menu hit targets (at most 80 empty rects on screen!)
            if let contextMenu {
                let visibleTargets = visibleContextNodeIDs(result: result, margin: m, cullRect: cullRect ?? visibleCanvasRect?.insetBy(dx: -400, dy: -400))
                ForEach(visibleTargets, id: \.self) { id in
                    if id != selected, let frame = result.frames[id] {
                        let r = frame.rect.offsetBy(dx: m, dy: m)
                        Color.clear
                            .frame(width: (r.width + 8) * s, height: (r.height + 8) * s)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let onSpatialTap {
                                    onSpatialTap(CGPoint(x: r.midX, y: r.midY))
                                } else {
                                    onSelectNode(id)
                                }
                            }
                            .contextMenu { contextMenu(id) }
                            .modifier(NodeDropTargetOnly(id: id, scale: s, tint: palette.rootFill, onDrop: onDrop))
                            .position(x: r.midX * s, y: r.midY * s)
                    }
                }
            }

            // 4. Active Selected / Inline-Editing Node Overlay (ONLY 1 live SwiftUI subtree!)
            if let activeID = editing ?? noteEditing ?? selected,
               let frame = result.frames[activeID] {
                activeNodeOverlay(id: activeID, frame: frame, margin: m, scale: s)
            }

            // 4b. Quick `+` circular handles for adding Child & Sibling directly on the selected node (`image4.png`)
            if showQuickAddButtons,
               editing == nil,
               noteEditing == nil,
               !isRecallMode,
               highlight.count <= 1,
               let selID = selected,
               let selFrame = result.frames[selID] {
                let under = isUnderline(selFrame, key: selID)
                let childCenter = Self.quickAddChildCenter(
                    for: selID,
                    frame: selFrame,
                    tree: tree,
                    structure: structure,
                    isUnderline: under,
                    margin: m
                )
                quickPlusCircleButton(help: "添加子主题 (Tab)") {
                    onQuickAddChild?(selID)
                }
                .position(x: childCenter.x * s, y: childCenter.y * s)

                if let sibCenter = Self.quickAddSiblingCenter(frame: selFrame, margin: m) {
                    quickPlusCircleButton(help: "添加同级主题 (Return)") {
                        onQuickAddSibling?(selID)
                    }
                    .position(x: sibCenter.x * s, y: sibCenter.y * s)
                }
            }

            // 5. Group title badges (clickable to edit / delete boundary or summary brace)
            ForEach(groups) { group in
                if let box = groupBoundingRect(group, result: result, margin: m),
                   (cullRect == nil || box.insetBy(dx: -120, dy: -60).intersects(cullRect!)) {
                    groupBadgeView(group: group, box: box, isLeft: groupIsLeftBranch(group, result: result), scale: s)
                }
            }

            // 6. Relationship arrow midpoint label pills (clickable to edit / delete arrow)
            ForEach(relations) { rel in
                if let a = result.frames[rel.fromNodeID], let b = result.frames[rel.toNodeID] {
                    let curve = MindMapEdges.relationCurve(
                        from: a.rect.offsetBy(dx: m, dy: m),
                        to: b.rect.offsetBy(dx: m, dy: m),
                        curvature: rel.curvature
                    )
                    if cullRect == nil || cullRect!.insetBy(dx: -80, dy: -80).contains(curve.mid) {
                        relationPillView(rel: rel, at: CGPoint(x: curve.mid.x * s, y: curve.mid.y * s))
                    }
                }
            }
        }
        .frame(width: scaledSize.width, height: scaledSize.height, alignment: .topLeading)
        .background { if drawsBackground { palette.canvas } }
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }

    private func quickPlusCircleButton(help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Self.quickPlusBlue)
                    .frame(width: 21, height: 21)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                    .shadow(color: Self.quickPlusBlue.opacity(0.32), radius: 3, y: 1.5)
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func visibleContextNodeIDs(result: MindMapLayout.Result, margin m: CGFloat, cullRect: CGRect?) -> [RowID] {
        var ids: [RowID] = []
        ids.reserveCapacity(64)
        for key in result.order {
            guard let id = key, let frame = result.frames[key] else { continue }
            if let cullRect, !frame.rect.offsetBy(dx: m, dy: m).intersects(cullRect) { continue }
            ids.append(id)
            if ids.count > 85 {
                // Zoomed out overview of a massive map: pure Canvas + SpatialTapGesture handles taps in O(1)!
                return []
            }
        }
        return ids
    }

    // MARK: Active Selected Node Live Overlay (Unwarped Native IME Title & Note Editors / Width Handle / Context Menu)

    @ViewBuilder
    private func activeNodeOverlay(id: RowID, frame: MindMapLayout.Frame, margin m: CGFloat, scale s: CGFloat) -> some View {
        let node = tree[id]
        let style = self.style(for: id, depth: frame.depth)
        let isRoot = frame.depth == 0
        let r = frame.rect.offsetBy(dx: m, dy: m)
        let isEditingTitle = editing == id
        let isEditingNote = noteEditing == id

        if isEditingTitle || isEditingNote {
            // Unwarped native IME surface rendered directly at scaled screen pixels (NO `.scaleEffect` or `.draggable`),
            // with strict `.fixedSize(horizontal: false, vertical: true)` so inline notes NEVER stretch vertically!
            let branch = palette.branchColor(frame.branchIndex)
            let cr = min(style.cornerRadius, 18) * s
            let shape = RoundedRectangle(cornerRadius: cr, style: .continuous)
            let cardWidth = max(r.width * s, isEditingNote ? 228 : 156)
            let isCandyPrimary = style.fullCapsule && !isRoot
            let effectiveEditTextColor: Color = isRoot ? palette.rootText : (isCandyPrimary ? Color(hex: 0x111317) : palette.text)

            VStack(alignment: .leading, spacing: 5 * s) {
                if isEditingTitle {
                    InlineNodeEditorView(
                        nodeID: id,
                        initialText: node?.content ?? "",
                        initialSeed: initialEditSeed,
                        fontSize: style.fontSize * s,
                        isBold: style.isBold,
                        isSemibold: style.isSemibold,
                        isItalic: style.textStyle.contains(.italic),
                        textColor: effectiveEditTextColor,
                        onCommit: onCommitEdit,
                        onCancel: onCancelEdit,
                        onSwitchToNote: { onSwitchToNoteEdit(id) }
                    )
                } else {
                    Text(label(id))
                        .font(.system(
                            size: style.fontSize * s,
                            weight: style.isBold ? .bold : (style.isSemibold ? .semibold : .regular),
                            design: .rounded
                        ))
                        .foregroundStyle(node?.textColor?.color ?? effectiveEditTextColor)
                        .lineLimit(3)
                }

                if isEditingNote {
                    InlineNoteEditorView(
                        nodeID: id,
                        initialNote: node?.note ?? "",
                        fontSize: MapNodeStyle.noteFontSize * s,
                        isRoot: isRoot,
                        isDark: palette.isDark,
                        textColor: isRoot ? palette.rootText : palette.text,
                        onCommit: onCommitNoteEdit,
                        onCancel: onCancelNoteEdit,
                        onSwitchToTitle: { onSwitchToTitleEdit(id) }
                    )
                }
            }
            .padding(.horizontal, style.padding.width * s)
            .padding(.vertical, style.padding.height * s)
            .frame(width: cardWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                if isRoot {
                    shape.fill(palette.rootFill)
                } else if isCandyPrimary {
                    shape.fill(branch)
                } else if style.depth == 1 {
                    shape.fill(palette.canvas)
                        .overlay(shape.fill(branch.opacity(palette.topicFillOpacity)))
                        .overlay(shape.strokeBorder(branch.opacity(0.85), lineWidth: 1.2))
                } else {
                    shape.fill(palette.boxFill)
                        .overlay(shape.strokeBorder(branch.opacity(0.55), lineWidth: 1))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cr + 3, style: .continuous)
                    .strokeBorder(Self.selectionSkyBlue, lineWidth: 2.2)
                    .padding(-3)
            }
            .shadow(color: .black.opacity(palette.isDark ? 0.34 : 0.14), radius: 10, y: 4)
            .position(x: (r.minX * s) + cardWidth * 0.5, y: r.midY * s)
        } else {
            let ringRadius = style.fullCapsule ? min(r.height * 0.5 + 3, 40) : (style.cornerRadius + 3)
            Color.clear
                .frame(width: r.width, height: r.height)
                .overlay {
                    RoundedRectangle(cornerRadius: ringRadius, style: .continuous)
                        .strokeBorder(Self.selectionSkyBlue, lineWidth: 2.2)
                        .padding(-3)
                }
                .overlay(alignment: .trailing) {
                    if onCommitResizeWidth != nil {
                        NodeWidthResizeHandle(
                            nodeID: id,
                            currentWidth: r.width,
                            hasCustomWidth: node?.customWidth != nil,
                            zoomScale: s,
                            tint: Self.selectionSkyBlue,
                            onLiveWidth: { onLiveResizeWidth?(id, $0) },
                            onCommitWidth: { onCommitResizeWidth?(id, $0) }
                        )
                        .offset(x: 7)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onSpatialTap?(CGPoint(x: r.midX, y: r.midY))
                }
                .contextMenu {
                    if let menu = contextMenu { menu(id) }
                }
                .modifier(NodeDragDrop(id: id, label: label(id), tint: Self.selectionSkyBlue, onDrop: onDrop))
                .scaleEffect(s, anchor: .center)
                .position(x: r.midX * s, y: r.midY * s)
        }
    }

    // MARK: GPU Canvas Drawing Passes

    private func drawDotGrid(_ ctx: GraphicsContext, size: CGSize, cullRect: CGRect?) {
        let area = cullRect ?? CGRect(origin: .zero, size: size)
        let step: CGFloat = 24
        let startX = max(step / 2, floor(area.minX / step) * step + step / 2)
        let endX = min(size.width, area.maxX)
        let startY = max(step / 2, floor(area.minY / step) * step + step / 2)
        let endY = min(size.height, area.maxY)
        var dots = Path()
        var y = startY
        while y < endY {
            var x = startX
            while x < endX {
                dots.addRect(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                x += step
            }
            y += step
        }
        ctx.fill(dots, with: .color(palette.dotGrid.opacity(0.68)))
    }

    private func drawGroups(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat, cullRect: CGRect?) {
        for group in groups {
            guard let box = groupBoundingRect(group, result: result, margin: m) else { continue }
            if let cullRect, !box.insetBy(dx: -40, dy: -20).intersects(cullRect) { continue }
            let c = group.color.color

            if group.kind == .summary {
                let isLeft = groupIsLeftBranch(group, result: result)
                let topY = box.minY + 4
                let bottomY = box.maxY - 4
                let midY = (topY + bottomY) * 0.5
                let span = max(bottomY - topY, 16)
                let r = min(10, span * 0.22)
                let x0: CGFloat = isLeft ? (box.minX + 4) : (box.maxX - 4)
                let x1: CGFloat = isLeft ? (box.minX - 5) : (box.maxX + 5)
                let x2: CGFloat = isLeft ? (box.minX - 13) : (box.maxX + 13)

                var brace = Path()
                brace.move(to: CGPoint(x: x0, y: topY))
                brace.addQuadCurve(to: CGPoint(x: x1, y: topY + r), control: CGPoint(x: x1, y: topY))
                brace.addLine(to: CGPoint(x: x1, y: midY - r))
                brace.addQuadCurve(to: CGPoint(x: x2, y: midY), control: CGPoint(x: x1, y: midY))
                brace.addQuadCurve(to: CGPoint(x: x1, y: midY + r), control: CGPoint(x: x1, y: midY))
                brace.addLine(to: CGPoint(x: x1, y: bottomY - r))
                brace.addQuadCurve(to: CGPoint(x: x0, y: bottomY), control: CGPoint(x: x1, y: bottomY))

                ctx.stroke(
                    brace,
                    with: .color(c.opacity(0.92)),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                )
            } else {
                let shape = Path(roundedRect: box, cornerRadius: 14)
                ctx.fill(shape, with: .color(c.opacity(palette.isDark ? 0.13 : 0.07)))
                ctx.stroke(
                    shape,
                    with: .color(c.opacity(0.75)),
                    style: StrokeStyle(lineWidth: 1.7, lineCap: .round, dash: [7, 5])
                )
            }
        }
    }

    private func isUnderline(_ frame: MindMapLayout.Frame, key: RowID?) -> Bool {
        let eligibleDepth = (frame.depth >= 2 && structure.usesUnderlineTopics)
            || (theme.isUnderlineTemplate && frame.depth == 1 && structure.usesUnderlineTopics)
        guard eligibleDepth else { return false }
        if let key, key == noteEditing { return false }
        if let key, let n = tree[key] {
            if n.hasNote { return false }
            if !MathAndMediaFormatter.extractImageFilenames(n.content).isEmpty { return false }
        }
        return true
    }

    private struct ParentDirectionKey: Hashable {
        var parent: MindMapLayout.Key
        var direction: MindMapLayout.Direction
    }

    private func drawEdges(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat, cullRect: CGRect?) {
        var grouped: [ParentDirectionKey: [MindMapLayout.Edge]] = [:]
        var orderedKeys: [ParentDirectionKey] = []
        grouped.reserveCapacity(min(result.edges.count, 512))
        for edge in result.edges {
            guard let b = result.frames[edge.to] else { continue }
            let k = ParentDirectionKey(parent: edge.from, direction: b.direction)
            if grouped[k] == nil {
                orderedKeys.append(k)
                grouped[k] = [edge]
            } else {
                grouped[k]!.append(edge)
            }
        }

        let isBlackTrunkTemplate = theme.isUnderlineTemplate || theme.isCapsuleTemplate

        for groupKey in orderedKeys {
            guard let edges = grouped[groupKey],
                  let firstEdge = edges.first,
                  let a = result.frames[firstEdge.from] else { continue }
            let ra = a.rect.offsetBy(dx: m, dy: m)
            let parentUnder = isUnderline(a, key: firstEdge.from)
            let dir = groupKey.direction

            let isHorizontalFan = (dir == .right || dir == .left)
            var minTargetY = CGFloat.greatestFiniteMagnitude
            var maxTargetY = -CGFloat.greatestFiniteMagnitude
            var minChildNearX = CGFloat.greatestFiniteMagnitude
            var maxChildNearX = -CGFloat.greatestFiniteMagnitude
            if isHorizontalFan && edges.count >= 4 {
                for e in edges {
                    guard let bf = result.frames[e.to] else { continue }
                    let rb = bf.rect.offsetBy(dx: m, dy: m)
                    let ty = isUnderline(bf, key: e.to) ? rb.maxY : rb.midY
                    minTargetY = min(minTargetY, ty)
                    maxTargetY = max(maxTargetY, ty)
                    minChildNearX = min(minChildNearX, rb.minX)
                    maxChildNearX = max(maxChildNearX, rb.maxX)
                }
            }
            let useSharedSpine = isHorizontalFan && edges.count >= 4 && (edges.count >= 7 || (maxTargetY - minTargetY) > 360)

            if useSharedSpine {
                let parentY = parentUnder ? ra.maxY : ra.midY
                let busX: CGFloat
                let parentExitX: CGFloat
                if dir == .right {
                    parentExitX = ra.maxX
                    busX = min(ra.maxX + 22, max(ra.maxX + 8, minChildNearX - 18))
                } else {
                    parentExitX = ra.minX
                    busX = max(ra.minX - 22, min(ra.minX - 8, maxChildNearX + 18))
                }
                let spineTop = min(minTargetY, parentY)
                let spineBottom = max(maxTargetY, parentY)
                let spineBounds = CGRect(
                    x: min(parentExitX, busX) - 40,
                    y: spineTop - 20,
                    width: abs(busX - parentExitX) + 120,
                    height: (spineBottom - spineTop) + 40
                )
                let firstB = edges.first.flatMap { result.frames[$0.to] }
                let firstDepth = firstB?.depth ?? (a.depth + 1)
                let spineColor = (isBlackTrunkTemplate && firstDepth == 1) ? palette.rootFill : palette.branchColor(firstB?.branchIndex)
                let spineWidth = MindMapEdges.lineWidth(childDepth: firstDepth)

                if cullRect == nil || spineBounds.intersects(cullRect!) {
                    var trunk = Path()
                    trunk.move(to: CGPoint(x: parentExitX, y: parentY))
                    trunk.addLine(to: CGPoint(x: busX, y: parentY))
                    let drawTop = cullRect.map { max(spineTop, $0.minY - 40) } ?? spineTop
                    let drawBot = cullRect.map { min(spineBottom, $0.maxY + 40) } ?? spineBottom
                    if drawBot >= drawTop {
                        trunk.move(to: CGPoint(x: busX, y: drawTop))
                        trunk.addLine(to: CGPoint(x: busX, y: drawBot))
                    }
                    ctx.stroke(
                        trunk,
                        with: .color(spineColor.opacity(0.90)),
                        style: StrokeStyle(lineWidth: spineWidth, lineCap: .round, lineJoin: .round)
                    )
                }

                for edge in edges {
                    guard let b = result.frames[edge.to] else { continue }
                    let rb = b.rect.offsetBy(dx: m, dy: m)
                    let childUnder = isUnderline(b, key: edge.to)
                    let isThickPrimaryUnder = theme.isUnderlineTemplate && b.depth == 1 && childUnder
                    let ty = childUnder ? rb.maxY : rb.midY
                    let tx = dir == .right ? rb.minX : rb.maxX
                    let branchBox = CGRect(
                        x: min(busX, rb.minX) - 8,
                        y: min(ty, rb.minY) - 8,
                        width: max(rb.maxX, busX) - min(busX, rb.minX) + 16,
                        height: rb.height + 16
                    )
                    if let cullRect, !branchBox.intersects(cullRect) { continue }

                    let emphasised = edge.to.map { highlight.contains($0) } ?? false
                    let branchTint = palette.branchColor(b.branchIndex)
                    var connectorColor = (isBlackTrunkTemplate && b.depth == 1) ? palette.rootFill : branchTint
                    if heatmap, let id = edge.to, let level = mastery[id], level != .noCards { connectorColor = level.color }
                    if emphasised { connectorColor = Self.selectionSkyBlue }
                    let width = MindMapEdges.lineWidth(childDepth: b.depth) + (emphasised ? 0.6 : 0)

                    var branchPath = Path()
                    branchPath.move(to: CGPoint(x: busX, y: ty))
                    branchPath.addLine(to: CGPoint(x: tx, y: ty))
                    if childUnder && !isThickPrimaryUnder {
                        branchPath.addLine(to: CGPoint(x: dir == .right ? rb.maxX : rb.minX, y: rb.maxY))
                    }
                    ctx.stroke(
                        branchPath,
                        with: .color(connectorColor.opacity(0.90)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                    if isThickPrimaryUnder {
                        var thickBar = Path()
                        thickBar.move(to: CGPoint(x: rb.minX, y: rb.maxY))
                        thickBar.addLine(to: CGPoint(x: rb.maxX, y: rb.maxY))
                        ctx.stroke(thickBar, with: .color(branchTint), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    }
                }
                continue
            }

            // Standard organic curves / elbows for compact branches
            for edge in edges {
                guard let b = result.frames[edge.to] else { continue }
                let rb = b.rect.offsetBy(dx: m, dy: m)
                if let cullRect, !ra.union(rb).intersects(cullRect) { continue }

                let parentHasStem = a.depth > 0 && b.direction != .indent
                let childUnder = isUnderline(b, key: edge.to)
                let isThickPrimaryUnder = theme.isUnderlineTemplate && b.depth == 1 && childUnder
                let (border, fork, target) = MindMapEdges.anchors(
                    parent: ra,
                    parentUnderline: parentUnder,
                    parentHasStem: parentHasStem,
                    child: rb,
                    childUnderline: childUnder,
                    direction: b.direction
                )
                let emphasised = edge.to.map { highlight.contains($0) } ?? false
                let branchTint = palette.branchColor(b.branchIndex)
                var connectorColor = (isBlackTrunkTemplate && b.depth == 1) ? palette.rootFill : branchTint
                var underlineColor = branchTint
                if heatmap, let id = edge.to, let level = mastery[id], level != .noCards {
                    connectorColor = level.color
                    underlineColor = level.color
                }
                if emphasised {
                    connectorColor = Self.selectionSkyBlue
                }
                let width = MindMapEdges.lineWidth(childDepth: b.depth) + (emphasised ? 0.6 : 0)

                if edgeStyle == .tapered, b.direction != .indent {
                    if border != fork {
                        var stemPath = Path()
                        stemPath.move(to: border)
                        stemPath.addLine(to: fork)
                        ctx.stroke(stemPath, with: .color(connectorColor.opacity(0.9)), style: StrokeStyle(lineWidth: width * 1.3, lineCap: .round))
                    }
                    let w0 = MindMapEdges.lineWidth(childDepth: max(b.depth - 1, 1)) * 2.0
                    let path = MindMapEdges.tapered(fork, target, direction: b.direction, w0: w0, w1: width * 0.75)
                    ctx.fill(path, with: .color(connectorColor.opacity(0.9)))
                } else {
                    let path = MindMapEdges.path(border: border, fork: fork, target: target, direction: b.direction, style: edgeStyle)
                    ctx.stroke(
                        path,
                        with: .color(connectorColor.opacity(0.90)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                }

                if childUnder {
                    var line = Path()
                    line.move(to: CGPoint(x: rb.minX, y: rb.maxY))
                    line.addLine(to: CGPoint(x: rb.maxX, y: rb.maxY))
                    ctx.stroke(
                        line,
                        with: .color(underlineColor.opacity(isThickPrimaryUnder ? 1.0 : 0.90)),
                        style: StrokeStyle(lineWidth: isThickPrimaryUnder ? 4.5 : width, lineCap: .round)
                    )
                }
            }
        }
    }

    private func drawNodes(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat, cullRect: CGRect?) {
        for key in result.order {
            guard let frame = result.frames[key] else { continue }
            let r = frame.rect.offsetBy(dx: m, dy: m)
            if let cullRect, !r.intersects(cullRect) { continue }
            // Skip static draw when the active inline editor overlay is rendering its live TextField surface
            if let id = key, (editing == id || noteEditing == id) { continue }

            let id = key
            let node = id.flatMap { tree[$0] }
            let style = self.style(for: key, depth: frame.depth)
            let isRoot = frame.depth == 0
            let level = id.flatMap { mastery[$0] } ?? MasteryLevel.noCards
            let isHighlighted = id.map { highlight.contains($0) } ?? false
            let isMatched = id.map { searchMatches.contains($0) } ?? false
            let isActiveMatch = (id != nil && id == activeSearchMatch)
            let dimmedBySearch = isSearchActive && !searchMatches.isEmpty && !isMatched
            let isMaskedByRecall = isRecallMode && !isRoot && (id.map { !revealedRecallNodes.contains($0) } ?? false)
            let branch = palette.branchColor(frame.branchIndex)
            let heat: Color? = (heatmap && level != .noCards) ? level.color : nil

            var nodeCtx = ctx
            if dimmedBySearch {
                nodeCtx.opacity = 0.26
            }

            // 1. Node box background & border (supporting `.underline` & `.capsule` templates)
            let effectiveRadius = style.fullCapsule ? min(r.height * 0.5, 42) : style.cornerRadius
            let shape = Path(roundedRect: r, cornerRadius: effectiveRadius)
            if isRoot {
                nodeCtx.drawLayer { layer in
                    layer.addFilter(.shadow(color: .black.opacity(palette.isDark ? 0.32 : 0.11), radius: 7, y: 2))
                    layer.fill(shape, with: .color(palette.rootFill))
                }
            } else if style.thickPrimaryUnderline {
                // Template 1 (`image1.png`): unboxed bold primary topic sitting cleanly above the thick 4.5pt colored underline
                if let heat {
                    nodeCtx.fill(shape, with: .color(heat.opacity(0.16)))
                }
            } else if style.fullCapsule && style.depth == 1 {
                // Template 2 (`image2.png`): solid vivid candy capsule primary topic
                let tint = heat ?? branch
                nodeCtx.fill(shape, with: .color(tint))
            } else if style.depth == 1 {
                let tint = heat ?? branch
                nodeCtx.fill(shape, with: .color(palette.canvas))
                nodeCtx.fill(shape, with: .color(tint.opacity(palette.topicFillOpacity + (heat != nil ? 0.08 : 0))))
                nodeCtx.stroke(shape, with: .color(tint.opacity(0.85)), lineWidth: 1.25)
            } else if style.underlineTopic {
                if let heat {
                    nodeCtx.fill(shape, with: .color(heat.opacity(0.18)))
                }
            } else {
                let tint = heat ?? branch
                nodeCtx.fill(shape, with: .color(heat.map { $0.opacity(0.20) } ?? palette.boxFill))
                nodeCtx.stroke(shape, with: .color(tint.opacity(0.48)), lineWidth: 1.0)
            }

            if isMatched {
                let matchRing = Path(roundedRect: r.insetBy(dx: -3.5, dy: -3.5), cornerRadius: effectiveRadius + 3.5)
                nodeCtx.fill(matchRing, with: .color(Color.orange.opacity(isActiveMatch ? 0.16 : 0.08)))
                nodeCtx.stroke(matchRing, with: .color(Color.orange), lineWidth: isActiveMatch ? 2.6 : 1.7)
            } else if isHighlighted && id != selected {
                // Crisp sky-blue multi-selection / marquee selection frame (`image3.png`)
                let ring = Path(roundedRect: r.insetBy(dx: -3, dy: -3), cornerRadius: effectiveRadius + 3)
                nodeCtx.fill(ring, with: .color(Self.selectionSkyBlue.opacity(0.08)))
                nodeCtx.stroke(ring, with: .color(Self.selectionSkyBlue), lineWidth: 2.2)
            }

            // Recall Mask Self-Testing Mode veil
            if isMaskedByRecall {
                let veilRect = r.insetBy(dx: 5, dy: 4)
                let veilPath = Path(roundedRect: veilRect, cornerRadius: max(5, effectiveRadius - 3))
                nodeCtx.fill(veilPath, with: .color((palette.isDark ? Color.white : Color.black).opacity(0.065)))
                let veilLabel = nodeCtx.resolve(
                    Text("••• 点击揭晓")
                        .font(.system(size: min(style.fontSize * 0.85, 12.5), weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.secondaryText)
                )
                nodeCtx.draw(veilLabel, at: CGPoint(x: r.midX, y: r.midY), anchor: .center)
                if let node {
                    drawCardBadge(nodeCtx, node: node, level: level, nodeRect: r)
                }
                continue
            }

            // 2. Highlighted text background & leading accessories if set
            var cursorX = r.minX + style.padding.width
            let contentTop = r.minY + style.padding.height
            let contentMaxX = r.maxX - style.padding.width

            // Done icon
            if style.isDone {
                let check = nodeCtx.resolve(Image(systemName: "checkmark.circle.fill"))
                var checkCopy = check
                checkCopy.shading = .color(.green)
                nodeCtx.draw(checkCopy, in: CGRect(x: cursorX, y: contentTop + 2, width: 14, height: 14))
                cursorX += 18
            }

            // Markers & Stickers
            if let markers = node?.markerList, !markers.isEmpty {
                for marker in markers {
                    drawMarkerBadge(nodeCtx, marker: marker, at: CGPoint(x: cursorX, y: contentTop + 1.5), size: 15.5)
                    cursorX += 18
                }
                cursorX += 2
            }

            // Sequence Number Prefix
            if let prefix = style.numberPrefix, !prefix.isEmpty {
                let prefixColor: Color = if isRoot {
                    palette.rootText.opacity(0.9)
                } else if style.fullCapsule && style.depth == 1 {
                    Color(hex: 0x111317).opacity(0.85)
                } else {
                    palette.rootFill
                }
                let resolvedPrefix = nodeCtx.resolve(
                    Text(prefix)
                        .font(.system(size: style.fontSize * 0.92, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(prefixColor)
                )
                let pSize = resolvedPrefix.measure(in: CGSize(width: 120, height: 40))
                nodeCtx.draw(resolvedPrefix, at: CGPoint(x: cursorX, y: contentTop + 1), anchor: .topLeading)
                cursorX += ceil(pSize.width) + 5
            }

            // Primary Title Text
            let titleString = (isRoot && root == nil) ? rootTitle : (id.map(label) ?? rootTitle)
            let defaultNodeTextColor: Color = if isRoot {
                palette.rootText
            } else if style.fullCapsule && style.depth == 1 {
                Color(hex: 0x111317)
            } else if theme.isCapsuleTemplate && style.depth >= 2 && style.underlineTopic {
                branch
            } else {
                palette.text
            }
            let baseTextColor = node?.textColor?.color ?? defaultNodeTextColor
            let effectiveTextColor = style.isDone ? baseTextColor.opacity(0.55) : baseTextColor
            var titleText = Text(titleString)
                .font(style.font)
                .foregroundStyle(effectiveTextColor)
            if style.textStyle.contains(.underline) { titleText = titleText.underline() }
            if style.textStyle.contains(.strikethrough) || style.isDone { titleText = titleText.strikethrough() }

            let availTitleWidth = max(24, contentMaxX - cursorX)
            let resolvedTitle = nodeCtx.resolve(titleText)
            let titleMeasured = resolvedTitle.measure(in: CGSize(width: availTitleWidth, height: r.height))

            if let h = node?.highlight {
                let hRect = CGRect(x: cursorX - 2, y: contentTop - 1, width: min(titleMeasured.width + 4, availTitleWidth + 4), height: titleMeasured.height + 2)
                nodeCtx.fill(Path(roundedRect: hRect, cornerRadius: 4), with: .color(h.highlightColor))
            }
            nodeCtx.draw(
                resolvedTitle,
                in: CGRect(x: cursorX, y: contentTop, width: availTitleWidth, height: ceil(titleMeasured.height) + 4)
            )

            let titleRowHeight = max(ceil(titleMeasured.height), style.markerCount > 0 ? 18 : 16)
            var bodyBottomY = contentTop + titleRowHeight

            // 2b. Attached Image Thumbnail Preview
            if let firstImgName = style.imageFilenames.first {
                let imgRect = CGRect(
                    x: r.minX + style.padding.width,
                    y: bodyBottomY + 5,
                    width: max(40, r.width - style.padding.width * 2),
                    height: MapNodeStyle.imageThumbnailHeight
                )
                nodeCtx.fill(
                    Path(roundedRect: imgRect, cornerRadius: 7),
                    with: .color((palette.isDark ? Color.white : Color.black).opacity(0.055))
                )
                if let plat = MediaImageCache.shared.platformImage(named: firstImgName),
                   plat.size.width > 1, plat.size.height > 1 {
                    let scaleFactor = min(imgRect.width / plat.size.width, imgRect.height / plat.size.height)
                    let drawSize = CGSize(width: plat.size.width * scaleFactor, height: plat.size.height * scaleFactor)
                    let drawRect = CGRect(
                        x: imgRect.midX - drawSize.width / 2,
                        y: imgRect.midY - drawSize.height / 2,
                        width: drawSize.width,
                        height: drawSize.height
                    )
                    nodeCtx.drawLayer { imgLayer in
                        imgLayer.clip(to: Path(roundedRect: drawRect, cornerRadius: 6))
                        #if os(macOS)
                        imgLayer.draw(Image(nsImage: plat), in: drawRect)
                        #else
                        imgLayer.draw(Image(uiImage: plat), in: drawRect)
                        #endif
                    }
                } else {
                    var ph = nodeCtx.resolve(Image(systemName: "photo"))
                    ph.shading = .color(palette.secondaryText)
                    nodeCtx.draw(ph, in: CGRect(x: imgRect.midX - 10, y: imgRect.midY - 8, width: 20, height: 16))
                }
                if style.imageFilenames.count > 1 {
                    let badgeText = nodeCtx.resolve(
                        Text("+\(style.imageFilenames.count - 1)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    )
                    let pill = CGRect(x: imgRect.maxX - 26, y: imgRect.maxY - 18, width: 22, height: 14)
                    nodeCtx.fill(Path(roundedRect: pill, cornerRadius: 7), with: .color(.black.opacity(0.62)))
                    nodeCtx.draw(badgeText, at: CGPoint(x: pill.midX, y: pill.midY), anchor: .center)
                }
                bodyBottomY = imgRect.maxY
            }

            // 3. Inline Node Note Callout Box (visually separated from body text, capped cleanly)
            if let note = style.noteText, !note.isEmpty {
                let noteTop = bodyBottomY + 5
                let noteHeight = min(84, max(18, r.maxY - style.padding.height - noteTop))
                let noteBox = CGRect(
                    x: r.minX + style.padding.width,
                    y: noteTop,
                    width: max(36, r.width - style.padding.width * 2),
                    height: noteHeight
                )
                nodeCtx.fill(
                    Path(roundedRect: noteBox, cornerRadius: 6),
                    with: .color(isRoot ? Color.white.opacity(0.15) : Color.orange.opacity(palette.isDark ? 0.15 : 0.085))
                )
                let barRect = CGRect(x: noteBox.minX + 5, y: noteBox.minY + 4, width: 2.5, height: max(8, noteBox.height - 8))
                nodeCtx.fill(
                    Path(roundedRect: barRect, cornerRadius: 1.25),
                    with: .color(isRoot ? Color.white.opacity(0.75) : Color.orange.opacity(0.85))
                )
                let resolvedNote = nodeCtx.resolve(
                    Text(note)
                        .font(.system(size: MapNodeStyle.noteFontSize))
                        .foregroundStyle(isRoot ? palette.rootText.opacity(0.88) : palette.secondaryText)
                )
                nodeCtx.draw(
                    resolvedNote,
                    in: CGRect(
                        x: noteBox.minX + 12,
                        y: noteBox.minY + 4,
                        width: max(20, noteBox.width - 17),
                        height: max(12, noteBox.height - 8)
                    )
                )
            }

            // 4. Card Indicator Badge on Top-Trailing Corner
            if let node, (!isRoot || root != nil) {
                drawCardBadge(nodeCtx, node: node, level: level, nodeRect: r)
            }
        }
    }

    private func drawMarkerBadge(_ ctx: GraphicsContext, marker: NodeMarker, at origin: CGPoint, size: CGFloat) {
        let box = CGRect(origin: origin, size: CGSize(width: size, height: size))
        if let emoji = marker.stickerEmoji {
            let txt = ctx.resolve(Text(emoji).font(.system(size: size * 0.90)))
            ctx.draw(txt, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        } else if marker.isColorDot {
            let dotRect = box.insetBy(dx: size * 0.12, dy: size * 0.12)
            let dot = Path(ellipseIn: dotRect)
            ctx.fill(dot, with: .color(marker.color))
            ctx.stroke(dot, with: .color(.white.opacity(0.7)), lineWidth: 1)
        } else if let p = marker.priorityNumber {
            ctx.fill(Path(roundedRect: box, cornerRadius: size * 0.30), with: .color(marker.color))
            let txt = ctx.resolve(
                Text("\(p)")
                    .font(.system(size: size * 0.68, weight: .heavy, design: .rounded))
                    .foregroundStyle(p == 3 ? Color.black.opacity(0.86) : Color.white)
            )
            ctx.draw(txt, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        } else if let frac = marker.progressFraction {
            let circle = Path(ellipseIn: box.insetBy(dx: 0.75, dy: 0.75))
            if frac >= 0.99 {
                ctx.fill(circle, with: .color(marker.color))
                var chk = ctx.resolve(Image(systemName: "checkmark"))
                chk.shading = .color(.white)
                ctx.draw(chk, in: box.insetBy(dx: 3.5, dy: 3.5))
            } else {
                ctx.stroke(circle, with: .color(marker.color), lineWidth: 1.5)
                if frac > 0 {
                    var pie = Path()
                    let c = CGPoint(x: box.midX, y: box.midY)
                    pie.move(to: c)
                    pie.addArc(center: c, radius: size / 2 - 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * frac), clockwise: false)
                    pie.closeSubpath()
                    ctx.fill(pie, with: .color(marker.color))
                }
            }
        } else if marker == .progPause || marker == .progCancel {
            let circle = Path(ellipseIn: box.insetBy(dx: 0.5, dy: 0.5))
            ctx.fill(circle, with: .color(marker.color))
            var sym = ctx.resolve(Image(systemName: marker == .progPause ? "pause.fill" : "xmark"))
            sym.shading = .color(.white)
            ctx.draw(sym, in: box.insetBy(dx: 3.8, dy: 3.8))
        } else {
            var sym = ctx.resolve(Image(systemName: marker.systemImage))
            sym.shading = .color(marker.color)
            ctx.draw(sym, in: box.insetBy(dx: 1, dy: 1))
        }
    }

    private func drawCardBadge(_ ctx: GraphicsContext, node: OutlineNode, level: MasteryLevel, nodeRect r: CGRect) {
        let tint: Color = (heatmap && level != .noCards) ? level.color : Self.quickPlusBlue
        if node.qaCardMode != .none {
            let pillRect = CGRect(x: r.maxX - 9, y: r.minY - 8, width: 19, height: 15)
            let pill = Path(roundedRect: pillRect, cornerRadius: 7.5)
            ctx.fill(pill, with: .color(tint))
            ctx.stroke(pill, with: .color(palette.canvas), lineWidth: 1.5)
            var icon = ctx.resolve(Image(systemName: node.isBranchCard ? "rectangle.stack.fill" : "rectangle.on.rectangle.fill"))
            icon.shading = .color(.white)
            ctx.draw(icon, in: pillRect.insetBy(dx: 4.5, dy: 3.2))
        } else if ClozeParser.containsCloze(node.content) {
            let dotRect = CGRect(x: r.maxX - 6, y: r.minY - 7, width: 14, height: 14)
            ctx.fill(Path(ellipseIn: dotRect), with: .color(palette.canvas))
            var icon = ctx.resolve(Image(systemName: "rectangle.dashed"))
            icon.shading = .color(heatmap && level != .noCards ? level.color : Theme.clozeOrange)
            ctx.draw(icon, in: dotRect.insetBy(dx: 2, dy: 2))
        }
    }

    private func drawCollapsePills(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat, cullRect: CGRect?) {
        for key in result.order {
            guard let id = key, let frame = result.frames[key], frame.depth > 0 else { continue }
            guard tree.hasChildren(id) && (frame.hasHiddenChildren || id == selected) else { continue }
            let pt = Self.collapsePillCenter(for: frame, isUnderline: isUnderline(frame, key: id), margin: m)
            if let cullRect, !cullRect.contains(pt) { continue }

            let branch = palette.branchColor(frame.branchIndex)
            if frame.hasHiddenChildren {
                let countText = "\(tree.subtree(of: id).count - 1)"
                let resolved = ctx.resolve(
                    Text(countText)
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(branch)
                )
                let tSize = resolved.measure(in: CGSize(width: 48, height: 20))
                let w = max(18, ceil(tSize.width) + 8)
                let pillRect = CGRect(x: pt.x - w / 2, y: pt.y - 9, width: w, height: 18)
                let pill = Path(roundedRect: pillRect, cornerRadius: 9)
                ctx.fill(pill, with: .color(palette.canvas))
                ctx.stroke(pill, with: .color(branch), lineWidth: 1.35)
                ctx.draw(resolved, at: pt, anchor: .center)
            } else {
                let pillRect = CGRect(x: pt.x - 8.5, y: pt.y - 8.5, width: 17, height: 17)
                let pill = Path(ellipseIn: pillRect)
                ctx.fill(pill, with: .color(palette.canvas))
                ctx.stroke(pill, with: .color(branch), lineWidth: 1.35)
                var minus = Path()
                minus.move(to: CGPoint(x: pt.x - 3.5, y: pt.y))
                minus.addLine(to: CGPoint(x: pt.x + 3.5, y: pt.y))
                ctx.stroke(minus, with: .color(branch), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }
    }

    private func drawRelations(_ ctx: GraphicsContext, result: MindMapLayout.Result, margin m: CGFloat, cullRect: CGRect? = nil) {
        for rel in relations {
            guard let a = result.frames[rel.fromNodeID], let b = result.frames[rel.toNodeID] else { continue }
            let ra = a.rect.offsetBy(dx: m, dy: m)
            let rb = b.rect.offsetBy(dx: m, dy: m)
            let curve = MindMapEdges.relationCurve(
                from: ra,
                to: rb,
                curvature: rel.curvature
            )
            if let cullRect {
                let bounds = ra.union(rb).union(CGRect(x: curve.control.x - 16, y: curve.control.y - 16, width: 32, height: 32))
                if !bounds.intersects(cullRect) { continue }
            }
            let c = rel.color.color
            var path = Path()
            path.move(to: curve.start)
            path.addQuadCurve(to: curve.end, control: curve.control)
            ctx.stroke(
                path,
                with: .color(c.opacity(0.92)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4])
            )

            let dotRect = CGRect(x: curve.start.x - 3, y: curve.start.y - 3, width: 6, height: 6)
            ctx.fill(Path(ellipseIn: dotRect), with: .color(c))

            let tx = curve.end.x - curve.control.x
            let ty = curve.end.y - curve.control.y
            let angle = atan2(ty, tx)
            let headLength: CGFloat = 10
            let spread: CGFloat = .pi / 6
            var arrow = Path()
            arrow.move(to: curve.end)
            arrow.addLine(to: CGPoint(
                x: curve.end.x - headLength * cos(angle - spread),
                y: curve.end.y - headLength * sin(angle - spread)
            ))
            arrow.addLine(to: CGPoint(
                x: curve.end.x - headLength * cos(angle + spread),
                y: curve.end.y - headLength * sin(angle + spread)
            ))
            arrow.closeSubpath()
            ctx.fill(arrow, with: .color(c))
        }
    }

    @ViewBuilder
    private func groupBadgeView(group: MindMapGroup, box: CGRect, isLeft: Bool, scale s: CGFloat) -> some View {
        let isSummary = group.kind == .summary
        let title = group.title.isEmpty ? (isSummary ? "概要总结" : "外框分组") : group.title
        let posX: CGFloat = isSummary ? (isLeft ? (box.minX - 52) : (box.maxX + 52)) : (box.minX + 42)
        let posY: CGFloat = isSummary ? box.midY : box.minY

        Button {
            onSelectGroup?(group)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isSummary ? "curlybraces" : "rectangle.dashed")
                    .font(.system(size: 9, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(group.color.color))
            .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(onSelectGroup == nil)
        .position(x: posX * s, y: posY * s)
    }

    @ViewBuilder
    private func relationPillView(rel: MindMapRelation, at mid: CGPoint) -> some View {
        Button {
            onSelectRelation?(rel)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 8.5, weight: .bold))
                if !rel.label.isEmpty {
                    Text(rel.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(rel.color.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(palette.canvas))
            .overlay(Capsule().strokeBorder(rel.color.color.opacity(0.85), lineWidth: 1.2))
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(onSelectRelation == nil)
        .position(mid)
    }
}

// MARK: - Interactive Node Width Drag Handle & Drag-Drop Modifiers

private struct NodeWidthResizeHandle: View {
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
            .fill(hasCustomWidth ? tint : tint.opacity(0.8))
            .frame(width: 5.5, height: 22)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
            .shadow(color: .black.opacity(0.16), radius: 2)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .help("左右拖拽调整节点宽度（双击恢复自动宽度）")
            .onTapGesture(count: 2) {
                dragStartWidth = nil
                onLiveWidth(nil)
                onCommitWidth(nil)
            }
            .gesture(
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

private struct NodeDropTargetOnly: ViewModifier {
    let id: RowID
    let scale: CGFloat
    let tint: Color
    let onDrop: ((RowID, RowID?) -> Void)?
    @State private var targeted = false

    func body(content: Content) -> some View {
        if let onDrop {
            content
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: 10 * scale)
                            .strokeBorder(tint, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    }
                }
                .dropDestination(for: DraggedNode.self) { items, _ in
                    guard let dragged = items.first, dragged.id != id else { return false }
                    onDrop(dragged.id, id)
                    return true
                } isTargeted: { targeted = $0 }
        } else {
            content
        }
    }
}

private struct NodeDragDrop: ViewModifier {
    let id: RowID?
    let label: String
    let tint: Color
    let onDrop: ((RowID, RowID?) -> Void)?
    @State private var targeted = false

    func body(content: Content) -> some View {
        if let onDrop {
            let base = content
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(tint, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            .padding(-5)
                    }
                }
                .dropDestination(for: DraggedNode.self) { items, _ in
                    guard let dragged = items.first, dragged.id != id else { return false }
                    onDrop(dragged.id, id)
                    return true
                } isTargeted: { targeted = $0 }
            if let id {
                base.draggable(DraggedNode(id: id)) {
                    Text(label).font(.callout).padding(6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                }
            } else {
                base
            }
        } else {
            content
        }
    }
}

// MARK: - Live Scroll Geometry & macOS Middle-Mouse Wheel Drag Panning

private struct ScrollVisibleRectObserver: ViewModifier {
    let onVisibleRectChanged: (CGRect) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(
                for: CGRect.self,
                of: { geo in
                    let r = geo.visibleRect
                    return CGRect(
                        x: (r.origin.x / 32).rounded() * 32,
                        y: (r.origin.y / 32).rounded() * 32,
                        width: max(64, (r.size.width / 32).rounded(.up) * 32),
                        height: max(64, (r.size.height / 32).rounded(.up) * 32)
                    )
                },
                action: { _, newRect in
                    onVisibleRectChanged(newRect)
                }
            )
        } else {
            content
        }
    }
}

#if os(macOS)
import AppKit

/// Enables pressing and dragging the middle mouse button / scroll wheel (`按住鼠标滚轮拖动移动`)
/// to pan the Mind Map `NSScrollView` smoothly with a closed-hand cursor on macOS.
private struct MiddleMouseScrollPanBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> MiddleMousePanNSView {
        MiddleMousePanNSView()
    }

    func updateNSView(_ nsView: MiddleMousePanNSView, context: Context) {}
}

private final class MiddleMousePanNSView: NSView {
    private nonisolated(unsafe) var monitor: Any?
    private var isPanning = false
    private var lastWindowLocation: NSPoint = .zero

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tearDownMonitor()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleMouseEvent(event)
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func tearDownMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isPanning {
            isPanning = false
            NSCursor.arrow.set()
        }
    }

    private func handleMouseEvent(_ event: NSEvent) -> NSEvent? {
        guard let win = self.window,
              event.window === win,
              let scrollView = self.enclosingScrollView else {
            return event
        }
        switch event.type {
        case .otherMouseDown:
            let ptInScroll = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.bounds.contains(ptInScroll) else { return event }
            isPanning = true
            lastWindowLocation = event.locationInWindow
            NSCursor.closedHand.set()
            return nil

        case .otherMouseDragged:
            guard isPanning, let docView = scrollView.documentView else { return event }
            let nowPt = event.locationInWindow
            let dx = nowPt.x - lastWindowLocation.x
            let dy = nowPt.y - lastWindowLocation.y
            lastWindowLocation = nowPt

            let clip = scrollView.contentView
            var newOrigin = clip.bounds.origin
            newOrigin.x -= dx
            newOrigin.y += clip.isFlipped ? dy : -dy

            let maxX = max(0, docView.bounds.width - clip.bounds.width)
            let maxY = max(0, docView.bounds.height - clip.bounds.height)
            newOrigin.x = min(max(0, newOrigin.x), maxX)
            newOrigin.y = min(max(0, newOrigin.y), maxY)

            clip.scroll(to: newOrigin)
            scrollView.reflectScrolledClipView(clip)
            NSCursor.closedHand.set()
            return nil

        case .otherMouseUp:
            guard isPanning else { return event }
            isPanning = false
            NSCursor.arrow.set()
            return nil

        default:
            return event
        }
    }
}
#endif

// MARK: - Interactive Mind Map View (Memoized Layout + Live Viewport Tracking + Instant Selection)

private struct LayoutMemoKey: Equatable {
    var tree: OutlineTree
    var root: RowID?
    var rootTitle: String
    var structure: MapStructure
    var theme: MapTheme
    var uniformWidth: Bool
    var compact: Bool
    var liveWidths: [RowID: CGFloat]
    var noteEditing: RowID?
}

private struct CanvasScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGPoint = .zero
    static func reduce(value: inout CGPoint, nextValue: () -> CGPoint) {
        value = nextValue()
    }
}

struct MindMapView: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: DocumentStore

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var selected: RowID?
    /// Persistent marquee / Cmd-click multi-selection linked to boundary, summary brace, batch card & style actions (`image3.png`).
    @State private var multiSelected: Set<RowID> = []
    @State private var editing: RowID?
    /// Direct inline note editing inside the Mind Map node (no modal sheet!).
    @State private var noteEditing: RowID?
    @State private var initialEditSeed: String?
    @State private var liveWidths: [RowID: CGFloat] = [:]

    // Memoized layout & live scroll viewport rect so scrolling/zooming 3000+ nodes never clips or recomputes layout!
    @State private var memoKey: LayoutMemoKey?
    @State private var memoResult: MindMapLayout.Result?
    @State private var scrollOrigin: CGPoint = .zero
    @State private var liveScrollVisibleRect: CGRect?

    // Instant 1st-tap + fast double-tap detector
    @State private var lastTappedID: RowID?
    @State private var lastTapTimestamp: TimeInterval = 0

    // XMind Relationship Arrow mode & editor
    @State private var arrowSourceID: RowID?
    @State private var editingRelation: MindMapRelation?

    // XMind Marquee Box-Select & Group Boundary editor
    @State private var isBoxSelecting = false
    @State private var marqueeStart: CGPoint?
    @State private var marqueeCurrent: CGPoint?
    @State private var editingGroup: MindMapGroup?

    // Node Image Attachment Picker
    @State private var imageTargetNodeID: RowID?
    @State private var isPickingImage = false

    // Binary Export (PNG / Vector PDF)
    @State private var exportDocument: BinaryExportDocument?
    @State private var exportContentType: UTType = .png
    @State private var exportFilename: String = "导图.png"
    @State private var isExporting = false
    @FocusState private var focused: Bool
    @FocusState private var isSearchFieldFocused: Bool

    private var currentLayoutKey: LayoutMemoKey {
        LayoutMemoKey(
            tree: store.tree,
            root: store.hoisted,
            rootTitle: rootTitle,
            structure: store.mapStructure,
            theme: store.mapTheme,
            uniformWidth: store.mapUniformWidth,
            compact: store.mapCompact,
            liveWidths: liveWidths,
            noteEditing: noteEditing
        )
    }

    private var currentLayout: MindMapLayout.Result {
        let key = currentLayoutKey
        if let memoResult, memoKey == key {
            return memoResult
        }
        return MindMapCanvas.computeLayout(
            tree: store.tree,
            root: store.hoisted,
            rootTitle: rootTitle,
            structure: store.mapStructure,
            theme: store.mapTheme,
            uniformWidth: store.mapUniformWidth,
            compact: store.mapCompact,
            liveWidths: liveWidths,
            noteEditing: noteEditing
        )
    }

    var body: some View {
        let layout = currentLayout
        let natural = CGSize(
            width: layout.bounds.width + MindMapCanvas.margin * 2,
            height: layout.bounds.height + MindMapCanvas.margin * 2
        )
        let s = max(scale, 0.04)
        let scaledSize = CGSize(width: natural.width * s, height: natural.height * s)
        let liveMarqueeHits = marqueeSelectedNodes(in: layout)
        let highlightedSet = isBoxSelecting ? liveMarqueeHits : multiSelected
        let isDarkCanvas = store.mapTheme.palette.isDark
        let searchQueryTrimmed = store.mapSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchMatchesList = store.mapSearchMatches
        let showEditingBar = selected != nil || !multiSelected.isEmpty || isBoxSelecting || arrowSourceID != nil

        GeometryReader { geo in
            // Compute centred canvas offset inside ScrollView when canvas is smaller than viewport
            let padX = max(0, (geo.size.width - scaledSize.width) / 2)
            let padY = max(0, (geo.size.height - scaledSize.height) / 2)
            let visibleUnscaled: CGRect = if let live = liveScrollVisibleRect {
                CGRect(
                    x: max(0, (live.minX - padX) / s),
                    y: max(0, (live.minY - padY) / s),
                    width: max(geo.size.width, live.width) / s,
                    height: max(geo.size.height, live.height) / s
                )
            } else {
                CGRect(
                    x: max(0, (-scrollOrigin.x - padX) / s),
                    y: max(0, (-scrollOrigin.y - padY) / s),
                    width: geo.size.width / s,
                    height: geo.size.height / s
                )
            }

            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        #if os(macOS)
                        MiddleMouseScrollPanBridge()
                            .frame(width: 1, height: 1)
                            .allowsHitTesting(false)
                        #endif

                        MindMapCanvas(
                            tree: store.tree,
                            root: store.hoisted,
                            rootTitle: rootTitle,
                            structure: store.mapStructure,
                            theme: store.mapTheme,
                            edgeStyle: store.mapEdge,
                            uniformWidth: store.mapUniformWidth,
                            compact: store.mapCompact,
                            relations: store.mapRelations,
                            groups: store.mapGroups,
                            liveWidths: liveWidths,
                            mastery: store.mastery,
                            heatmap: store.heatmap,
                            showGrid: app.preferences.showCanvasGrid,
                            selected: multiSelected.count > 1 ? nil : selected,
                            highlight: highlightedSet,
                            isSearchActive: store.isSearchingMap && !searchQueryTrimmed.isEmpty,
                            searchMatches: Set(searchMatchesList),
                            activeSearchMatch: store.currentSearchMatchID,
                            isRecallMode: store.isRecallMode,
                            revealedRecallNodes: store.revealedRecallNodes,
                            editing: editing,
                            noteEditing: noteEditing,
                            initialEditSeed: initialEditSeed,
                            precomputedLayout: layout,
                            visibleCanvasRect: visibleUnscaled,
                            zoomScale: s,
                            showQuickAddButtons: true,
                            onSpatialTap: { pt in
                                handleCanvasSpatialTap(at: pt, in: layout)
                            },
                            onSelectNode: selectNodeInstant,
                            onToggleCollapse: {
                                Haptics.softTap(enabled: app.preferences.enableHaptics)
                                store.toggleCollapsed($0)
                            },
                            onQuickAddChild: { parentID in
                                quickAddChildNode(under: parentID)
                            },
                            onQuickAddSibling: { siblingID in
                                quickAddSiblingNode(after: siblingID)
                            },
                            onCommitEdit: commitEdit,
                            onCancelEdit: {
                                initialEditSeed = nil
                                editing = nil
                                focused = true
                            },
                            onCommitNoteEdit: commitInlineNoteEdit,
                            onCancelNoteEdit: {
                                noteEditing = nil
                                focused = true
                            },
                            onSwitchToNoteEdit: { id in
                                DispatchQueue.main.async {
                                    beginInlineNoteEditing(id)
                                }
                            },
                            onSwitchToTitleEdit: { id in
                                DispatchQueue.main.async {
                                    beginEditing(id)
                                }
                            },
                            onLiveResizeWidth: { id, width in
                                if let width {
                                    liveWidths[id] = width
                                } else {
                                    liveWidths.removeValue(forKey: id)
                                }
                            },
                            onCommitResizeWidth: { id, width in
                                liveWidths.removeValue(forKey: id)
                                store.setCustomWidth(width, ids: [id])
                            },
                            onSelectRelation: { editingRelation = $0 },
                            onSelectGroup: { editingGroup = $0 },
                            onDrop: (isBoxSelecting || arrowSourceID != nil) ? nil : { store.reparent($0, under: $1) },
                            contextMenu: { id in
                                AnyView(
                                    Group {
                                        NodeContextMenu(store: store, nodeID: id)
                                        Divider()
                                        Button {
                                            beginInlineNoteEditing(id)
                                        } label: {
                                            Label("在此节点内编辑备注", systemImage: "note.text")
                                        }
                                        Button {
                                            imageTargetNodeID = id
                                            isPickingImage = true
                                        } label: {
                                            Label("向此节点插入图片…", systemImage: "photo.badge.plus")
                                        }
                                        Button {
                                            arrowSourceID = id
                                            isBoxSelecting = false
                                        } label: {
                                            Label("从此节点引出箭头引用…", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                                        }
                                        Button {
                                            createBranchGroup(for: id)
                                        } label: {
                                            Label("为此分支添加外框描述…", systemImage: "rectangle.dashed")
                                        }
                                        Button {
                                            createSummaryBrace(for: id)
                                        } label: {
                                            Label("为此分支添加概要描述…", systemImage: "curlybraces")
                                        }
                                        Button {
                                            editing = nil
                                            noteEditing = nil
                                            arrowSourceID = nil
                                            isBoxSelecting = true
                                        } label: {
                                            Label("开启拖拽框选多节点…", systemImage: "selection.pin.in.out")
                                        }
                                    }
                                )
                            }
                        )

                        // Interactive crisp sky-blue marquee box-select overlay (`image3.png`)
                        if isBoxSelecting {
                            Color.black.opacity(0.001)
                                .frame(width: scaledSize.width, height: scaledSize.height)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 3)
                                        .onChanged { value in
                                            marqueeStart = CGPoint(x: value.startLocation.x / s, y: value.startLocation.y / s)
                                            marqueeCurrent = CGPoint(x: value.location.x / s, y: value.location.y / s)
                                        }
                                        .onEnded { _ in
                                            let hits = Array(marqueeSelectedNodes(in: layout)).sorted()
                                            marqueeStart = nil
                                            marqueeCurrent = nil
                                            isBoxSelecting = false
                                            if hits.count == 1, let single = hits.first {
                                                multiSelected.removeAll()
                                                selectNodeInstant(single)
                                            } else if hits.count > 1 {
                                                Haptics.selection(enabled: app.preferences.enableHaptics)
                                                selected = hits.first
                                                multiSelected = Set(hits)
                                            } else {
                                                multiSelected.removeAll()
                                            }
                                        }
                                )

                            if let rect = marqueeRect {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(MindMapCanvas.selectionSkyBlue.opacity(0.11))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .strokeBorder(MindMapCanvas.selectionSkyBlue, lineWidth: 1.5)
                                    )
                                    .frame(width: rect.width * s, height: rect.height * s)
                                    .position(x: rect.midX * s, y: rect.midY * s)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .background(
                        GeometryReader { innerGeo in
                            Color.clear.preference(
                                key: CanvasScrollOffsetKey.self,
                                value: innerGeo.frame(in: .named("mindMapViewport")).origin
                            )
                        }
                    )
                    .padding(.horizontal, padX)
                    .padding(.vertical, padY)
                }
                .coordinateSpace(name: "mindMapViewport")
                .modifier(ScrollVisibleRectObserver { rect in
                    if rect != liveScrollVisibleRect {
                        liveScrollVisibleRect = rect
                    }
                })
                .onPreferenceChange(CanvasScrollOffsetKey.self) { newOrigin in
                    let quantized = CGPoint(
                        x: (newOrigin.x / 24).rounded() * 24,
                        y: (newOrigin.y / 24).rounded() * 24
                    )
                    if quantized != scrollOrigin {
                        scrollOrigin = quantized
                    }
                }
                .scrollDisabled(isBoxSelecting)
                .background(store.mapTheme.palette.canvas)
                .simultaneousGesture(
                    MagnifyGesture(minimumScaleDelta: 0.005)
                        .onChanged { value in
                            scale = clamp(baseScale * value.magnification)
                        }
                        .onEnded { _ in
                            baseScale = scale
                        }
                )
                .overlay(alignment: .top) {
                    if store.isSearchingMap || store.isRecallMode || arrowSourceID != nil || isBoxSelecting {
                        NativeGlassContainer(spacing: 8) {
                            VStack(spacing: 8) {
                                if store.isSearchingMap {
                                    mapSearchOverlay(matches: searchMatchesList, isDarkCanvas: isDarkCanvas)
                                }
                                if store.isRecallMode {
                                    recallModeBanner(isDarkCanvas: isDarkCanvas)
                                }
                                if arrowSourceID != nil || isBoxSelecting {
                                    activeModeBanner(isDarkCanvas: isDarkCanvas)
                                }
                            }
                        }
                        .padding(.top, 12)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    VStack(alignment: .trailing, spacing: 8) {
                        if store.showMinimap {
                            MindMapMinimapView(
                                layout: layout,
                                naturalSize: natural,
                                visibleRect: visibleUnscaled,
                                palette: store.mapTheme.palette,
                                selected: selected
                            ) { canvasPoint in
                                jumpFromMinimap(to: canvasPoint, in: layout, proxy: proxy)
                            }
                            .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
                        }

                        NativeGlassContainer(spacing: 6) {
                            floatingZoomPill(viewportSize: geo.size, naturalSize: natural, isDarkCanvas: isDarkCanvas)
                        }
                    }
                    .padding(.trailing, 14)
                    .padding(.bottom, showEditingBar ? 112 : 18)
                    .animation(.snappy(duration: 0.2), value: showEditingBar)
                }
                .overlay(alignment: .bottom) {
                    if store.heatmap || showEditingBar {
                        NativeGlassContainer(spacing: 8) {
                            VStack(spacing: 8) {
                                if store.heatmap {
                                    legend(isDarkCanvas: isDarkCanvas)
                                }
                                if showEditingBar {
                                    MindMapBottomBar(
                                        store: store,
                                        selected: selected,
                                        multiSelected: Array(multiSelected).sorted(),
                                        isEditingTitleInline: selected != nil && editing == selected,
                                        isEditingNoteInline: selected != nil && noteEditing == selected,
                                        isLinkingArrow: arrowSourceID != nil,
                                        isBoxSelecting: isBoxSelecting,
                                        onToggleInlineTitle: toggleInlineTitleEditing,
                                        onToggleInlineNote: toggleInlineNoteEditing,
                                        onStartArrowLink: { id in
                                            editing = nil
                                            noteEditing = nil
                                            isBoxSelecting = false
                                            arrowSourceID = id
                                        },
                                        onCancelModes: {
                                            arrowSourceID = nil
                                            isBoxSelecting = false
                                            marqueeStart = nil
                                            marqueeCurrent = nil
                                            multiSelected.removeAll()
                                        },
                                        onToggleBoxSelect: {
                                            editing = nil
                                            noteEditing = nil
                                            arrowSourceID = nil
                                            isBoxSelecting.toggle()
                                            marqueeStart = nil
                                            marqueeCurrent = nil
                                        },
                                        onGroupCurrentBranch: createBranchGroup,
                                        onCreateSummaryBrace: createSummaryBrace,
                                        onGroupSelectedNodes: { ids, kind in
                                            createGroupForSelectedNodes(ids, kind: kind)
                                        },
                                        onBatchMakeCardsForSelected: { ids in
                                            store.batchMakeCards(nodeIDs: ids)
                                        },
                                        onDeleteSelectedNodes: { ids in
                                            editing = nil
                                            noteEditing = nil
                                            store.deleteMany(ids)
                                            multiSelected.removeAll()
                                            selected = nil
                                            store.focusedNodeID = nil
                                        },
                                        onPickImage: { id in
                                            imageTargetNodeID = id
                                            isPickingImage = true
                                        },
                                        onDelete: { id in
                                            let parent = store.tree.parent(of: id)
                                            editing = nil
                                            noteEditing = nil
                                            multiSelected.removeAll()
                                            store.delete(id)
                                            selected = parent
                                            store.focusedNodeID = parent
                                        }
                                    )
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                                }
                            }
                        }
                        .animation(.snappy(duration: 0.2), value: showEditingBar)
                    }
                }
                .onChange(of: currentLayoutKey, initial: true) { _, newKey in
                    memoKey = newKey
                    memoResult = MindMapCanvas.computeLayout(
                        tree: newKey.tree,
                        root: newKey.root,
                        rootTitle: newKey.rootTitle,
                        structure: newKey.structure,
                        theme: newKey.theme,
                        uniformWidth: newKey.uniformWidth,
                        compact: newKey.compact,
                        liveWidths: newKey.liveWidths,
                        noteEditing: newKey.noteEditing
                    )
                }
                .onChange(of: store.focusRequest) { _, req in
                    guard let req else { return }
                    multiSelected.removeAll()
                    selected = req.nodeID
                    if store.viewMode == .mindMap {
                        if req.editNote {
                            beginInlineNoteEditing(req.nodeID)
                        } else {
                            beginEditing(req.nodeID)
                        }
                    }
                    DispatchQueue.main.async {
                        withAnimation { proxy.scrollTo("n\(req.nodeID)", anchor: .center) }
                    }
                }
                .onChange(of: store.focusedNodeID) { _, id in
                    guard store.viewMode == .split, let id, id != selected else { return }
                    selected = id
                    DispatchQueue.main.async {
                        withAnimation { proxy.scrollTo("n\(id)", anchor: .center) }
                    }
                }
                .onChange(of: store.scrollToNodeToken) { _, id in
                    guard let id else { return }
                    multiSelected.removeAll()
                    selected = id
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            proxy.scrollTo("n\(id)", anchor: .center)
                        }
                    }
                }
                .onChange(of: store.isSearchingMap) { _, active in
                    if active {
                        focused = false
                        DispatchQueue.main.async {
                            isSearchFieldFocused = true
                        }
                    } else if editing == nil && noteEditing == nil {
                        focused = true
                    }
                }
                .onChange(of: store.mapStructure) { _, _ in
                    DispatchQueue.main.async { withAnimation { proxy.scrollTo("root", anchor: .center) } }
                }
                .onChange(of: store.centerRootToken) { _, _ in
                    withAnimation { proxy.scrollTo("root", anchor: .center) }
                }
                .onChange(of: store.fitViewportToken) { _, _ in
                    fitToViewport(viewportSize: geo.size, naturalSize: natural)
                }
                .onChange(of: store.zoomTrigger) { _, _ in
                    if store.zoomByToken <= 0 {
                        resetZoom()
                    } else {
                        zoom(store.zoomByToken)
                    }
                }
                .onChange(of: store.exportPNGToken) { _, _ in
                    exportPNG(layout: layout)
                }
                .onChange(of: store.exportPDFToken) { _, _ in
                    exportPDF(layout: layout)
                }
                .onChange(of: store.sharePNGToken) { _, _ in
                    sharePNG(layout: layout)
                }
                .onAppear {
                    DispatchQueue.main.async {
                        if store.tree.nodes.count > 180, geo.size.width > 80, geo.size.height > 80 {
                            let fit = min(geo.size.width / max(natural.width, 1), geo.size.height / max(natural.height, 1))
                            if fit < 0.85 {
                                let initial = clamp(max(fit, 0.22))
                                scale = initial
                                baseScale = initial
                            }
                        }
                        proxy.scrollTo("root", anchor: store.mapStructure == .balanced ? .center : .leading)
                    }
                }
            }
            .fileImporter(
                isPresented: $isPickingImage,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first, let targetID = imageTargetNodeID ?? selected else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        store.attachImageData(data, preferredExtension: url.pathExtension, to: targetID)
                    } catch {
                        store.reportError(error)
                    }
                case .failure(let error):
                    store.reportError(error)
                }
            }
        }
        // CRITICAL IME FIX: Disable outer `.focusable` while an inline native NSTextView/UITextView
        // or search bar is active so SwiftUI never steals first responder or swallows CJK IME composition!
        .focusable(editing == nil && noteEditing == nil && !store.isSearchingMap)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in
            handleKey(press, layout: layout)
        }
        .onAppear {
            if editing == nil && noteEditing == nil {
                focused = true
            }
        }
        .sheet(item: $editingRelation) { rel in
            RelationEditorSheet(
                relation: rel,
                onSave: { store.upsertRelation($0) },
                onDelete: { store.deleteRelation(id: rel.id) }
            )
        }
        .sheet(item: $editingGroup) { grp in
            GroupEditorSheet(
                group: grp,
                onSave: { store.upsertGroup($0) },
                onDelete: { store.deleteGroup(id: grp.id) }
            )
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: exportContentType,
            defaultFilename: exportFilename
        ) { result in
            if case .failure(let error) = result { store.reportError(error) }
        }
    }

    // MARK: Quick `+` Child & Sibling Creation

    private func quickAddChildNode(under parentID: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        multiSelected.removeAll()
        store.insertChild(of: parentID)
    }

    private func quickAddSiblingNode(after siblingID: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        multiSelected.removeAll()
        store.insertSibling(after: siblingID)
    }

    // MARK: Instant 0ms Spatial Hit-Testing + iOS Haptics + Direct Tap-to-Write IME Activation

    private func isNodeUnderlineInCurrentTheme(_ frame: MindMapLayout.Frame, id: RowID) -> Bool {
        let eligibleDepth = (frame.depth >= 2 && store.mapStructure.usesUnderlineTopics)
            || (store.mapTheme.isUnderlineTemplate && frame.depth == 1 && store.mapStructure.usesUnderlineTopics)
        guard eligibleDepth else { return false }
        if id == noteEditing { return false }
        if let n = store.tree[id] {
            if n.hasNote { return false }
            if !MathAndMediaFormatter.extractImageFilenames(n.content).isEmpty { return false }
        }
        return true
    }

    private func handleCanvasSpatialTap(at pt: CGPoint, in layout: MindMapLayout.Result) {
        let m = MindMapCanvas.margin

        // 0. Fallback hit-test for quick `+` child & sibling circles on the selected node
        if editing == nil,
           noteEditing == nil,
           !store.isRecallMode,
           multiSelected.count <= 1,
           let selID = selected,
           let selFrame = layout.frames[selID] {
            let under = isNodeUnderlineInCurrentTheme(selFrame, id: selID)
            let childPt = MindMapCanvas.quickAddChildCenter(
                for: selID,
                frame: selFrame,
                tree: store.tree,
                structure: store.mapStructure,
                isUnderline: under,
                margin: m
            )
            if hypot(pt.x - childPt.x, pt.y - childPt.y) <= 16 {
                quickAddChildNode(under: selID)
                return
            }
            if let sibPt = MindMapCanvas.quickAddSiblingCenter(frame: selFrame, margin: m),
               hypot(pt.x - sibPt.x, pt.y - sibPt.y) <= 16 {
                quickAddSiblingNode(after: selID)
                return
            }
        }

        // 1. Check collapse/expand pills first (generous 16pt radius)
        for key in layout.order {
            guard let id = key, let frame = layout.frames[key], frame.depth > 0 else { continue }
            guard store.tree.hasChildren(id) && (frame.hasHiddenChildren || id == selected) else { continue }
            let underline = isNodeUnderlineInCurrentTheme(frame, id: id)
            let center = MindMapCanvas.collapsePillCenter(for: frame, isUnderline: underline, margin: m)
            if hypot(pt.x - center.x, pt.y - center.y) <= 16 {
                Haptics.softTap(enabled: app.preferences.enableHaptics)
                store.toggleCollapsed(id)
                return
            }
        }

        // 2. Check node frames (top-most first, generous +6pt hit slop so single taps never miss!)
        for key in layout.order.reversed() {
            guard let frame = layout.frames[key] else { continue }
            let rect = frame.rect.offsetBy(dx: m, dy: m)
            if rect.insetBy(dx: -6, dy: -6).contains(pt) {
                guard let id = key else {
                    // Virtual root tapped
                    multiSelected.removeAll()
                    selectNodeInstant(nil)
                    return
                }
                if let source = arrowSourceID {
                    arrowSourceID = nil
                    if id != source {
                        Haptics.selection(enabled: app.preferences.enableHaptics)
                        let rel = MindMapRelation(fromNodeID: source, toNodeID: id, label: "关联", color: .orange)
                        store.upsertRelation(rel)
                        editingRelation = rel
                    }
                    return
                }

                #if os(macOS)
                // Cmd+Click on macOS toggles multi-selection for boundary / summary / batch card actions
                if NSEvent.modifierFlags.contains(.command) {
                    editing = nil
                    noteEditing = nil
                    if multiSelected.isEmpty, let prev = selected, prev != id {
                        multiSelected.insert(prev)
                    }
                    if multiSelected.contains(id) {
                        multiSelected.remove(id)
                    } else {
                        multiSelected.insert(id)
                    }
                    selected = multiSelected.first
                    return
                }
                #endif

                multiSelected.removeAll()

                // Recall Self-Test Mode: tapping a non-root node reveals/re-hides its content immediately!
                if store.isRecallMode, frame.depth > 0 {
                    selectNodeInstant(id)
                    Haptics.softTap(enabled: app.preferences.enableHaptics)
                    store.toggleRecallReveal(id)
                    return
                }

                let wasAlreadySelected = (selected == id)
                let now = Date.timeIntervalSinceReferenceDate
                let isFastDoubleTap = (lastTappedID == id && (now - lastTapTimestamp) < 0.45)
                lastTappedID = id
                lastTapTimestamp = now

                if !wasAlreadySelected {
                    selectNodeInstant(id)
                } else {
                    Haptics.softTap(enabled: app.preferences.enableHaptics)
                }

                if wasAlreadySelected || isFastDoubleTap {
                    if let node = store.tree[id], node.hasNote, pt.y > rect.minY + min(rect.height * 0.52, 42) {
                        beginInlineNoteEditing(id)
                    } else {
                        beginEditing(id)
                    }
                }
                return
            }
        }

        // 3. Empty canvas tap: commit active inline editors and clear single & multi-selection
        lastTappedID = nil
        multiSelected.removeAll()
        selectNodeInstant(nil)
    }

    private func jumpFromMinimap(to canvasPoint: CGPoint, in layout: MindMapLayout.Result, proxy: ScrollViewProxy) {
        let m = MindMapCanvas.margin
        var bestKey: RowID? = nil
        var bestDist = CGFloat.greatestFiniteMagnitude
        var foundAny = false

        for key in layout.order {
            guard let frame = layout.frames[key] else { continue }
            let r = frame.rect.offsetBy(dx: m, dy: m)
            let d = hypot(r.midX - canvasPoint.x, r.midY - canvasPoint.y)
            if d < bestDist {
                bestDist = d
                bestKey = key
                foundAny = true
            }
        }
        guard foundAny else { return }
        if let id = bestKey {
            if selected != id {
                Haptics.selection(enabled: app.preferences.enableHaptics)
            }
            multiSelected.removeAll()
            selected = id
            store.focusedNodeID = id
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.16)) {
                    proxy.scrollTo("n\(id)", anchor: .center)
                }
            }
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                proxy.scrollTo("root", anchor: .center)
            }
        }
    }

    private func selectNodeInstant(_ id: RowID?) {
        if editing != nil && editing != id {
            initialEditSeed = nil
            editing = nil
        }
        if noteEditing != nil && noteEditing != id {
            noteEditing = nil
        }
        let changed = (selected != id)
        selected = id
        if editing == nil && noteEditing == nil && !store.isSearchingMap {
            focused = true
        }
        if let id {
            if changed {
                Haptics.selection(enabled: app.preferences.enableHaptics)
            }
            store.focusedNodeID = id
            if store.viewMode == .split { store.focus(id) }
        }
    }

    private func toggleInlineTitleEditing(_ id: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        if editing == id {
            initialEditSeed = nil
            editing = nil
            focused = true
        } else {
            beginEditing(id)
        }
    }

    private func toggleInlineNoteEditing(_ id: RowID) {
        Haptics.softTap(enabled: app.preferences.enableHaptics)
        if noteEditing == id {
            noteEditing = nil
            focused = true
        } else {
            beginInlineNoteEditing(id)
        }
    }

    private func beginInlineNoteEditing(_ id: RowID) {
        guard store.tree[id] != nil else { return }
        arrowSourceID = nil
        isBoxSelecting = false
        multiSelected.removeAll()
        initialEditSeed = nil
        editing = nil
        selected = id
        store.focusedNodeID = id
        focused = false
        noteEditing = id
    }

    private func commitInlineNoteEdit(_ id: RowID, _ newNote: String, _ typedChars: Int) {
        store.setNote(id, newNote, precountedTypedChars: typedChars)
        if noteEditing == id {
            noteEditing = nil
        }
        if editing == nil && !store.isSearchingMap {
            focused = true
        }
    }

    private func beginEditing(_ id: RowID?, seed: String? = nil) {
        guard let id, store.tree[id] != nil else { return }
        arrowSourceID = nil
        isBoxSelecting = false
        multiSelected.removeAll()
        noteEditing = nil
        selected = id
        store.focusedNodeID = id
        initialEditSeed = seed
        focused = false
        editing = id
    }

    private func commitEdit(_ id: RowID, _ newText: String, _ typedChars: Int) {
        store.setContent(id, newText, precountedTypedChars: typedChars)
        initialEditSeed = nil
        if editing == id {
            editing = nil
        }
        if noteEditing == nil && !store.isSearchingMap {
            focused = true
        }
    }

    // MARK: Floating Overlays (Search Bar, Recall Banner, Mode Banner & Zoom Pill)

    private func mapSearchOverlay(matches: [RowID], isDarkCanvas: Bool) -> some View {
        let count = matches.count
        let currentIndex = count == 0 ? 0 : min(store.mapSearchIndex + 1, count)
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField("搜索导图节点或备注…", text: $store.mapSearchQuery)
                .textFieldStyle(.plain)
                .font(.callout)
                .frame(minWidth: 130, maxWidth: 220)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    store.stepSearchMatch(1)
                }

            if !store.mapSearchQuery.isEmpty {
                Text("\(currentIndex)/\(count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(count == 0 ? Color.red : Color.secondary)
            }

            Button {
                store.stepSearchMatch(-1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.bold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
            .help("上一个匹配")

            Button {
                store.stepSearchMatch(1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
            .help("下一个匹配")

            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.isSearchingMap = false
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("关闭搜索")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .nativeGlassSurface(in: Capsule(), interactive: true, overDarkCanvas: isDarkCanvas)
    }

    private func recallModeBanner(isDarkCanvas: Bool) -> some View {
        let total = store.recallTotalNodeCount
        let revealed = min(store.revealedRecallNodes.count, total)
        return HStack(spacing: 10) {
            Image(systemName: "eye.slash.fill")
                .font(.caption.weight(.bold))
            Text("背诵自测 · 已揭晓 \(revealed)/\(total)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()

            Divider().frame(height: 12)

            Button("全部揭晓") {
                store.revealAllRecallNodes()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)

            Button("重新遮盖") {
                store.maskAllRecallNodes()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)

            Button("退出") {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.isRecallMode = false
                }
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .nativeGlassSurface(in: Capsule(), interactive: true, overDarkCanvas: isDarkCanvas)
    }

    private func activeModeBanner(isDarkCanvas: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: arrowSourceID != nil ? "point.topleft.down.curvedto.point.bottomright.up" : "selection.pin.in.out")
                .font(.caption.weight(.bold))
                .foregroundStyle(arrowSourceID != nil ? .orange : MindMapCanvas.selectionSkyBlue)
            Text(arrowSourceID != nil ? "请点击目标节点创建箭头引用" : "拖拽蓝色选框圈选多个节点（松开后可添加外框/概要或批量制卡）")
                .font(.caption.weight(.semibold))
            Button("取消") {
                arrowSourceID = nil
                isBoxSelecting = false
                marqueeStart = nil
                marqueeCurrent = nil
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .nativeGlassSurface(in: Capsule(), interactive: false, overDarkCanvas: isDarkCanvas)
    }

    private func floatingZoomPill(viewportSize: CGSize, naturalSize: CGSize, isDarkCanvas: Bool) -> some View {
        HStack(spacing: 2) {
            Button { zoom(1 / 1.2) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 28)
                    .contentShape(Circle())
            }
            .keyboardShortcut("-", modifiers: .command)
            .help("缩小画布 (⌘-)")

            Button {
                resetZoom()
            } label: {
                Text("\(Int((scale * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.85))
                    .frame(minWidth: 38, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut("0", modifiers: .command)
            .help("重置 100% 缩放 (⌘0)")

            Button { zoom(1.2) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 28)
                    .contentShape(Circle())
            }
            .keyboardShortcut("=", modifiers: .command)
            .help("放大画布 (⌘+)")

            Divider().frame(height: 12)

            Button {
                fitToViewport(viewportSize: viewportSize, naturalSize: naturalSize)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .frame(width: 26, height: 28)
                    .contentShape(Circle())
            }
            .help("一键适应屏幕完整显示全部节点")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .nativeGlassSurface(in: Capsule(), interactive: true, overDarkCanvas: isDarkCanvas)
    }

    private var rootTitle: String {
        if let h = store.hoisted, let n = store.tree[h] {
            let t = ClozeRenderer.plainText(n.content)
            return t.isEmpty ? "未命名" : t
        }
        return store.title.isEmpty ? "未命名导图" : store.title
    }

    /// Supports zooming down to `4%` (`0.04`) so 3,000+ node mind maps fit completely without clipping.
    private func clamp(_ s: CGFloat) -> CGFloat { min(max(s, 0.04), 3.0) }

    private func zoom(_ factor: CGFloat) {
        withAnimation(.easeOut(duration: 0.14)) { scale = clamp(scale * factor) }
        baseScale = scale
    }

    private func resetZoom() {
        withAnimation(.easeOut(duration: 0.14)) { scale = 1 }
        baseScale = 1
    }

    private func fitToViewport(viewportSize: CGSize, naturalSize: CGSize) {
        let usableW = max(viewportSize.width - 28, 80)
        let usableH = max(viewportSize.height - 36, 80)
        withAnimation(.easeOut(duration: 0.18)) {
            scale = clamp(min(usableW / max(naturalSize.width, 1), usableH / max(naturalSize.height, 1), 1.15))
        }
        baseScale = scale
    }

    // MARK: Marquee & Grouping Helpers

    private var marqueeRect: CGRect? {
        guard let s = marqueeStart, let c = marqueeCurrent else { return nil }
        return CGRect(
            x: min(s.x, c.x),
            y: min(s.y, c.y),
            width: abs(c.x - s.x),
            height: abs(c.y - s.y)
        )
    }

    private func marqueeSelectedNodes(in layout: MindMapLayout.Result) -> Set<RowID> {
        guard isBoxSelecting, let rect = marqueeRect, rect.width > 4 || rect.height > 4 else { return [] }
        let m = MindMapCanvas.margin
        var hits = Set<RowID>()
        for key in layout.order {
            guard let id = key, let frame = layout.frames[key] else { continue }
            if frame.rect.offsetBy(dx: m, dy: m).intersects(rect) {
                hits.insert(id)
            }
        }
        return hits
    }

    private func createGroupForSelectedNodes(_ nodeIDs: [RowID], kind: MindMapGroup.Kind) {
        guard !nodeIDs.isEmpty else { return }
        let group = MindMapGroup(
            nodeIDs: nodeIDs,
            includeSubtrees: false,
            title: kind == .summary ? "概要描述" : "外框描述",
            color: kind == .summary ? .purple : .blue,
            kind: kind
        )
        store.upsertGroup(group)
        multiSelected.removeAll()
        editingGroup = group
    }

    private func createBranchGroup(for id: RowID) {
        let group = MindMapGroup(
            nodeIDs: [id],
            includeSubtrees: true,
            title: "外框描述",
            color: .blue,
            kind: .boundary
        )
        store.upsertGroup(group)
        editingGroup = group
    }

    private func createSummaryBrace(for id: RowID) {
        let targets = store.tree.hasChildren(id) ? store.tree.children(of: id) : [id]
        let group = MindMapGroup(
            nodeIDs: targets.isEmpty ? [id] : targets,
            includeSubtrees: true,
            title: "概要描述",
            color: .purple,
            kind: .summary
        )
        store.upsertGroup(group)
        editingGroup = group
    }

    // MARK: Export (PNG / Vector PDF) & Native Share

    private func makeExportCanvas(layout: MindMapLayout.Result) -> MindMapCanvas {
        MindMapCanvas(
            tree: store.tree,
            root: store.hoisted,
            rootTitle: rootTitle,
            structure: store.mapStructure,
            theme: store.mapTheme,
            edgeStyle: store.mapEdge,
            uniformWidth: store.mapUniformWidth,
            compact: store.mapCompact,
            relations: store.mapRelations,
            groups: store.mapGroups,
            mastery: store.mastery,
            heatmap: store.heatmap,
            showGrid: false,
            precomputedLayout: layout,
            visibleCanvasRect: nil
        )
    }

    private func renderPNGData(layout: MindMapLayout.Result) -> Data? {
        let renderer = ImageRenderer(content: makeExportCanvas(layout: layout))
        let naturalMax = max(
            layout.bounds.width + MindMapCanvas.margin * 2,
            layout.bounds.height + MindMapCanvas.margin * 2,
            1
        )
        renderer.scale = min(2.0, max(0.35, 12_000.0 / naturalMax))
        #if os(macOS)
        return renderer.nsImage.flatMap { image -> Data? in
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .png, properties: [:])
        }
        #else
        return renderer.uiImage?.pngData()
        #endif
    }

    private func renderVectorPDFData(layout: MindMapLayout.Result) -> Data? {
        let renderer = ImageRenderer(content: makeExportCanvas(layout: layout))
        let pdfData = NSMutableData()
        renderer.render { size, renderInContext in
            var mediaBox = CGRect(
                origin: .zero,
                size: CGSize(width: max(size.width, 100), height: max(size.height, 100))
            )
            guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
                  let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return }
            pdfContext.beginPDFPage(nil)
            renderInContext(pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
        }
        return pdfData.length > 0 ? (pdfData as Data) : nil
    }

    private func exportPNG(layout: MindMapLayout.Result) {
        guard let data = renderPNGData(layout: layout) else { return }
        exportContentType = .png
        exportFilename = "\(TransferController.sanitize(rootTitle)).png"
        exportDocument = BinaryExportDocument(data: data)
        isExporting = true
    }

    private func exportPDF(layout: MindMapLayout.Result) {
        guard let data = renderVectorPDFData(layout: layout) else { return }
        exportContentType = .pdf
        exportFilename = "\(TransferController.sanitize(rootTitle)).pdf"
        exportDocument = BinaryExportDocument(data: data)
        isExporting = true
    }

    private func sharePNG(layout: MindMapLayout.Result) {
        guard let data = renderPNGData(layout: layout) else { return }
        let safeName = TransferController.sanitize(rootTitle)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).png")
        do {
            try data.write(to: url, options: .atomic)
            store.sharedPNGURL = url
            #if os(iOS)
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
               var top = scene.keyWindow?.rootViewController {
                while let presented = top.presentedViewController { top = presented }
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                if let pop = activity.popoverPresentationController {
                    pop.sourceView = top.view
                    pop.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
                }
                top.present(activity, animated: true)
            }
            #elseif os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            #endif
        } catch {
            store.reportError(error)
        }
    }

    private func legend(isDarkCanvas: Bool) -> some View {
        HStack(spacing: 12) {
            ForEach([MasteryLevel.fresh, .learning, .weak, .mastered], id: \.self) { level in
                HStack(spacing: 4) {
                    Circle().fill(level.color).frame(width: 7, height: 7)
                    Text(level.label).font(.caption2)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .nativeGlassSurface(in: Capsule(), interactive: false, overDarkCanvas: isDarkCanvas)
    }

    // MARK: Keyboard Navigation

    private func handleKey(_ press: KeyPress, layout: MindMapLayout.Result) -> KeyPress.Result {
        if isSearchFieldFocused {
            if press.key == .escape {
                isSearchFieldFocused = false
                store.isSearchingMap = false
                focused = true
                return .handled
            }
            return .ignored
        }
        if editing != nil || noteEditing != nil {
            if press.key == .escape {
                editing = nil
                noteEditing = nil
                focused = true
                return .handled
            }
            return .ignored
        }
        if press.key == .escape, (arrowSourceID != nil || isBoxSelecting || !multiSelected.isEmpty || store.isSearchingMap || store.isRecallMode) {
            arrowSourceID = nil
            isBoxSelecting = false
            marqueeStart = nil
            marqueeCurrent = nil
            multiSelected.removeAll()
            if store.isSearchingMap { store.isSearchingMap = false }
            else if store.isRecallMode { store.isRecallMode = false }
            return .handled
        }
        let target = selected
        let command = press.modifiers.contains(.command)

        if command {
            let lower = press.characters.lowercased()
            if lower == "z" {
                if press.modifiers.contains(.shift) {
                    store.redo()
                } else {
                    store.undo()
                }
                return .handled
            }
            if lower == "f" {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.isSearchingMap.toggle()
                }
                return .handled
            }
            if lower == "k", let t = target {
                store.toggleBranchCard(t)
                return .handled
            }
            if press.characters == ".", let t = target {
                store.toggleCollapsed(t)
                return .handled
            }
        }

        switch press.key {
        case .tab:
            store.insertChild(of: target ?? store.hoisted)
            return .handled
        case .return:
            if command, let t = target { store.toggleDone(ids: [t]); return .handled }
            if press.modifiers.contains(.shift), let t = target { toggleInlineNoteEditing(t); return .handled }
            if let t = target { store.insertSibling(after: t) } else { store.insertChild(of: store.hoisted) }
            return .handled
        case .space:
            if store.isRecallMode, let t = target {
                store.toggleRecallReveal(t)
                return .handled
            }
            beginEditing(target)
            return .handled
        case .delete, .deleteForward:
            if multiSelected.count > 1 {
                store.deleteMany(Array(multiSelected))
                multiSelected.removeAll()
                selected = nil
                store.focusedNodeID = nil
            } else if let t = target {
                let parent = store.tree.parent(of: t)
                store.delete(t)
                selected = parent
                store.focusedNodeID = parent
            }
            return .handled
        case .leftArrow:
            if let t = target { selected = horizontalNeighbour(of: t, towardsRight: false, layout: layout) }
            return .handled
        case .rightArrow:
            if let t = target { selected = horizontalNeighbour(of: t, towardsRight: true, layout: layout) }
            else { selected = store.tree.children(of: store.hoisted).first }
            return .handled
        case .upArrow:
            if let t = target { selected = store.tree.previousSibling(of: t) ?? t }
            return .handled
        case .downArrow:
            if let t = target { selected = store.tree.nextSibling(of: t) ?? t }
            return .handled
        case .escape:
            multiSelected.removeAll()
            selected = nil
            return .handled
        default:
            if let t = target,
               !command,
               !press.modifiers.contains(.control),
               !press.modifiers.contains(.option),
               !press.characters.isEmpty,
               press.characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
                beginEditing(t, seed: press.characters)
                return .handled
            }
            break
        }
        return .ignored
    }

    private func horizontalNeighbour(of id: RowID, towardsRight: Bool, layout: MindMapLayout.Result) -> RowID {
        let direction = layout.frames[id]?.direction ?? .right
        let towardsChildren = direction == .left ? !towardsRight : towardsRight
        if towardsChildren {
            if store.tree[id]?.isCollapsed == true { return id }
            return store.tree.children(of: id).first ?? id
        }
        return store.tree.parent(of: id) ?? id
    }
}

// MARK: - Interactive Bird's-Eye Corner Minimap

private struct MindMapMinimapView: View {
    let layout: MindMapLayout.Result
    let naturalSize: CGSize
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
        let m = MindMapCanvas.margin

        Canvas { ctx, _ in
            for key in layout.order {
                guard let frame = layout.frames[key] else { continue }
                let r = frame.rect.offsetBy(dx: m, dy: m)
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

// MARK: - XMind Relation & Group Editor Sheets

private struct RelationEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var relation: MindMapRelation
    let onSave: (MindMapRelation) -> Void
    let onDelete: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("箭头文字标注") {
                    TextField("例如：因果、引用、对比…", text: $relation.label)
                }
                Section("箭头颜色") {
                    HStack(spacing: 10) {
                        ForEach(NodeColor.allCases, id: \.self) { c in
                            Button {
                                relation.color = c
                            } label: {
                                Circle()
                                    .fill(c.color)
                                    .frame(width: 26, height: 26)
                                    .overlay {
                                        if relation.color == c {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("弧度方向") {
                    Slider(value: $relation.curvature, in: -0.55...0.55, step: 0.05)
                }
                Section {
                    Button("删除此箭头引用", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑箭头引用")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储") {
                        onSave(relation)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 300)
        #endif
    }
}

private struct GroupEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var group: MindMapGroup
    let onSave: (MindMapGroup) -> Void
    let onDelete: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("标注样式") {
                    Picker("样式", selection: $group.kind) {
                        ForEach(MindMapGroup.Kind.allCases, id: \.self) { kind in
                            Text(kind == .summary ? "大括号概要" : "虚线外框").tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section(group.kind == .summary ? "概要总结标题" : "外框分组标题") {
                    TextField(group.kind == .summary ? "例如：三大定律总结、核心结论…" : "例如：核心考点、第一阶段…", text: $group.title)
                }
                Section("标注颜色") {
                    HStack(spacing: 10) {
                        ForEach(NodeColor.allCases, id: \.self) { c in
                            Button {
                                group.color = c
                            } label: {
                                Circle()
                                    .fill(c.color)
                                    .frame(width: 26, height: 26)
                                    .overlay {
                                        if group.color == c {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Toggle("包含所选节点的全部下属子分支", isOn: $group.includeSubtrees)
                }
                Section {
                    Button(group.kind == .summary ? "删除此大括号概要" : "删除此外框标注", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(group.kind == .summary ? "编辑大括号概要" : "编辑外框打组")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储") {
                        onSave(group)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 330)
        #endif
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
