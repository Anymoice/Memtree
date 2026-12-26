import Foundation
import MindAnkiCore
import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

/// Intents emitted by a row editor. Offsets are UTF-16 (NSRange space).
struct OutlineEditorCallbacks {
    var onChange: (_ text: String, _ isPaste: Bool, _ hadIME: Bool) -> Void = { _, _, _ in }
    /// Return in the content editor: text split at the caret.
    var onReturn: (_ head: String, _ tail: String) -> Void = { _, _ in }
    /// Shift+Return: open / close the note editor.
    var onToggleNote: () -> Void = {}
    var onIndent: (_ caret: Int) -> Void = { _ in }
    var onOutdent: (_ caret: Int) -> Void = { _ in }
    /// Backspace with the caret at offset 0 and no selection.
    var onBackspaceAtStart: (_ isEmpty: Bool) -> Void = { _ in }
    var onArrowUp: () -> Void = {}
    var onArrowDown: () -> Void = {}
    var onMove: (_ direction: OutlineRepository.Direction, _ caret: Int) -> Void = { _, _ in }
    var onToggleQA: () -> Void = {}
    /// Returns the rewritten text and the new caret, or nil when the selection can't be wrapped.
    var onCloze: (_ text: String, _ selection: NSRange, _ sameCard: Bool) -> (String, Int)? = { _, _, _ in nil }
    var onToggleCollapse: () -> Void = {}
    var onHoist: () -> Void = {}
    var onFocusChange: (Bool) -> Void = { _ in }
    var onEscape: () -> Void = {}
}

/// Node-level formatting applied to the whole content editor.
struct NodeAppearance: Equatable {
    var heading = 0
    var textStyle: NodeTextStyle = []
    var textColor: NodeColor?
    var highlight: NodeColor?
    var isDone = false

    static let plain = NodeAppearance()

    init() {}

    init(node: OutlineNode) {
        heading = node.heading
        textStyle = node.textStyle
        textColor = node.textColor
        highlight = node.highlight
        isDone = node.isDone
    }
}

/// WYSIWYG typography & attributed-string builder for Outliner titles and notes (`v0.30.0`).
@MainActor
enum OutlineTextStyler {
    static func fontSize(note: Bool, title: Bool = false, appearance: NodeAppearance = .plain) -> CGFloat {
        #if os(macOS)
        let size: CGFloat = title ? 22 : (note ? 12.5 : 14.5)
        #else
        let size: CGFloat = title ? 24 : (note ? 14 : 16.5)
        #endif
        let a = note ? NodeAppearance.plain : appearance
        return size + NodeHeading.sizeBoost(a.heading)
    }

    static func lineSpacing(note: Bool) -> CGFloat {
        note ? 5.0 : 3.0
    }

    static func font(note: Bool, title: Bool = false, appearance: NodeAppearance = .plain) -> PlatformFont {
        let a = note ? NodeAppearance.plain : appearance
        let boosted = fontSize(note: note, title: title, appearance: a)
        let isBold = title || a.textStyle.contains(.bold)
        let isSemibold = !isBold && a.heading > 0
        return WYSIWYGRichTextCodec.font(
            size: boosted,
            bold: isBold,
            semibold: isSemibold,
            italic: a.textStyle.contains(.italic)
        )
    }

    static var textColor: PlatformColor {
        #if os(macOS)
        .labelColor
        #else
        .label
        #endif
    }

    static var secondaryColor: PlatformColor {
        #if os(macOS)
        .secondaryLabelColor
        #else
        .secondaryLabel
        #endif
    }

    static func resolvedBaseColor(note: Bool, appearance: NodeAppearance) -> PlatformColor {
        let a = note ? NodeAppearance.plain : appearance
        var color: PlatformColor = note ? secondaryColor : (a.textColor.map { PlatformColor($0.color) } ?? textColor)
        if a.isDone { color = color.withAlphaComponent(0.5) }
        return color
    }

    static func baseAttributes(note: Bool, title: Bool = false, appearance: NodeAppearance = .plain) -> [NSAttributedString.Key: Any] {
        let a = note ? NodeAppearance.plain : appearance
        let size = fontSize(note: note, title: title, appearance: a)
        let isBold = title || a.textStyle.contains(.bold)
        let isSemibold = !isBold && a.heading > 0
        return WYSIWYGRichTextCodec.baseAttributes(
            fontSize: size,
            baseBold: isBold,
            baseSemibold: isSemibold,
            baseItalic: a.textStyle.contains(.italic),
            baseUnderline: a.textStyle.contains(.underline),
            baseStrike: a.textStyle.contains(.strikethrough) || a.isDone,
            baseColor: resolvedBaseColor(note: note, appearance: a),
            baseBackground: a.highlight.map { PlatformColor($0.highlightColor) },
            lineSpacing: lineSpacing(note: note)
        )
    }

    static func attributedString(
        fromMarkup raw: String,
        note: Bool,
        title: Bool = false,
        appearance: NodeAppearance = .plain,
        isDark: Bool
    ) -> NSMutableAttributedString {
        let a = note ? NodeAppearance.plain : appearance
        let size = fontSize(note: note, title: title, appearance: a)
        let isBold = title || a.textStyle.contains(.bold)
        let isSemibold = !isBold && a.heading > 0
        return WYSIWYGRichTextCodec.attributedString(
            fromMarkup: raw,
            fontSize: size,
            baseBold: isBold,
            baseSemibold: isSemibold,
            baseItalic: a.textStyle.contains(.italic),
            baseUnderline: a.textStyle.contains(.underline),
            baseStrike: a.textStyle.contains(.strikethrough) || a.isDone,
            baseColor: resolvedBaseColor(note: note, appearance: a),
            baseBackground: a.highlight.map { PlatformColor($0.highlightColor) },
            lineSpacing: lineSpacing(note: note),
            isDark: isDark
        )
    }
}

// MARK: - Shared representable state

@MainActor
struct OutlineTextEditor {
    let nodeID: RowID
    let text: String
    var isNote = false
    var isTitle = false
    var isDark = false
    var placeholder: String = ""
    var appearance: NodeAppearance = .plain
    var focusRequest: FocusRequest?
    var callbacks: OutlineEditorCallbacks

    @MainActor
    final class Coordinator: NSObject {
        var parent: OutlineTextEditor
        var lastFocusToken: UUID?
        var isApplyingModel = false
        var wasComposingIME = false
        var lastSyncedMarkup: String
        var lastIsDark: Bool

        init(_ parent: OutlineTextEditor) {
            self.parent = parent
            self.lastSyncedMarkup = parent.text
            self.lastIsDark = parent.isDark
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Whether `request` targets this editor and hasn't been handled yet.
    func pendingFocus(_ coordinator: Coordinator) -> FocusRequest? {
        guard let req = focusRequest, req.nodeID == nodeID, req.editNote == isNote,
              coordinator.lastFocusToken != req.token else { return nil }
        coordinator.lastFocusToken = req.token
        return req
    }

    static func caretOffset(_ caret: CaretPosition, in text: String) -> Int {
        let length = (text as NSString).length
        switch caret {
        case .start: return 0
        case .end: return length
        case .offset(let o): return min(max(o, 0), length)
        }
    }
}

#if os(macOS)

// MARK: - macOS (NSTextView — Native WYSIWYG)

final class OutlineNSTextView: NSTextView {
    var callbacks = OutlineEditorCallbacks()
    var isNote = false
    var isTitle = false
    var nodeAppearance = NodeAppearance.plain
    var placeholder = ""
    var isPasting = false
    var pendingFocusCaret: CaretPosition?
    var onKeyboardFormatCommand: ((WYSIWYGFormatCommand) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, let caret = pendingFocusCaret {
            pendingFocusCaret = nil
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                window.makeFirstResponder(self)
                let loc = OutlineTextEditor.caretOffset(caret, in: self.string)
                self.setSelectedRange(NSRange(location: loc, length: 0))
            }
        } else if window == nil {
            ActiveWYSIWYGEditorController.shared.unregister(editor: self)
        }
    }

    /// Sanitizes external rich paste so web/PDF font sizes and backgrounds never pollute outline text.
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

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { callbacks.onFocusChange(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            ActiveWYSIWYGEditorController.shared.unregister(editor: self)
            callbacks.onFocusChange(false)
        }
        return ok
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let caret = selectedRange().location
        if flags == .command && key == "b" { onKeyboardFormatCommand?(.bold); return true }
        if flags == .command && key == "i" { onKeyboardFormatCommand?(.italic); return true }
        if flags == .command && key == "u" { onKeyboardFormatCommand?(.underline); return true }
        if flags == [.command, .shift] && key == "x" { onKeyboardFormatCommand?(.strikethrough); return true }
        if flags == .command && key == "\\" { onKeyboardFormatCommand?(.clearFormatting); return true }
        if flags == .command && key == "k" { callbacks.onToggleQA(); return true }
        if flags == [.command, .shift] && key == "c" { onKeyboardFormatCommand?(.cloze); return true }
        if flags == [.command, .option] && event.keyCode == 126 { callbacks.onMove(.up, caret); return true }
        if flags == [.command, .option] && event.keyCode == 125 { callbacks.onMove(.down, caret); return true }
        if flags == .command && key == "." { callbacks.onToggleCollapse(); return true }
        if flags == .command && key == "]" { callbacks.onHoist(); return true }
        return super.performKeyEquivalent(with: event)
    }

    var isCaretOnFirstLine: Bool { caretLineRect().minY <= 1 }

    var isCaretOnLastLine: Bool {
        guard let lm = layoutManager, let tc = textContainer else { return true }
        return caretLineRect().maxY >= lm.usedRect(for: tc).maxY - 1
    }

    private func caretLineRect() -> NSRect {
        guard let lm = layoutManager, let tc = textContainer else { return .zero }
        lm.ensureLayout(for: tc)
        let length = (string as NSString).length
        let loc = selectedRange().location
        if length == 0 { return lm.extraLineFragmentRect }
        if loc >= length {
            if string.hasSuffix("\n") { return lm.extraLineFragmentRect }
            return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: length - 1), effectiveRange: nil)
        }
        return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: loc), effectiveRange: nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, !hasMarkedText(), !placeholder.isEmpty, window?.firstResponder === self || isNote {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? OutlineTextStyler.font(note: isNote),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
            NSString(string: placeholder).draw(
                at: NSPoint(
                    x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
                    y: textContainerInset.height
                ),
                withAttributes: attrs
            )
        }
    }
}

extension OutlineTextEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> OutlineNSTextView {
        let view = OutlineNSTextView()
        view.delegate = context.coordinator
        view.isRichText = true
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
        view.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
        view.typingAttributes = OutlineTextStyler.baseAttributes(note: isNote, title: isTitle, appearance: appearance)
        view.isNote = isNote
        view.isTitle = isTitle
        view.nodeAppearance = appearance
        view.placeholder = placeholder
        view.callbacks = callbacks
        let attr = OutlineTextStyler.attributedString(
            fromMarkup: text,
            note: isNote,
            title: isTitle,
            appearance: appearance,
            isDark: isDark
        )
        view.textStorage?.setAttributedString(attr)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let coordinator = context.coordinator
        view.onKeyboardFormatCommand = { [weak view, weak coordinator] cmd in
            guard let view, let coordinator else { return }
            _ = coordinator.applyFormatCommand(cmd, to: view)
        }
        return view
    }

    func updateNSView(_ view: OutlineNSTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.callbacks = callbacks
        view.placeholder = placeholder
        let appearanceChanged = (view.nodeAppearance != appearance || coordinator.lastIsDark != isDark)
        if appearanceChanged {
            let sel = view.selectedRange()
            view.nodeAppearance = appearance
            coordinator.lastIsDark = isDark
            view.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
            view.typingAttributes = OutlineTextStyler.baseAttributes(note: isNote, title: isTitle, appearance: appearance)
            if !view.hasMarkedText() {
                coordinator.isApplyingModel = true
                let rebuilt = OutlineTextStyler.attributedString(
                    fromMarkup: text,
                    note: isNote,
                    title: isTitle,
                    appearance: appearance,
                    isDark: isDark
                )
                view.textStorage?.setAttributedString(rebuilt)
                let len = (view.string as NSString).length
                let safeLoc = min(sel.location, len)
                view.setSelectedRange(NSRange(location: safeLoc, length: min(sel.length, len - safeLoc)))
                coordinator.lastSyncedMarkup = text
                coordinator.isApplyingModel = false
            }
            view.invalidateIntrinsicContentSize()
        } else if text != coordinator.lastSyncedMarkup, !view.hasMarkedText() {
            coordinator.isApplyingModel = true
            let sel = view.selectedRange()
            let rebuilt = OutlineTextStyler.attributedString(
                fromMarkup: text,
                note: isNote,
                title: isTitle,
                appearance: appearance,
                isDark: isDark
            )
            view.textStorage?.setAttributedString(rebuilt)
            let len = (view.string as NSString).length
            view.setSelectedRange(NSRange(location: min(sel.location, len), length: 0))
            coordinator.lastSyncedMarkup = text
            coordinator.isApplyingModel = false
            view.invalidateIntrinsicContentSize()
        }

        if let req = pendingFocus(coordinator) {
            if view.window == nil {
                view.pendingFocusCaret = req.caret
            }
            Task { @MainActor in
                guard let window = view.window else {
                    view.pendingFocusCaret = req.caret
                    return
                }
                view.pendingFocusCaret = nil
                if text != coordinator.lastSyncedMarkup, !view.hasMarkedText() {
                    coordinator.isApplyingModel = true
                    let rebuilt = OutlineTextStyler.attributedString(
                        fromMarkup: text,
                        note: isNote,
                        title: isTitle,
                        appearance: appearance,
                        isDark: isDark
                    )
                    view.textStorage?.setAttributedString(rebuilt)
                    coordinator.lastSyncedMarkup = text
                    coordinator.isApplyingModel = false
                }
                window.makeFirstResponder(view)
                coordinator.registerAsActiveEditor(view)
                view.setSelectedRange(NSRange(location: Self.caretOffset(req.caret, in: view.string), length: 0))
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OutlineNSTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        guard let lm = nsView.layoutManager, let tc = nsView.textContainer else { return nil }
        tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let lineHeight = lm.defaultLineHeight(for: nsView.font ?? OutlineTextStyler.font(note: isNote))
        let height = max(used.height, lineHeight) + nsView.textContainerInset.height * 2
        return CGSize(width: width, height: ceil(height))
    }
}

extension OutlineTextEditor.Coordinator: NSTextViewDelegate {
    private var effectiveAppearance: NodeAppearance {
        parent.isNote ? .plain : parent.appearance
    }

    func registerAsActiveEditor(_ view: OutlineNSTextView) {
        let a = effectiveAppearance
        let storage = view.textStorage ?? NSTextStorage()
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: storage,
            typingAttributes: view.typingAttributes,
            selectedRange: view.selectedRange(),
            baseUnderline: a.textStyle.contains(.underline),
            baseStrike: a.textStyle.contains(.strikethrough) || a.isDone
        )
        ActiveWYSIWYGEditorController.shared.register(
            editor: view,
            isNote: parent.isNote,
            format: fmt,
            hasSelection: view.selectedRange().length > 0
        ) { [weak self, weak view] cmd in
            guard let self, let view else { return false }
            return self.applyFormatCommand(cmd, to: view)
        }
    }

    @discardableResult
    func applyFormatCommand(_ command: WYSIWYGFormatCommand, to view: OutlineNSTextView) -> Bool {
        guard let storage = view.textStorage, !view.hasMarkedText() else { return false }
        let a = effectiveAppearance
        let size = OutlineTextStyler.fontSize(note: parent.isNote, title: parent.isTitle, appearance: a)
        let baseBold = parent.isTitle || a.textStyle.contains(.bold)
        let baseSemibold = !baseBold && a.heading > 0
        let baseUnderline = a.textStyle.contains(.underline)
        let baseStrike = a.textStyle.contains(.strikethrough) || a.isDone

        isApplyingModel = true
        var typing = view.typingAttributes
        let newRange = WYSIWYGRichTextCodec.apply(
            command: command,
            to: storage,
            typingAttributes: &typing,
            selectedRange: view.selectedRange(),
            fontSize: size,
            baseBold: baseBold,
            baseSemibold: baseSemibold,
            baseItalic: a.textStyle.contains(.italic),
            baseUnderline: baseUnderline,
            baseStrike: baseStrike,
            baseColor: OutlineTextStyler.resolvedBaseColor(note: parent.isNote, appearance: a),
            baseBackground: a.highlight.map { PlatformColor($0.highlightColor) },
            lineSpacing: OutlineTextStyler.lineSpacing(note: parent.isNote),
            isDark: parent.isDark
        )
        view.typingAttributes = typing
        view.setSelectedRange(newRange)
        let serialized = WYSIWYGRichTextCodec.markup(from: storage, baseUnderline: baseUnderline, baseStrike: baseStrike)
        lastSyncedMarkup = serialized
        isApplyingModel = false
        view.invalidateIntrinsicContentSize()
        parent.callbacks.onChange(serialized, false, false)

        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: storage,
            typingAttributes: view.typingAttributes,
            selectedRange: newRange,
            baseUnderline: baseUnderline,
            baseStrike: baseStrike
        )
        ActiveWYSIWYGEditorController.shared.updateState(editor: view, format: fmt, hasSelection: newRange.length > 0)
        return true
    }

    func textDidBeginEditing(_ notification: Notification) {
        if let view = notification.object as? OutlineNSTextView {
            registerAsActiveEditor(view)
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = notification.object as? OutlineNSTextView, !isApplyingModel else { return }
        let a = effectiveAppearance
        let storage = view.textStorage ?? NSTextStorage()
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: storage,
            typingAttributes: view.typingAttributes,
            selectedRange: view.selectedRange(),
            baseUnderline: a.textStyle.contains(.underline),
            baseStrike: a.textStyle.contains(.strikethrough) || a.isDone
        )
        ActiveWYSIWYGEditorController.shared.updateState(
            editor: view,
            format: fmt,
            hasSelection: view.selectedRange().length > 0
        )
    }

    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? OutlineNSTextView, !isApplyingModel else { return }
        if view.hasMarkedText() {
            wasComposingIME = true
            return
        }
        let hadIME = wasComposingIME
        wasComposingIME = false
        view.invalidateIntrinsicContentSize()
        let a = effectiveAppearance
        let serialized = view.textStorage.map {
            WYSIWYGRichTextCodec.markup(
                from: $0,
                baseUnderline: a.textStyle.contains(.underline),
                baseStrike: a.textStyle.contains(.strikethrough) || a.isDone
            )
        } ?? view.string
        lastSyncedMarkup = serialized
        parent.callbacks.onChange(serialized, view.isPasting, hadIME)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let view = textView as? OutlineNSTextView else { return false }
        if view.hasMarkedText() { return false }
        let range = view.selectedRange()
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
        let a = effectiveAppearance
        let baseUnderline = a.textStyle.contains(.underline)
        let baseStrike = a.textStyle.contains(.strikethrough) || a.isDone

        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if shift { parent.callbacks.onToggleNote(); return true }
            if parent.isNote || parent.isTitle {
                if parent.isTitle {
                    let full = view.textStorage.map { WYSIWYGRichTextCodec.markup(from: $0, baseUnderline: baseUnderline, baseStrike: baseStrike) } ?? view.string
                    parent.callbacks.onReturn(full, "")
                    return true
                }
                return false
            }
            let storage = view.textStorage ?? NSTextStorage(string: view.string)
            let headAttr = storage.attributedSubstring(from: NSRange(location: 0, length: range.location))
            let tailStart = range.location + range.length
            let tailAttr = storage.attributedSubstring(from: NSRange(location: tailStart, length: max(0, storage.length - tailStart)))
            let head = WYSIWYGRichTextCodec.markup(from: headAttr, baseUnderline: baseUnderline, baseStrike: baseStrike)
            let tail = WYSIWYGRichTextCodec.markup(from: tailAttr, baseUnderline: baseUnderline, baseStrike: baseStrike)
            isApplyingModel = true
            storage.setAttributedString(headAttr)
            lastSyncedMarkup = head
            isApplyingModel = false
            parent.callbacks.onChange(head, false, false)
            parent.callbacks.onReturn(head, tail)
            return true
        case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if parent.isNote { return false }
            parent.callbacks.onToggleNote(); return true
        case #selector(NSResponder.insertTab(_:)):
            if parent.isTitle { return true }
            parent.callbacks.onIndent(range.location); return true
        case #selector(NSResponder.insertBacktab(_:)):
            if parent.isTitle { return true }
            parent.callbacks.onOutdent(range.location); return true
        case #selector(NSResponder.deleteBackward(_:)):
            if range.location == 0 && range.length == 0 && !parent.isTitle {
                parent.callbacks.onBackspaceAtStart(view.string.isEmpty)
                return true
            }
            return false
        case #selector(NSResponder.moveUp(_:)):
            if view.isCaretOnFirstLine { parent.callbacks.onArrowUp(); return true }
            return false
        case #selector(NSResponder.moveDown(_:)):
            if view.isCaretOnLastLine { parent.callbacks.onArrowDown(); return true }
            return false
        case #selector(NSResponder.cancelOperation(_:)):
            parent.callbacks.onEscape(); return true
        default:
            return false
        }
    }
}

#else

// MARK: - iOS / iPadOS (UITextView — Native WYSIWYG)

final class OutlineUITextView: UITextView {
    var callbacks = OutlineEditorCallbacks()
    var isNote = false
    var nodeAppearance = NodeAppearance.plain
    var isTitle = false
    var isPasting = false
    var pendingFocusCaret: CaretPosition?
    let placeholderLabel = UILabel()
    var onKeyboardFormatCommand: ((WYSIWYGFormatCommand) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, let caret = pendingFocusCaret {
            pendingFocusCaret = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                _ = self.becomeFirstResponder()
                self.selectedRange = NSRange(location: OutlineTextEditor.caretOffset(caret, in: self.text), length: 0)
            }
        } else if window == nil {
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

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func refreshPlaceholder() { placeholderLabel.isHidden = !text.isEmpty || markedTextRange != nil }

    override func deleteBackward() {
        let r = selectedRange
        if markedTextRange == nil && r.location == 0 && r.length == 0 && !isTitle {
            callbacks.onBackspaceAtStart(text.isEmpty)
            return
        }
        super.deleteBackward()
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { callbacks.onFocusChange(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            ActiveWYSIWYGEditorController.shared.unregister(editor: self)
            callbacks.onFocusChange(false)
        }
        return ok
    }

    override var keyCommands: [UIKeyCommand]? {
        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(kIndent))
        tab.wantsPriorityOverSystemBehavior = true
        let backtab = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(kOutdent))
        backtab.wantsPriorityOverSystemBehavior = true
        let up = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [.command, .alternate], action: #selector(kMoveUp))
        let down = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [.command, .alternate], action: #selector(kMoveDown))
        let qa = UIKeyCommand(title: "制卡", action: #selector(kQA), input: "k", modifierFlags: .command)
        let cloze = UIKeyCommand(title: "挖空", action: #selector(kCloze), input: "c", modifierFlags: [.command, .shift])
        let note = UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(kNote))
        let collapse = UIKeyCommand(input: ".", modifierFlags: .command, action: #selector(kCollapse))
        let cmdB = UIKeyCommand(input: "b", modifierFlags: .command, action: #selector(kBold))
        let cmdI = UIKeyCommand(input: "i", modifierFlags: .command, action: #selector(kItalic))
        let cmdU = UIKeyCommand(input: "u", modifierFlags: .command, action: #selector(kUnderline))
        let cmdX = UIKeyCommand(input: "x", modifierFlags: [.command, .shift], action: #selector(kStrike))
        let cmdClear = UIKeyCommand(input: "\\", modifierFlags: .command, action: #selector(kClear))
        for c in [up, down, qa, cloze, note, collapse, cmdB, cmdI, cmdU, cmdX, cmdClear] { c.wantsPriorityOverSystemBehavior = true }
        return [tab, backtab, up, down, qa, cloze, note, collapse, cmdB, cmdI, cmdU, cmdX, cmdClear]
    }

    @objc func kIndent() { callbacks.onIndent(selectedRange.location) }
    @objc func kOutdent() { callbacks.onOutdent(selectedRange.location) }
    @objc func kMoveUp() { callbacks.onMove(.up, selectedRange.location) }
    @objc func kMoveDown() { callbacks.onMove(.down, selectedRange.location) }
    @objc func kQA() { callbacks.onToggleQA() }
    @objc func kCloze() { onKeyboardFormatCommand?(.cloze) }
    @objc func kNote() { callbacks.onToggleNote() }
    @objc func kCollapse() { callbacks.onToggleCollapse() }
    @objc func kBold() { onKeyboardFormatCommand?(.bold) }
    @objc func kItalic() { onKeyboardFormatCommand?(.italic) }
    @objc func kUnderline() { onKeyboardFormatCommand?(.underline) }
    @objc func kStrike() { onKeyboardFormatCommand?(.strikethrough) }
    @objc func kClear() { onKeyboardFormatCommand?(.clearFormatting) }

    func installAccessoryToolbar() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
        container.backgroundColor = .clear

        let pill = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.layer.cornerRadius = 18
        pill.clipsToBounds = true
        pill.layer.borderWidth = 0.7
        pill.layer.borderColor = UIColor.label.withAlphaComponent(0.12).cgColor
        container.addSubview(pill)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.distribution = .equalSpacing
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        pill.contentView.addSubview(stack)

        func button(_ symbol: String, _ label: String, _ action: Selector, prominent: Bool = false) -> UIButton {
            var cfg = UIButton.Configuration.plain()
            cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
            cfg.baseForegroundColor = prominent ? .systemOrange : .label
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 7, bottom: 5, trailing: 7)
            let b = UIButton(configuration: cfg)
            b.accessibilityLabel = label
            b.addTarget(self, action: action, for: .touchUpInside)
            return b
        }

        let buttons: [UIButton] = [
            button("rectangle.stack.badge.plus", "制卡", #selector(kQA), prominent: true),
            button("increase.indent", "缩进", #selector(kIndent)),
            button("decrease.indent", "反缩进", #selector(kOutdent)),
            button("arrow.up", "上移", #selector(kMoveUp)),
            button("arrow.down", "下移", #selector(kMoveDown)),
            button("note.text", "备注", #selector(kNote)),
            button("rectangle.dashed", "挖空", #selector(kCloze)),
            button("keyboard.chevron.compact.down", "收起键盘", #selector(kDismiss)),
        ]
        buttons.forEach { stack.addArrangedSubview($0) }

        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            pill.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            pill.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            pill.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: pill.contentView.centerYAnchor),
        ])

        inputAccessoryView = container
    }

    @objc func kDismiss() { _ = resignFirstResponder() }
}

extension OutlineTextEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> OutlineUITextView {
        let view = OutlineUITextView(frame: .zero, textContainer: nil)
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.allowsEditingTextAttributes = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .default
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
        view.typingAttributes = OutlineTextStyler.baseAttributes(note: isNote, title: isTitle, appearance: appearance)
        view.isNote = isNote
        view.isTitle = isTitle
        view.nodeAppearance = appearance
        view.callbacks = callbacks
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
        view.attributedText = OutlineTextStyler.attributedString(
            fromMarkup: text,
            note: isNote,
            title: isTitle,
            appearance: appearance,
            isDark: isDark
        )
        view.refreshPlaceholder()
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if !isTitle { view.installAccessoryToolbar() }

        let coordinator = context.coordinator
        view.onKeyboardFormatCommand = { [weak view, weak coordinator] cmd in
            guard let view, let coordinator else { return }
            _ = coordinator.applyFormatCommand(cmd, to: view)
        }
        return view
    }

    func updateUIView(_ view: OutlineUITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.callbacks = callbacks
        view.placeholderLabel.text = placeholder
        let appearanceChanged = (view.nodeAppearance != appearance || coordinator.lastIsDark != isDark)
        if appearanceChanged {
            let selection = view.selectedRange
            view.nodeAppearance = appearance
            coordinator.lastIsDark = isDark
            view.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
            view.typingAttributes = OutlineTextStyler.baseAttributes(note: isNote, title: isTitle, appearance: appearance)
            if view.markedTextRange == nil {
                coordinator.isApplyingModel = true
                view.attributedText = OutlineTextStyler.attributedString(
                    fromMarkup: text,
                    note: isNote,
                    title: isTitle,
                    appearance: appearance,
                    isDark: isDark
                )
                let len = ((view.text ?? "") as NSString).length
                let safeLoc = min(selection.location, len)
                view.selectedRange = NSRange(location: safeLoc, length: min(selection.length, len - safeLoc))
                coordinator.lastSyncedMarkup = text
                view.refreshPlaceholder()
                coordinator.isApplyingModel = false
            }
            view.invalidateIntrinsicContentSize()
        } else if text != coordinator.lastSyncedMarkup, view.markedTextRange == nil {
            coordinator.isApplyingModel = true
            let selection = view.selectedRange
            view.attributedText = OutlineTextStyler.attributedString(
                fromMarkup: text,
                note: isNote,
                title: isTitle,
                appearance: appearance,
                isDark: isDark
            )
            let len = ((view.text ?? "") as NSString).length
            view.selectedRange = NSRange(location: min(selection.location, len), length: 0)
            coordinator.lastSyncedMarkup = text
            view.refreshPlaceholder()
            coordinator.isApplyingModel = false
            view.invalidateIntrinsicContentSize()
        }

        if let req = pendingFocus(coordinator) {
            if view.window == nil {
                view.pendingFocusCaret = req.caret
            }
            Task { @MainActor in
                guard view.window != nil else {
                    view.pendingFocusCaret = req.caret
                    return
                }
                view.pendingFocusCaret = nil
                if text != coordinator.lastSyncedMarkup, view.markedTextRange == nil {
                    coordinator.isApplyingModel = true
                    view.attributedText = OutlineTextStyler.attributedString(
                        fromMarkup: text,
                        note: isNote,
                        title: isTitle,
                        appearance: appearance,
                        isDark: isDark
                    )
                    coordinator.lastSyncedMarkup = text
                    view.refreshPlaceholder()
                    coordinator.isApplyingModel = false
                }
                _ = view.becomeFirstResponder()
                coordinator.registerAsActiveEditor(view)
                view.selectedRange = NSRange(location: Self.caretOffset(req.caret, in: view.text ?? ""), length: 0)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: OutlineUITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
}

extension OutlineTextEditor.Coordinator: UITextViewDelegate {
    private var effectiveAppearance: NodeAppearance {
        parent.isNote ? .plain : parent.appearance
    }

    func registerAsActiveEditor(_ view: OutlineUITextView) {
        let a = effectiveAppearance
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: view.textStorage,
            typingAttributes: view.typingAttributes,
            selectedRange: view.selectedRange,
            baseUnderline: a.textStyle.contains(.underline),
            baseStrike: a.textStyle.contains(.strikethrough) || a.isDone
        )
        ActiveWYSIWYGEditorController.shared.register(
            editor: view,
            isNote: parent.isNote,
            format: fmt,
            hasSelection: view.selectedRange.length > 0
        ) { [weak self, weak view] cmd in
            guard let self, let view else { return false }
            return self.applyFormatCommand(cmd, to: view)
        }
    }

    @discardableResult
    func applyFormatCommand(_ command: WYSIWYGFormatCommand, to view: OutlineUITextView) -> Bool {
        guard view.markedTextRange == nil else { return false }
        let a = effectiveAppearance
        let size = OutlineTextStyler.fontSize(note: parent.isNote, title: parent.isTitle, appearance: a)
        let baseBold = parent.isTitle || a.textStyle.contains(.bold)
        let baseSemibold = !baseBold && a.heading > 0
        let baseUnderline = a.textStyle.contains(.underline)
        let baseStrike = a.textStyle.contains(.strikethrough) || a.isDone

        isApplyingModel = true
        var typing = view.typingAttributes
        let newRange = WYSIWYGRichTextCodec.apply(
            command: command,
            to: view.textStorage,
            typingAttributes: &typing,
            selectedRange: view.selectedRange,
            fontSize: size,
            baseBold: baseBold,
            baseSemibold: baseSemibold,
            baseItalic: a.textStyle.contains(.italic),
            baseUnderline: baseUnderline,
            baseStrike: baseStrike,
            baseColor: OutlineTextStyler.resolvedBaseColor(note: parent.isNote, appearance: a),
            baseBackground: a.highlight.map { PlatformColor($0.highlightColor) },
            lineSpacing: OutlineTextStyler.lineSpacing(note: parent.isNote),
            isDark: parent.isDark
        )
        view.typingAttributes = typing
        view.selectedRange = newRange
        let serialized = WYSIWYGRichTextCodec.markup(from: view.textStorage, baseUnderline: baseUnderline, baseStrike: baseStrike)
        lastSyncedMarkup = serialized
        view.refreshPlaceholder()
        isApplyingModel = false
        view.invalidateIntrinsicContentSize()
        parent.callbacks.onChange(serialized, false, false)

        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: view.textStorage,
            typingAttributes: view.typingAttributes,
            selectedRange: newRange,
            baseUnderline: baseUnderline,
            baseStrike: baseStrike
        )
        ActiveWYSIWYGEditorController.shared.updateState(editor: view, format: fmt, hasSelection: newRange.length > 0)
        return true
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        if let view = textView as? OutlineUITextView {
            registerAsActiveEditor(view)
        }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard let view = textView as? OutlineUITextView, !isApplyingModel else { return }
        let a = effectiveAppearance
        let fmt = WYSIWYGRichTextCodec.activeFormat(
            in: view.textStorage,
            typingAttributes: view.typingAttributes,
            selectedRange: view.selectedRange,
            baseUnderline: a.textStyle.contains(.underline),
            baseStrike: a.textStyle.contains(.strikethrough) || a.isDone
        )
        ActiveWYSIWYGEditorController.shared.updateState(
            editor: view,
            format: fmt,
            hasSelection: view.selectedRange.length > 0
        )
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard textView.markedTextRange == nil else { return true }
        let a = effectiveAppearance
        let baseUnderline = a.textStyle.contains(.underline)
        let baseStrike = a.textStyle.contains(.strikethrough) || a.isDone

        if text == "\n" {
            if parent.isNote { return true }
            if parent.isTitle {
                let full = WYSIWYGRichTextCodec.markup(from: textView.textStorage, baseUnderline: baseUnderline, baseStrike: baseStrike)
                parent.callbacks.onReturn(full, "")
                return false
            }
            let storage = textView.textStorage
            let headAttr = storage.attributedSubstring(from: NSRange(location: 0, length: range.location))
            let tailStart = range.location + range.length
            let tailAttr = storage.attributedSubstring(from: NSRange(location: tailStart, length: max(0, storage.length - tailStart)))
            let head = WYSIWYGRichTextCodec.markup(from: headAttr, baseUnderline: baseUnderline, baseStrike: baseStrike)
            let tail = WYSIWYGRichTextCodec.markup(from: tailAttr, baseUnderline: baseUnderline, baseStrike: baseStrike)
            isApplyingModel = true
            storage.setAttributedString(headAttr)
            lastSyncedMarkup = head
            isApplyingModel = false
            parent.callbacks.onChange(head, false, false)
            parent.callbacks.onReturn(head, tail)
            return false
        }
        if text == "\t" {
            parent.callbacks.onIndent(range.location)
            return false
        }
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        guard let view = textView as? OutlineUITextView, !isApplyingModel else { return }
        view.refreshPlaceholder()
        if view.markedTextRange != nil {
            wasComposingIME = true
            return
        }
        let hadIME = wasComposingIME
        wasComposingIME = false
        view.invalidateIntrinsicContentSize()
        let a = effectiveAppearance
        let serialized = WYSIWYGRichTextCodec.markup(
            from: view.textStorage,
            baseUnderline: a.textStyle.contains(.underline),
            baseStrike: a.textStyle.contains(.strikethrough) || a.isDone
        )
        lastSyncedMarkup = serialized
        parent.callbacks.onChange(serialized, view.isPasting, hadIME)
    }
}

#endif
