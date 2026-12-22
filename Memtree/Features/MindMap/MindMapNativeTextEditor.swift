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
    var onTypedDelta: (Int) -> Void
    var onCommit: () -> Void
    var onCancel: () -> Void
    var onSwitchToNote: (() -> Void)? = nil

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

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onWindowAttached?()
        }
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
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let coordinator = context.coordinator
        view.onWindowAttached = { [weak view, weak coordinator] in
            guard let view, let coordinator, !coordinator.didAutoFocus else { return }
            DispatchQueue.main.async {
                guard let window = view.window, !coordinator.didAutoFocus else { return }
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
        if !context.coordinator.didAutoFocus, let window = view.window {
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
    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? MindMapInlineNSTextView, !isSynchronizing else { return }
        view.needsDisplay = true
        view.invalidateIntrinsicContentSize()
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

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func handleDoubleTapSelectAll() {
        guard selectsAllOnDoubleTap, markedTextRange == nil else { return }
        let applyFullSelection = { [weak self] in
            guard let self, self.markedTextRange == nil else { return }
            let fullLen = ((self.text ?? "") as NSString).length
            self.selectedRange = NSRange(location: 0, length: fullLen)
        }
        applyFullSelection()
        DispatchQueue.main.async(execute: applyFullSelection)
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

    func installInputToolbar(isNote: Bool) {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        let switchItem = UIBarButtonItem(
            title: isNote ? "编辑标题" : "编辑备注",
            style: .plain,
            target: self,
            action: #selector(handleSwitchTapped)
        )
        let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let doneItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(handleDoneTapped)
        )
        bar.items = onAccessorySwitchNote != nil ? [switchItem, flex, doneItem] : [flex, doneItem]
        bar.sizeToFit()
        inputAccessoryView = bar
    }

    @objc private func handleDoneTapped() {
        onAccessoryDone?()
    }

    @objc private func handleSwitchTapped() {
        onAccessorySwitchNote?()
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
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = platformFont
        view.refreshPlaceholder()
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let coordinator = context.coordinator
        view.onAccessoryDone = { [weak view, weak coordinator] in
            guard let view, let coordinator else { return }
            coordinator.parent.text = view.text
            coordinator.parent.onCommit()
        }
        if onSwitchToNote != nil {
            view.onAccessorySwitchNote = { [weak view, weak coordinator] in
                guard let view, let coordinator else { return }
                coordinator.parent.text = view.text
                coordinator.parent.onSwitchToNote?()
            }
        }
        view.installInputToolbar(isNote: !commitsOnReturn)

        view.onWindowAttached = { [weak view, weak coordinator] in
            guard let view, let coordinator, !coordinator.didAutoFocus else { return }
            DispatchQueue.main.async {
                guard view.window != nil, !coordinator.didAutoFocus else { return }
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
        if !context.coordinator.didAutoFocus, view.window != nil {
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
        view.invalidateIntrinsicContentSize()
        guard view.markedTextRange == nil else { return }
        let updated = view.text ?? ""
        if !view.isPasting {
            let delta = EditCharacterCounter.typedDelta(from: lastCommittedText, to: updated)
            if delta > 0 { parent.onTypedDelta(delta) }
        }
        lastCommittedText = updated
        parent.text = updated
    }
}

#endif
