#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import MindAnkiModels
@testable import MindAnkiSync
import Testing

@Suite("v0.28.0 Bugfix & Polish Regression Tests")
struct V0280BugfixRegressionTests {

    @Test("InlineRichText supports italic, underline, strikethrough, custom highlight color, and clearFormatting")
    func extendedInlineRichTextStyles() {
        let base = "核心概念详解"
        let italic = InlineRichText.applyStyle(.italic, to: base, utf16Range: NSRange(location: 0, length: 4)).newText
        #expect(italic == "<i>核心概念</i>详解")
        let italicSpans = InlineRichText.parse(italic)
        #expect(italicSpans.count == 2)
        #expect(italicSpans[0].isItalic && italicSpans[0].text == "核心概念")

        let underlined = InlineRichText.applyStyle(.underline, to: base, utf16Range: NSRange(location: 0, length: 4)).newText
        let uSpans = InlineRichText.parse(underlined)
        #expect(uSpans.first?.isUnderline == true && uSpans.first?.text == "核心概念")

        let struck = InlineRichText.applyStyle(.strikethrough, to: base, utf16Range: NSRange(location: 4, length: 2)).newText
        let sSpans = InlineRichText.parse(struck)
        #expect(sSpans.last?.isStrike == true && sSpans.last?.text == "详解")

        let bgStyled = InlineRichText.applyStyle(.highlightColor(0x3FA56B), to: base, utf16Range: NSRange(location: 0, length: 4)).newText
        let bgSpans = InlineRichText.parse(bgStyled)
        #expect(bgSpans.first?.isHighlight == true)
        #expect(bgSpans.first?.highlightHexColor == 0x3FA56B)
        #expect(InlineRichText.plainDisplayText(bgStyled) == base)

        let cleared = InlineRichText.applyStyle(.clearFormatting, to: bgStyled, utf16Range: nil).newText
        #expect(cleared == base)
    }

    @Test("Focal zoom and GPU overscan snapshot transform preserve exact screen anchor with zero drift")
    func focalZoomAndSnapshotZeroDrift() {
        var scale: Double = 1.0
        var tx: Double = 142.5
        var ty: Double = -68.25

        let snapScale = scale
        let snapTX = tx
        let snapTY = ty
        let overscan = 110.0

        let focalX = 273.0
        let focalY = 418.0
        let stageAnchorX = (focalX - tx) / scale
        let stageAnchorY = (focalY - ty) / scale

        // Arbitrary test stage point to verify GPU snapshot transform vs direct camera projection
        let sampleStageX = 412.75
        let sampleStageY = 189.5
        let bakedU = overscan + snapTX + sampleStageX * snapScale
        let bakedV = overscan + snapTY + sampleStageY * snapScale

        // Apply 30 zoom-in steps followed by 30 symmetric zoom-out steps using exp(+m) / exp(-m)
        for i in 0..<60 {
            let step = (i < 30) ? exp(0.035) : exp(-0.035)
            let nextScale = min(max(scale * step, 0.05), 3.0)
            let ratio = nextScale / scale
            tx = focalX - (focalX - tx) * ratio
            ty = focalY - (focalY - ty) * ratio
            scale = nextScale

            // 1. Focal anchor screen coordinate must remain invariant (< 1e-9)
            let curFocalX = tx + stageAnchorX * scale
            let curFocalY = ty + stageAnchorY * scale
            #expect(abs(curFocalX - focalX) < 1e-9)
            #expect(abs(curFocalY - focalY) < 1e-9)

            // 2. GPU topLeading scaleEffect + offset must match direct stageToScreen (< 1e-9)
            let gpuRatio = scale / snapScale
            let gpuDX = tx - gpuRatio * (snapTX + overscan)
            let gpuDY = ty - gpuRatio * (snapTY + overscan)
            let gpuScreenX = gpuRatio * bakedU + gpuDX
            let gpuScreenY = gpuRatio * bakedV + gpuDY
            let directScreenX = tx + sampleStageX * scale
            let directScreenY = ty + sampleStageY * scale
            #expect(abs(gpuScreenX - directScreenX) < 1e-9)
            #expect(abs(gpuScreenY - directScreenY) < 1e-9)
        }

        // After 30 symmetric zoom-in + 30 zoom-out steps, scale/tx/ty return to exact initial values!
        #expect(abs(scale - snapScale) < 1e-9)
        #expect(abs(tx - snapTX) < 1e-9)
        #expect(abs(ty - snapTY) < 1e-9)
    }
}
