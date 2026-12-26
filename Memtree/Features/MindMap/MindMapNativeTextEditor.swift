import Foundation
import MindAnkiCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Native WYSIWYG first-responder rich-text editor (`NSTextView` on macOS, `UITextView` on iOS)
/// built for inline Mind Map node, note, and Review card editing with live `NSAttributedString`
/// formatting (zero raw markup tags), CJK IME safety, paste sanitization, and keyboard shortcuts.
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
    /// `nil` allows unrestricted vertical growth so full multi-paragraph notes never clip.
    var maxHeight: CGFloat? = 132
    var lineSpacing: CGFloat = 0
    var isDark: Bool = false
    var isNoteEditor: Bool = false
    var autoFocus: Bool = true
    var selectsAllOnDoubleTap: Bool = true
    var onTypedDelta: (Int) -> Void
    var onCommit: () -> Void
    var onCancel: () -> Void
    var onSwitchToNote: (() -> Void)? = nil
    var onDeleteAtStart: (() -> Void)? = nil
    var onSelectionChange: ((NSRange) -> Void)? = nil
    var onFocusChange: ((Bool) -> Void)? = nil

    fileprivate var platformFont: PlatformFont {
        WYSIWYGRichTextCodec.font(size: fontSize, bold: isBold, semibold: isSemibold, italic: isItalic)
    }

    fileprivate var platformTextColor: PlatformColor {
        PlatformColor(textColor)
    }

    fileprivate struct StyleSignature: Equatable {
        let fontSize10: Int
        let isBold: Bool
        let isSemibold: Bool
        let isItalic: Bool
        let lineSpacing10: Int
        let isDark: Bool
    }

    fileprivate var styleSignature: StyleSignature {
        StyleSignature(
            fontSize10: Int((fontSize * 10).rounded()),
            isBold: isBold,
            isSemibold: isSemibold,
            isItalic: isItalic,
            lineSpacing10: Int((lineSpacing * 10).rounded()),
            isDark: isDark
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: MindMapNativeTextEditor
        var isSynchronizing = false
        var didAutoFocus = false
        var lastSyncedMarkup: String
        var lastPlainText: String
        var lastStyleSignature: StyleSignature
        var lastMeasuredHeight: CGFloat = 0
        var lastHadNonEmptySelection = false

        init(_ parent: MindMapNativeTextEditor) {
            self.parent = parent
            self.lastSyncedMarkup = parent.text
            self.lastPlainText = InlineRichText.plainDisplayText(parent.text)
            self.lastStyleSignature = parent.styleSignature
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
    var onKeyboardFormatCommand: ((WYSIWYGFormatCommand) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onWindowAttached?()
        } else {
            ActiveWYSIWYGEditorController.shared.unregister(editor: self)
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

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command && key == "b" {
            onKeyboardFormatCommand?(.bold)
            return true
        }
        if flags == .command && key == "i" {
            onKeyboardFormatCommand?(.italic)
            return true
        }
        if flags == .command && key == "u" {
            onKeyboardFormatCommand?(.underline)
            return true
        }
        if flags == [.command, .shift] && key == "x" {
            onKeyboardFormatCommand?(.strikethrough)
            return true
        }
        if flags == .command && key == "\\" {
            onKeyboardFormatCommand?(.clearFormatting)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Sanitizes external rich paste (strips web/PDF font sizes & random background fills).
    override func paste(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        super.pasteAsPlainText(sender)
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
        view.isRichText = true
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
        view.selectsAllOnDoubleClick = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let baseAttrs = WYSIWYGRichTextCodec.baseAttributes(
            fontSize: fontSize,
            baseBold: isBold,
            baseSemibold: isSemibold,
            baseItalic: isItalic,
            baseColor: platformTextColor,
            lineSpacing: lineSpacing
        )
        view.typingAttributes = baseAttrs
        let attr = WYSIWYGRichTextCodec.attributedString(
            fromMarkup: text,
            fontSize: fontSize,
            baseBold: isBold,
            baseSemibold: isSemibold,
            baseItalic: isItalic,
            baseColor: platformTextColor,
            lineSpacing: lineSpacing,
            isDark: isDark
        )
        view.textStorage?.setAttributedString(attr)

        let coordinator = context.coordinator
        view.onKeyboardFormatCommand = { [weak view, weak coordinator] cmd in
            guard let view, let coordinator else { return }
            _ = coordinator.applyFormatCommand(cmd, to: view)
        }
        view.onWindowAttached = { [weak view, weak coordinator] in
            guard let view, let coordinator, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
            DispatchQueue.main.async {
                guard let window = view.window, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
                coordinator.didAutoFocus = true
                window.makeFirstResponder(view)
                coordinator.registerAsActiveEditor(view)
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
        let coordinator = context.coordinator
        coordinator.parent = self
        view.placeholderString = placeholder
        view.selectsAllOnDoubleClick = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        let targetFont = platformFont
        let targetColor = platformTextColor
        let currentSig = styleSignature
        let styleChanged = (coordinator.lastStyleSignature != currentSig)

        if styleChanged || view.textColor != targetColor {
            coordinator.lastStyleSignature = currentSig
            view.font = targetFont
            view.textColor = targetColor
            view.insertionPointColor = targetColor
            if !view.hasMarkedText() {
                coordinator.isSynchronizing = true
                let sel = view.selectedRange()
                let rebuilt = WYSIWYGRichTextCodec.attributedString(
                    fromMarkup: text,
                    fontSize: fontSize,
                    baseBold: isBold,
                    baseSemibold: isSemibold,
                    baseItalic: isItalic,
                    baseColor: targetColor,
                    lineSpacing: lineSpacing,
                    isDark: isDark
                )
                view.textStorage?.setAttributedString(rebuilt)
                let safeLoc = min(sel.location, (view.string as NSString).length)
                let safeLen = min(sel.length, (view.string as NSString).length - safeLoc)
                view.setSelectedRange(NSRange(location: safeLoc, length: safeLen))
                view.typingAttributes = WYSIWYGRichTextCodec.baseAttributes(
                    fontSize: fontSize,
                    baseBold: isBold,
                    baseSemibold: isSemibold,
                    baseItalic: isItalic,
                    baseColor: targetColor,
                    lineSpacing: lineSpacing
                )
                coordinator.lastSyncedMarkup = text
                coordinator.lastPlainText = view.string
                coordinator.isSynchronizing = false
                view.invalidateIntrinsicContentSize()
            }
        } else if !view.hasMarkedText(), text != coordinator.lastSyncedMarkup {
            coordinator.isSynchronizing = true
            let sel = view.selectedRange()
            let rebuilt = WYSIWYGRichTextCodec.attributedString(
                fromMarkup: text,
                fontSize: fontSize,
                baseBold: isBold,
                baseSemibold: isSemibold,
                baseItalic: isItalic,
                baseColor: targetColor,
                lineSpacing: lineSpacing,
                isDark: isDark
            )
            view.textStorage?.setAttributedString(rebuilt)
            let safeLoc = min(sel.location, (view.string as NSString).length)
            view.setSelectedRange(NSRange(location: safeLoc, length: 0))
            coordinator.lastSyncedMarkup = text
            coordinator.lastPlainText = view.string
            coordinator.isSynchronizing = false
            view.invalidateIntrinsicContentSize()
            view.needsDisplay = true
        }

        if autoFocus, !coordinator.didAutoFocus, let window = view.window {
            coordinator.didAutoFocus = true
            DispatchQueue.main.async {
                window.makeFirstResponder(view)
                coordinator.registerAsActiveEditor(view)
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
        let lineHeight = lm.defaultLineHeight(for: nsView.font ?? platformFont) + lineSpacing
        let rawHeight = max(used.height, lineHeight) + nsView.textContainerInset.height * 2 + 4
        if let maxHeight {
            return CGSize(width: width, height: min(ceil(rawHeight), max(maxHeight, lineHeight + 6)))
        }
        return CGSize(width: width, height: ceil(rawHeight))
    }
}

extension MindMapNativeTextEditor.Coordinator: NSTextViewDelegate {
    func registerAsActiveEditor(_ view: MindMapInlineNSTextView) {
        let storage = view.textStorage ?? NSTextStorage()
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: storage,
            typingAttributes: view.typingAttributes,
            selectedRange: view.selectedRange()
        )
        ActiveWYSIWYGEditorController.shared.register(
            editor: view,
            isNote: parent.isNoteEditor,
            format: fmt,
            hasSelection: view.selectedRange().length > 0
        ) { [weak self, weak view] cmd in
            guard let self, let view else { return false }
            return self.applyFormatCommand(cmd, to: view)
        }
    }

    @discardableResult
    func applyFormatCommand(_ command: WYSIWYGFormatCommand, to view: MindMapInlineNSTextView) -> Bool {
        guard let storage = view.textStorage else { return false }
        guard !view.hasMarkedText() else { return false }
        isSynchronizing = true
        var typing = view.typingAttributes
        let newRange = WYSIWYGRichTextCodec.apply(
            command: command,
            to: storage,
            typingAttributes: &typing,
            selectedRange: view.selectedRange(),
            fontSize: parent.fontSize,
            baseBold: parent.isBold,
            baseSemibold: parent.isSemibold,
            baseItalic: parent.isItalic,
            baseColor: parent.platformTextColor,
            lineSpacing: parent.lineSpacing,
            isDark: parent.isDark
        )
        view.typingAttributes = typing
        view.setSelectedRange(newRange)
        let serialized = WYSIWYGRichTextCodec.markup(from: storage)
        lastSyncedMarkup = serialized
        lastPlainText = view.string
        parent.text = serialized
        isSynchronizing = false
        view.invalidateIntrinsicContentSize()
        view.needsDisplay = true
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: storage,
            typingAttributes: view.typingAttributes,
            selectedRange: newRange
        )
        ActiveWYSIWYGEditorController.shared.updateState(editor: view, format: fmt, hasSelection: newRange.length > 0)
        parent.onSelectionChange?(newRange)
        return true
    }

    func textDidBeginEditing(_ notification: Notification) {
        if let view = notification.object as? MindMapInlineNSTextView {
            registerAsActiveEditor(view)
        }
        parent.onFocusChange?(true)
    }

    func textDidEndEditing(_ notification: Notification) {
        if let view = notification.object as? MindMapInlineNSTextView {
            ActiveWYSIWYGEditorController.shared.unregister(editor: view)
        }
        parent.onFocusChange?(false)
    }

    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? MindMapInlineNSTextView, !isSynchronizing else { return }
        let wasEmpty = lastPlainText.isEmpty
        let isNowEmpty = view.string.isEmpty
        if wasEmpty != isNowEmpty {
            view.needsDisplay = true
        }
        if let lm = view.layoutManager, let tc = view.textContainer {
            let usedH = ceil(lm.usedRect(for: tc).height)
            if abs(usedH - lastMeasuredHeight) > 1.5 {
                lastMeasuredHeight = usedH
                view.invalidateIntrinsicContentSize()
            }
        }
        guard !view.hasMarkedText() else { return }
        let currentPlain = view.string
        if !view.isPasting {
            let delta = EditCharacterCounter.typedDelta(from: lastPlainText, to: currentPlain)
            if delta > 0 { parent.onTypedDelta(delta) }
        }
        lastPlainText = currentPlain
        let serialized = view.textStorage.map { WYSIWYGRichTextCodec.markup(from: $0) } ?? currentPlain
        lastSyncedMarkup = serialized
        parent.text = serialized
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = notification.object as? MindMapInlineNSTextView, !isSynchronizing else { return }
        let range = view.selectedRange()
        let hasSelection = range.length > 0
        if let storage = view.textStorage {
            let fmt = WYSIWYGRichTextCodec.activeFormat(
                in: storage,
                typingAttributes: view.typingAttributes,
                selectedRange: range
            )
            ActiveWYSIWYGEditorController.shared.updateState(editor: view, format: fmt, hasSelection: hasSelection)
        }
        if hasSelection || lastHadNonEmptySelection {
            lastHadNonEmptySelection = hasSelection
            parent.onSelectionChange?(range)
        }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() {
            return false
        }
        let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            let serialized = textView.textStorage.map { WYSIWYGRichTextCodec.markup(from: $0) } ?? textView.string
            if flags.contains(.command) {
                lastSyncedMarkup = serialized
                parent.text = serialized
                parent.onCommit()
                return true
            }
            if flags.contains(.shift) || flags.contains(.option) {
                if parent.commitsOnReturn, flags.contains(.shift), let onSwitchToNote = parent.onSwitchToNote {
                    lastSyncedMarkup = serialized
                    parent.text = serialized
                    onSwitchToNote()
                    return true
                }
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            if parent.commitsOnReturn {
                lastSyncedMarkup = serialized
                parent.text = serialized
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
    var onKeyboardFormatCommand: ((WYSIWYGFormatCommand) -> Void)?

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

    override var keyCommands: [UIKeyCommand]? {
        var cmds = super.keyCommands ?? []
        cmds.append(contentsOf: [
            UIKeyCommand(input: "b", modifierFlags: .command, action: #selector(handleCmdBold)),
            UIKeyCommand(input: "i", modifierFlags: .command, action: #selector(handleCmdItalic)),
            UIKeyCommand(input: "u", modifierFlags: .command, action: #selector(handleCmdUnderline)),
            UIKeyCommand(input: "x", modifierFlags: [.command, .shift], action: #selector(handleCmdStrike)),
            UIKeyCommand(input: "\\", modifierFlags: .command, action: #selector(handleCmdClear)),
        ])
        return cmds
    }

    @objc private func handleCmdBold() { onKeyboardFormatCommand?(.bold) }
    @objc private func handleCmdItalic() { onKeyboardFormatCommand?(.italic) }
    @objc private func handleCmdUnderline() { onKeyboardFormatCommand?(.underline) }
    @objc private func handleCmdStrike() { onKeyboardFormatCommand?(.strikethrough) }
    @objc private func handleCmdClear() { onKeyboardFormatCommand?(.clearFormatting) }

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
        } else {
            ActiveWYSIWYGEditorController.shared.unregister(editor: self)
        }
    }

    /// Sanitizes external rich paste from web/PDF into clean plain text inheriting current editor typography.
    override func paste(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        if let plain = UIPasteboard.general.string {
            insertText(plain)
        } else {
            super.paste(sender)
        }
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
        view.allowsEditingTextAttributes = true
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
        view.selectsAllOnDoubleTap = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = platformFont
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.inputAccessoryView = nil

        let baseAttrs = WYSIWYGRichTextCodec.baseAttributes(
            fontSize: fontSize,
            baseBold: isBold,
            baseSemibold: isSemibold,
            baseItalic: isItalic,
            baseColor: platformTextColor,
            lineSpacing: lineSpacing
        )
        view.typingAttributes = baseAttrs
        let attr = WYSIWYGRichTextCodec.attributedString(
            fromMarkup: text,
            fontSize: fontSize,
            baseBold: isBold,
            baseSemibold: isSemibold,
            baseItalic: isItalic,
            baseColor: platformTextColor,
            lineSpacing: lineSpacing,
            isDark: isDark
        )
        view.attributedText = attr
        view.refreshPlaceholder()

        let coordinator = context.coordinator
        view.onKeyboardFormatCommand = { [weak view, weak coordinator] cmd in
            guard let view, let coordinator else { return }
            _ = coordinator.applyFormatCommand(cmd, to: view)
        }
        view.onWindowAttached = { [weak view, weak coordinator] in
            guard let view, let coordinator, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
            DispatchQueue.main.async {
                guard view.window != nil, coordinator.parent.autoFocus, !coordinator.didAutoFocus else { return }
                coordinator.didAutoFocus = true
                _ = view.becomeFirstResponder()
                coordinator.registerAsActiveEditor(view)
                if let seed = coordinator.parent.initialSeed, !seed.isEmpty {
                    view.insertText(seed)
                } else {
                    let len = ((view.text ?? "") as NSString).length
                    view.selectedRange = NSRange(location: len, length: 0)
                }
            }
        }
        return view
    }

    func updateUIView(_ view: MindMapInlineUITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.placeholderLabel.text = placeholder
        view.selectsAllOnDoubleTap = selectsAllOnDoubleTap
        view.onDeleteAtStart = onDeleteAtStart
        let targetFont = platformFont
        let targetColor = platformTextColor
        let currentSig = styleSignature
        let styleChanged = (coordinator.lastStyleSignature != currentSig)

        if styleChanged || view.textColor != targetColor {
            coordinator.lastStyleSignature = currentSig
            view.font = targetFont
            view.textColor = targetColor
            view.tintColor = targetColor
            view.placeholderLabel.font = targetFont
            if view.markedTextRange == nil {
                coordinator.isSynchronizing = true
                let sel = view.selectedRange
                let rebuilt = WYSIWYGRichTextCodec.attributedString(
                    fromMarkup: text,
                    fontSize: fontSize,
                    baseBold: isBold,
                    baseSemibold: isSemibold,
                    baseItalic: isItalic,
                    baseColor: targetColor,
                    lineSpacing: lineSpacing,
                    isDark: isDark
                )
                view.attributedText = rebuilt
                let safeLoc = min(sel.location, ((view.text ?? "") as NSString).length)
                let safeLen = min(sel.length, ((view.text ?? "") as NSString).length - safeLoc)
                view.selectedRange = NSRange(location: safeLoc, length: safeLen)
                view.typingAttributes = WYSIWYGRichTextCodec.baseAttributes(
                    fontSize: fontSize,
                    baseBold: isBold,
                    baseSemibold: isSemibold,
                    baseItalic: isItalic,
                    baseColor: targetColor,
                    lineSpacing: lineSpacing
                )
                coordinator.lastSyncedMarkup = text
                coordinator.lastPlainText = view.text ?? ""
                view.refreshPlaceholder()
                coordinator.isSynchronizing = false
                view.invalidateIntrinsicContentSize()
            }
        } else if view.markedTextRange == nil, text != coordinator.lastSyncedMarkup {
            coordinator.isSynchronizing = true
            let sel = view.selectedRange
            let rebuilt = WYSIWYGRichTextCodec.attributedString(
                fromMarkup: text,
                fontSize: fontSize,
                baseBold: isBold,
                baseSemibold: isSemibold,
                baseItalic: isItalic,
                baseColor: targetColor,
                lineSpacing: lineSpacing,
                isDark: isDark
            )
            view.attributedText = rebuilt
            let safeLoc = min(sel.location, ((view.text ?? "") as NSString).length)
            view.selectedRange = NSRange(location: safeLoc, length: 0)
            coordinator.lastSyncedMarkup = text
            coordinator.lastPlainText = view.text ?? ""
            view.refreshPlaceholder()
            coordinator.isSynchronizing = false
            view.invalidateIntrinsicContentSize()
        }

        if autoFocus, !coordinator.didAutoFocus, view.window != nil {
            coordinator.didAutoFocus = true
            DispatchQueue.main.async {
                _ = view.becomeFirstResponder()
                coordinator.registerAsActiveEditor(view)
                let len = ((view.text ?? "") as NSString).length
                view.selectedRange = NSRange(location: len, length: 0)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MindMapInlineUITextView, context: Context) -> CGSize? {
        let width = max(proposal.width ?? 180, 60)
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let rawHeight = ceil(max(measured.height, platformFont.lineHeight + lineSpacing + 4))
        if let maxHeight {
            let cap = max(maxHeight, platformFont.lineHeight + 8)
            let needsScroll = rawHeight > cap
            if uiView.isScrollEnabled != needsScroll {
                uiView.isScrollEnabled = needsScroll
            }
            return CGSize(width: width, height: min(rawHeight, cap))
        }
        if uiView.isScrollEnabled {
            uiView.isScrollEnabled = false
        }
        return CGSize(width: width, height: rawHeight)
    }
}

extension MindMapNativeTextEditor.Coordinator: UITextViewDelegate {
    func registerAsActiveEditor(_ view: MindMapInlineUITextView) {
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: view.textStorage,
            typingAttributes: view.typingAttributes,
            selectedRange: view.selectedRange
        )
        ActiveWYSIWYGEditorController.shared.register(
            editor: view,
            isNote: parent.isNoteEditor,
            format: fmt,
            hasSelection: view.selectedRange.length > 0
        ) { [weak self, weak view] cmd in
            guard let self, let view else { return false }
            return self.applyFormatCommand(cmd, to: view)
        }
    }

    @discardableResult
    func applyFormatCommand(_ command: WYSIWYGFormatCommand, to view: MindMapInlineUITextView) -> Bool {
        guard view.markedTextRange == nil else { return false }
        isSynchronizing = true
        var typing = view.typingAttributes
        let newRange = WYSIWYGRichTextCodec.apply(
            command: command,
            to: view.textStorage,
            typingAttributes: &typing,
            selectedRange: view.selectedRange,
            fontSize: parent.fontSize,
            baseBold: parent.isBold,
            baseSemibold: parent.isSemibold,
            baseItalic: parent.isItalic,
            baseColor: parent.platformTextColor,
            lineSpacing: parent.lineSpacing,
            isDark: parent.isDark
        )
        view.typingAttributes = typing
        view.selectedRange = newRange
        let serialized = WYSIWYGRichTextCodec.markup(from: view.textStorage)
        lastSyncedMarkup = serialized
        lastPlainText = view.text ?? ""
        parent.text = serialized
        view.refreshPlaceholder()
        isSynchronizing = false
        view.invalidateIntrinsicContentSize()
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: view.textStorage,
            typingAttributes: view.typingAttributes,
            selectedRange: newRange
        )
        ActiveWYSIWYGEditorController.shared.updateState(editor: view, format: fmt, hasSelection: newRange.length > 0)
        parent.onSelectionChange?(newRange)
        return true
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        if let view = textView as? MindMapInlineUITextView {
            registerAsActiveEditor(view)
        }
        parent.onFocusChange?(true)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        if let view = textView as? MindMapInlineUITextView {
            ActiveWYSIWYGEditorController.shared.unregister(editor: view)
        }
        parent.onFocusChange?(false)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard textView.markedTextRange == nil else { return true }
        if text == "\n", parent.commitsOnReturn {
            let serialized = WYSIWYGRichTextCodec.markup(from: textView.textStorage)
            lastSyncedMarkup = serialized
            parent.text = serialized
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
        let currentPlain = view.text ?? ""
        if !view.isPasting {
            let delta = EditCharacterCounter.typedDelta(from: lastPlainText, to: currentPlain)
            if delta > 0 { parent.onTypedDelta(delta) }
        }
        lastPlainText = currentPlain
        let serialized = WYSIWYGRichTextCodec.markup(from: view.textStorage)
        lastSyncedMarkup = serialized
        parent.text = serialized
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard let view = textView as? MindMapInlineUITextView, !isSynchronizing else { return }
        let range = view.selectedRange
        let hasSelection = range.length > 0
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: view.textStorage,
            typingAttributes: view.typingAttributes,
            selectedRange: range
        )
        ActiveWYSIWYGEditorController.shared.updateState(editor: view, format: fmt, hasSelection: hasSelection)
        if hasSelection || lastHadNonEmptySelection {
            lastHadNonEmptySelection = hasSelection
            parent.onSelectionChange?(range)
        }
    }
}

#endif
