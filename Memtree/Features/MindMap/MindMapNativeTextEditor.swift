import Foundation
import MindAnkiCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Native first-responder text editor (`NSTextView` on macOS, `UITextView` on iOS)
/// built specifically for inline Mind Map node & note writing with full CJK IME
/// candidate window support (`hasMarkedText()` / `markedTextRange`).
@MainActor
struct MindMapNativeTextEditor {
    @Binding var text: String
    var placeholder: String
    var fontSize: CGFloat
    var isBold: Bool
    var isSemibold: Bool
    var isItalic: Bool
    var textColor: Color
    /// `true` for node title (`Return` commits, `Shift+Return` inserts newline);
    /// `false` for inline note (`Return` inserts newline, `Cmd+Return` commits).
    var commitsOnReturn: Bool
    var initialSeed: String?
    var maxHeight: CGFloat = 132
    var autoFocus: Bool = true
    var selectsAllOnDoubleTap: Bool = true
    var onTypedDelta: (Int) -> Void
    var onCommit: () -> Void
    var onCancel: () -> Void
    var onSwitchToNote: (() -> Void)? = nil
    var onDeleteAtStart: (() -> Void)? = nil
    var onSelectionChange: ((NSRange) -> Void)? = nil
    var onFocusChange: ((Bool) -> Void)? = nil

    private var platformFont: PlatformFont {
        let weight: PlatformFont.Weight = isBold ? .bold : (isSemibold ? .semibold : .regular)
        let base = PlatformFont.systemFont(ofSize: max(fontSize, 11), weight: weight)
        guard isItalic else { return base }
        #if os(macOS)
        let desc = base.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: desc, size: max(fontSize, 11)) ?? base
        #else
        guard let desc = base.fontDescriptor.withSymbolicTraits(.traitItalic) else { return base }
        return UIFont(descriptor: desc, size: max(fontSize, 11))
        #endif
    }

    private var platformTextColor: PlatformColor {
        PlatformColor(textColor)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: MindMapNativeTextEditor
        var isSynchronizing = false
        var didAutoFocus = false
        var lastCommittedText: String
        var lastMeasuredHeight: CGFloat = 0
        var lastHadNonEmptySelection = false

        init(_ parent: MindMapNativeTextEditor) {
            self.parent = parent
            self.lastCommittedText = parent.text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
}

#if os(macOS)

final class MindMapInlineNSTextView: NSTextView {
    var placeholderString: String = ""
    var isPasting = false
    var selectsAllOnDoubleClick = true
    var onWindowAttached: (() -> Void)?
    var onDeleteAtStart: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onWindowAttached?()
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let range = selectedRange()
        if !hasMarkedText(), range.location == 0, range.length == 0, let handler = onDeleteAtStart {
            handler()
            return
        }
        super.deleteBackward(sender)
    }

    override func mouseDown(with event: NSEvent) {
        if selectsAllOnDoubleClick, event.clickCount >= 2, !hasMarkedText() {
            window?.makeFirstResponder(self)
            let fullLen = (string as NSString).length
            setSelectedRange(NSRange(location: 0, length: fullLen))
            return
        }
        super.mouseDown(with: event)
    }

    override func paste(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        super.paste(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        super.pasteAsPlainText(sender)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, !hasMarkedText(), !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
            let x = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0)
            let y = textContainerInset.height
            NSString(string: placeholderString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
        }
    }
}

extension MindMapNativeTextEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> MindMapInlineNSTextView {
        let view = MindMapInlineNSTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.clipsToBounds = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.font = platformFont
        view.textColor = platformTextColor
        view.insertionPointColor = platformTextColor
        view.placeholderString = placeholder
        view.typingAttributes = [
            .font: platformFont,
            .foregroundColor: platformTextColor,
        ]
        view.string = text
        view.selectsAllOnDoubleClick = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let coordinator = context.coordinator
        view.onWindowAttached = { [weak view, weak coordinator] in
            guard let view, let coordinator, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
            DispatchQueue.main.async {
                guard let window = view.window, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
                coordinator.didAutoFocus = true
                window.makeFirstResponder(view)
                if let seed = coordinator.parent.initialSeed, !seed.isEmpty {
                    let end = (view.string as NSString).length
                    view.setSelectedRange(NSRange(location: end, length: 0))
                    view.insertText(seed, replacementRange: NSRange(location: end, length: 0))
                } else {
                    let len = (view.string as NSString).length
                    view.setSelectedRange(NSRange(location: len, length: 0))
                }
            }
        }
        return view
    }

    func updateNSView(_ view: MindMapInlineNSTextView, context: Context) {
        context.coordinator.parent = self
        view.placeholderString = placeholder
        view.selectsAllOnDoubleClick = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        let targetFont = platformFont
        let targetColor = platformTextColor
        if view.font != targetFont || view.textColor != targetColor {
            view.font = targetFont
            view.textColor = targetColor
            view.insertionPointColor = targetColor
            view.typingAttributes = [
                .font: targetFont,
                .foregroundColor: targetColor,
            ]
            view.invalidateIntrinsicContentSize()
        }
        // Never touch `view.string` while CJK IME marked text composition is active!
        if !view.hasMarkedText(), view.string != text {
            context.coordinator.isSynchronizing = true
            let sel = view.selectedRange()
            view.string = text
            let safeLoc = min(sel.location, (text as NSString).length)
            view.setSelectedRange(NSRange(location: safeLoc, length: 0))
            context.coordinator.lastCommittedText = text
            context.coordinator.isSynchronizing = false
            view.needsDisplay = true
        }
        if autoFocus, !context.coordinator.didAutoFocus, let window = view.window {
            context.coordinator.didAutoFocus = true
            DispatchQueue.main.async {
                window.makeFirstResponder(view)
                let len = (view.string as NSString).length
                view.setSelectedRange(NSRange(location: len, length: 0))
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MindMapInlineNSTextView, context: Context) -> CGSize? {
        let width = max(proposal.width ?? 180, 60)
        guard let lm = nsView.layoutManager, let tc = nsView.textContainer else { return nil }
        tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let lineHeight = lm.defaultLineHeight(for: nsView.font ?? platformFont)
        let rawHeight = max(used.height, lineHeight) + nsView.textContainerInset.height * 2 + 2
        let clampedHeight = min(ceil(rawHeight), max(maxHeight, lineHeight + 6))
        return CGSize(width: width, height: clampedHeight)
    }
}

extension MindMapNativeTextEditor.Coordinator: NSTextViewDelegate {
    func textDidBeginEditing(_ notification: Notification) {
        parent.onFocusChange?(true)
    }

    func textDidEndEditing(_ notification: Notification) {
        parent.onFocusChange?(false)
    }

    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? MindMapInlineNSTextView, !isSynchronizing else { return }
        let wasEmpty = lastCommittedText.isEmpty
        let isNowEmpty = view.string.isEmpty
        if wasEmpty != isNowEmpty {
            view.needsDisplay = true
        }
        // Only invalidate SwiftUI layout when rendered text height actually changes (line wrap / Enter),
        // avoiding full overlay re-layout on every single keystroke.
        if let lm = view.layoutManager, let tc = view.textContainer {
            let usedH = ceil(lm.usedRect(for: tc).height)
            if abs(usedH - lastMeasuredHeight) > 1.5 {
                lastMeasuredHeight = usedH
                view.invalidateIntrinsicContentSize()
            }
        }
        // Wait until IME candidate selection finishes before syncing/counting committed text!
        guard !view.hasMarkedText() else { return }
        let updated = view.string
        if !view.isPasting {
            let delta = EditCharacterCounter.typedDelta(from: lastCommittedText, to: updated)
            if delta > 0 { parent.onTypedDelta(delta) }
        }
        lastCommittedText = updated
        parent.text = updated
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = notification.object as? NSTextView, !isSynchronizing else { return }
        let range = view.selectedRange()
        let hasSelection = range.length > 0
        if hasSelection || lastHadNonEmptySelection {
            lastHadNonEmptySelection = hasSelection
            parent.onSelectionChange?(range)
        }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // If IME composition is active (e.g. Pinyin candidate window), let AppKit / NSTextInputClient handle keys!
        if textView.hasMarkedText() {
            return false
        }
        let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            if flags.contains(.command) {
                parent.text = textView.string
                parent.onCommit()
                return true
            }
            if flags.contains(.shift) || flags.contains(.option) {
                if parent.commitsOnReturn, flags.contains(.shift), let onSwitchToNote = parent.onSwitchToNote {
                    parent.text = textView.string
                    onSwitchToNote()
                    return true
                }
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            if parent.commitsOnReturn {
                parent.text = textView.string
                parent.onCommit()
                return true
            }
            return false
        case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            return false
        case #selector(NSResponder.cancelOperation(_:)):
            parent.onCancel()
            return true
        default:
            return false
        }
    }
}

#else

// MARK: - iOS / iPadOS (UITextView)

final class MindMapInlineUITextView: UITextView, UIGestureRecognizerDelegate {
    let placeholderLabel = UILabel()
    var isPasting = false
    var selectsAllOnDoubleTap = true
    var onWindowAttached: (() -> Void)?
    var onAccessoryDone: (() -> Void)?
    var onAccessorySwitchNote: (() -> Void)?
    var onDeleteAtStart: (() -> Void)?

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
        ])
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTapSelectAll))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func deleteBackward() {
        if markedTextRange == nil, selectedRange.location == 0, selectedRange.length == 0, let handler = onDeleteAtStart {
            handler()
            return
        }
        super.deleteBackward()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func handleDoubleTapSelectAll() {
        guard selectsAllOnDoubleTap, markedTextRange == nil else { return }
        let fullLen = ((text ?? "") as NSString).length
        selectedRange = NSRange(location: 0, length: fullLen)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.markedTextRange == nil else { return }
            let len = ((self.text ?? "") as NSString).length
            self.selectedRange = NSRange(location: 0, length: len)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            onWindowAttached?()
        }
    }

    override func paste(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        super.paste(sender)
    }

    func refreshPlaceholder() {
        placeholderLabel.isHidden = !text.isEmpty || markedTextRange != nil
    }
}

extension MindMapNativeTextEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> MindMapInlineUITextView {
        let view = MindMapInlineUITextView(frame: .zero, textContainer: nil)
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .default
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.returnKeyType = commitsOnReturn ? .done : .default
        view.font = platformFont
        view.textColor = platformTextColor
        view.tintColor = platformTextColor
        view.text = text
        view.selectsAllOnDoubleTap = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = platformFont
        view.refreshPlaceholder()
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.inputAccessoryView = nil

        let coordinator = context.coordinator

        view.onWindowAttached = { [weak view, weak coordinator] in
            guard let view, let coordinator, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
            DispatchQueue.main.async {
                guard view.window != nil, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
                coordinator.didAutoFocus = true
                _ = view.becomeFirstResponder()
                if let seed = coordinator.parent.initialSeed, !seed.isEmpty {
                    view.insertText(seed)
                } else {
                    let len = (view.text as NSString).length
                    view.selectedRange = NSRange(location: len, length: 0)
                }
            }
        }
        return view
    }

    func updateUIView(_ view: MindMapInlineUITextView, context: Context) {
        context.coordinator.parent = self
        view.placeholderLabel.text = placeholder
        view.selectsAllOnDoubleTap = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        let targetFont = platformFont
        let targetColor = platformTextColor
        if view.font != targetFont || view.textColor != targetColor {
            view.font = targetFont
            view.textColor = targetColor
            view.tintColor = targetColor
            view.placeholderLabel.font = targetFont
            view.invalidateIntrinsicContentSize()
        }
        if view.markedTextRange == nil, view.text != text {
            context.coordinator.isSynchronizing = true
            let sel = view.selectedRange
            view.text = text
            let safeLoc = min(sel.location, (text as NSString).length)
            view.selectedRange = NSRange(location: safeLoc, length: 0)
            context.coordinator.lastCommittedText = text
            view.refreshPlaceholder()
            context.coordinator.isSynchronizing = false
        }
        if autoFocus, !context.coordinator.didAutoFocus, view.window != nil {
            context.coordinator.didAutoFocus = true
            DispatchQueue.main.async {
                _ = view.becomeFirstResponder()
                let len = (view.text as NSString).length
                view.selectedRange = NSRange(location: len, length: 0)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MindMapInlineUITextView, context: Context) -> CGSize? {
        let width = max(proposal.width ?? 180, 60)
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let rawHeight = ceil(max(measured.height, platformFont.lineHeight + 4))
        let cap = max(maxHeight, platformFont.lineHeight + 8)
        let needsScroll = rawHeight > cap
        if uiView.isScrollEnabled != needsScroll {
            uiView.isScrollEnabled = needsScroll
        }
        return CGSize(width: width, height: min(rawHeight, cap))
    }
}

extension MindMapNativeTextEditor.Coordinator: UITextViewDelegate {
    func textViewDidBeginEditing(_ textView: UITextView) {
        parent.onFocusChange?(true)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        parent.onFocusChange?(false)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // Never intercept Return while Chinese/CJK IME composition (`markedTextRange`) is active!
        guard textView.markedTextRange == nil else { return true }
        if text == "\n", parent.commitsOnReturn {
            parent.text = textView.text
            parent.onCommit()
            return false
        }
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        guard let view = textView as? MindMapInlineUITextView, !isSynchronizing else { return }
        view.refreshPlaceholder()
        let width = max(view.bounds.width, 120)
        let measuredH = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        if abs(measuredH - lastMeasuredHeight) > 1.5 {
            lastMeasuredHeight = measuredH
            view.invalidateIntrinsicContentSize()
        }
        guard view.markedTextRange == nil else { return }
        let updated = view.text ?? ""
        if !view.isPasting {
            let delta = EditCharacterCounter.typedDelta(from: lastCommittedText, to: updated)
            if delta > 0 { parent.onTypedDelta(delta) }
        }
        lastCommittedText = updated
        parent.text = updated
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isSynchronizing else { return }
        let range = textView.selectedRange
        let hasSelection = range.length > 0
        if hasSelection || lastHadNonEmptySelection {
            lastHadNonEmptySelection = hasSelection
            parent.onSelectionChange?(range)
        }
    }
}

#endif
