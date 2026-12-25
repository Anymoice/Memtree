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

/// Syntax styling for node text: cloze markup, `#tags`, `**bold**`, plus node formatting.
@MainActor
enum OutlineTextStyler {
    static func font(note: Bool, title: Bool = false, appearance: NodeAppearance = .plain) -> PlatformFont {
        #if os(macOS)
        let size: CGFloat = title ? 22 : (note ? 12.5 : 14.5)
        #else
        let size: CGFloat = title ? 24 : (note ? 14 : 16.5)
        #endif
        let a = note ? NodeAppearance.plain : appearance
        let boosted = size + NodeHeading.sizeBoost(a.heading)
        let weight: PlatformFont.Weight = title || a.textStyle.contains(.bold) ? .bold : (a.heading > 0 ? .semibold : .regular)
        let base = PlatformFont.systemFont(ofSize: boosted, weight: weight)
        guard a.textStyle.contains(.italic) else { return base }
        #if os(macOS)
        let descriptor = base.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: descriptor, size: boosted) ?? base
        #else
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(.traitItalic) else { return base }
        return UIFont(descriptor: descriptor, size: boosted)
        #endif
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

    static var accent: PlatformColor {
        #if os(macOS)
        .controlAccentColor
        #else
        .tintColor
        #endif
    }

    static let clozeColor = PlatformColor(red: 0.95, green: 0.55, blue: 0.10, alpha: 1)

    static func baseAttributes(note: Bool, title: Bool = false, appearance: NodeAppearance = .plain) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = note ? 2 : 3
        let a = note ? NodeAppearance.plain : appearance
        var color: PlatformColor = note ? secondaryColor : (a.textColor.map { PlatformColor($0.color) } ?? textColor)
        if a.isDone { color = color.withAlphaComponent(0.5) }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font(note: note, title: title, appearance: a),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        if a.textStyle.contains(.underline) { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if a.textStyle.contains(.strikethrough) || a.isDone { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let h = a.highlight { attrs[.backgroundColor] = PlatformColor(h.highlightColor) }
        return attrs
    }

    /// Re-applies attributes over the whole storage (text unchanged → caret unchanged).
    static func style(_ storage: NSMutableAttributedString, note: Bool, title: Bool = false, appearance: NodeAppearance = .plain) {
        let text = storage.string
        let full = NSRange(location: 0, length: (text as NSString).length)
        storage.beginEditing()
        storage.setAttributes(baseAttributes(note: note, title: title, appearance: appearance), range: full)
        let base = font(note: note, title: title, appearance: appearance)

        for cloze in ClozeParser.clozes(in: text) {
            let r = NSRange(cloze.range, in: text)
            storage.addAttribute(.backgroundColor, value: clozeColor.withAlphaComponent(0.16), range: r)
            // Dim the `{{cN::` / `::hint}}` scaffolding, keep the answer prominent.
            let ns = text as NSString
            let inner = ns.substring(with: r)
            if let open = inner.range(of: "::") {
                let openLen = (inner[..<open.upperBound] as Substring).utf16.count
                let markup = [NSAttributedString.Key.foregroundColor: clozeColor.withAlphaComponent(0.55),
                              .font: PlatformFont.monospacedSystemFont(ofSize: base.pointSize * 0.78, weight: .regular)] as [NSAttributedString.Key: Any]
                storage.addAttributes(markup, range: NSRange(location: r.location, length: openLen))
                let answerLen = cloze.answer.utf16.count
                let answerRange = NSRange(location: r.location + openLen, length: min(answerLen, r.length - openLen))
                storage.addAttribute(.foregroundColor, value: clozeColor, range: answerRange)
                let tailStart = answerRange.location + answerRange.length
                let tailLen = r.location + r.length - tailStart
                if tailLen > 0 { storage.addAttributes(markup, range: NSRange(location: tailStart, length: tailLen)) }
            }
        }

        // #tags
        if let regex = tagRegex {
            for m in regex.matches(in: text, range: full) {
                storage.addAttribute(.foregroundColor, value: accent, range: m.range)
            }
        }
        // **bold**
        if let regex = boldRegex {
            for m in regex.matches(in: text, range: full) {
                storage.addAttribute(.font, value: PlatformFont.systemFont(ofSize: base.pointSize, weight: .semibold), range: m.range)
            }
        }
        storage.endEditing()
    }

    private static let tagRegex = try? NSRegularExpression(pattern: "(?<=^|\\s)#[\\p{L}\\p{N}_/\\-]+", options: [])
    private static let boldRegex = try? NSRegularExpression(pattern: "\\*\\*[^*\\n]+\\*\\*", options: [])
}

// MARK: - Shared representable state

@MainActor
struct OutlineTextEditor {
    let nodeID: RowID
    let text: String
    var isNote = false
    var isTitle = false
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

        init(_ parent: OutlineTextEditor) { self.parent = parent }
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

// MARK: - macOS (NSTextView)

final class OutlineNSTextView: NSTextView {
    var callbacks = OutlineEditorCallbacks()
    var isNote = false
    var nodeAppearance = NodeAppearance.plain
    var placeholder = ""
    var isPasting = false
    var pendingFocusCaret: CaretPosition?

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
                self.scrollRangeToVisible(self.selectedRange())
            }
        }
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

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { callbacks.onFocusChange(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { callbacks.onFocusChange(false) }
        return ok
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let caret = selectedRange().location
        if flags == .command && key == "k" { callbacks.onToggleQA(); return true }
        if flags == [.command, .shift] && key == "c" { applyCloze(sameCard: false); return true }
        if flags == [.command, .shift, .option] && (key == "c" || event.keyCode == 8) { applyCloze(sameCard: true); return true }
        if flags == [.command, .option] && event.keyCode == 126 { callbacks.onMove(.up, caret); return true }
        if flags == [.command, .option] && event.keyCode == 125 { callbacks.onMove(.down, caret); return true }
        if flags == .command && key == "." { callbacks.onToggleCollapse(); return true }
        if flags == .command && key == "]" { callbacks.onHoist(); return true }
        return super.performKeyEquivalent(with: event)
    }

    func applyCloze(sameCard: Bool) {
        guard let (text, caret) = callbacks.onCloze(string, selectedRange(), sameCard) else {
            NSSound.beep(); return
        }
        string = text
        OutlineTextStyler.style(textStorage!, note: isNote, appearance: nodeAppearance)
        setSelectedRange(NSRange(location: caret, length: 0))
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
        if string.isEmpty, !placeholder.isEmpty, window?.firstResponder === self || isNote {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? OutlineTextStyler.font(note: isNote),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
            NSString(string: placeholder).draw(at: NSPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
                                                           y: textContainerInset.height), withAttributes: attrs)
        }
    }
}

extension OutlineTextEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> OutlineNSTextView {
        let view = OutlineNSTextView()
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
        view.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
        view.typingAttributes = OutlineTextStyler.baseAttributes(note: isNote, title: isTitle, appearance: appearance)
        view.isNote = isNote
        view.nodeAppearance = appearance
        view.placeholder = placeholder
        view.callbacks = callbacks
        view.string = text
        OutlineTextStyler.style(view.textStorage!, note: isNote, title: isTitle, appearance: appearance)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: OutlineNSTextView, context: Context) {
        context.coordinator.parent = self
        view.callbacks = callbacks
        view.placeholder = placeholder
        if view.nodeAppearance != appearance {
            view.nodeAppearance = appearance
            view.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
            view.typingAttributes = OutlineTextStyler.baseAttributes(note: isNote, title: isTitle, appearance: appearance)
            OutlineTextStyler.style(view.textStorage!, note: isNote, title: isTitle, appearance: appearance)
            view.invalidateIntrinsicContentSize()
        }
        let editing = view.window?.firstResponder === view
        if view.string != text && (!editing || !view.hasMarkedText()) && !editing {
            context.coordinator.isApplyingModel = true
            view.string = text
            OutlineTextStyler.style(view.textStorage!, note: isNote, title: isTitle, appearance: appearance)
            context.coordinator.isApplyingModel = false
        }
        if let req = pendingFocus(context.coordinator) {
            if view.window == nil {
                view.pendingFocusCaret = req.caret
            }
            Task { @MainActor in
                guard let window = view.window else {
                    view.pendingFocusCaret = req.caret
                    return
                }
                view.pendingFocusCaret = nil
                if view.string != text {
                    view.string = text
                    OutlineTextStyler.style(view.textStorage!, note: isNote, title: isTitle, appearance: appearance)
                }
                window.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: Self.caretOffset(req.caret, in: view.string), length: 0))
                view.scrollRangeToVisible(view.selectedRange())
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
    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? OutlineNSTextView, !isApplyingModel else { return }
        if view.hasMarkedText() {
            wasComposingIME = true
            return // IME composition in progress
        }
        let hadIME = wasComposingIME
        wasComposingIME = false
        OutlineTextStyler.style(view.textStorage!, note: parent.isNote, title: parent.isTitle, appearance: parent.appearance)
        view.invalidateIntrinsicContentSize()
        parent.callbacks.onChange(view.string, view.isPasting, hadIME)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let view = textView as? OutlineNSTextView else { return false }
        let range = view.selectedRange()
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if shift { parent.callbacks.onToggleNote(); return true }
            if parent.isNote || parent.isTitle {
                if parent.isTitle { parent.callbacks.onReturn(view.string, ""); return true }
                return false // newline inside note
            }
            let ns = view.string as NSString
            let head = ns.substring(to: range.location)
            let tail = ns.substring(from: range.location + range.length)
            view.string = head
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

// MARK: - iOS (UITextView)

final class OutlineUITextView: UITextView {
    var callbacks = OutlineEditorCallbacks()
    var isNote = false
    var nodeAppearance = NodeAppearance.plain
    var isTitle = false
    var isPasting = false
    var pendingFocusCaret: CaretPosition?
    let placeholderLabel = UILabel()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, let caret = pendingFocusCaret {
            pendingFocusCaret = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                _ = self.becomeFirstResponder()
                self.selectedRange = NSRange(location: OutlineTextEditor.caretOffset(caret, in: self.text), length: 0)
            }
        }
    }

    override func paste(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        super.paste(sender)
    }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: textContainerInset.top),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func refreshPlaceholder() { placeholderLabel.isHidden = !text.isEmpty }

    override func deleteBackward() {
        let r = selectedRange
        if r.location == 0 && r.length == 0 && !isTitle {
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
        if ok { callbacks.onFocusChange(false) }
        return ok
    }

    // Hardware keyboard (iPad Magic Keyboard etc.)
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
        for c in [up, down, qa, cloze, note, collapse] { c.wantsPriorityOverSystemBehavior = true }
        return [tab, backtab, up, down, qa, cloze, note, collapse]
    }

    @objc func kIndent() { callbacks.onIndent(selectedRange.location) }
    @objc func kOutdent() { callbacks.onOutdent(selectedRange.location) }
    @objc func kMoveUp() { callbacks.onMove(.up, selectedRange.location) }
    @objc func kMoveDown() { callbacks.onMove(.down, selectedRange.location) }
    @objc func kQA() { callbacks.onToggleQA() }
    @objc func kCloze() { applyCloze() }
    @objc func kNote() { callbacks.onToggleNote() }
    @objc func kCollapse() { callbacks.onToggleCollapse() }

    func applyCloze(sameCard: Bool = false) {
        guard let (newText, caret) = callbacks.onCloze(text, selectedRange, sameCard) else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        text = newText
        OutlineTextStyler.style(textStorage, note: isNote, title: isTitle, appearance: nodeAppearance)
        selectedRange = NSRange(location: caret, length: 0)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Compact unified capsule keyboard accessory bar matching MindMap's bottom toolbar style.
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
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 3, left: 0, bottom: 3, right: 0)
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
        view.text = text
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
        view.refreshPlaceholder()
        OutlineTextStyler.style(view.textStorage, note: isNote, title: isTitle, appearance: appearance)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if !isTitle { view.installAccessoryToolbar() }
        return view
    }

    func updateUIView(_ view: OutlineUITextView, context: Context) {
        context.coordinator.parent = self
        view.callbacks = callbacks
        view.placeholderLabel.text = placeholder
        if view.nodeAppearance != appearance {
            let selection = view.selectedRange
            view.nodeAppearance = appearance
            view.font = OutlineTextStyler.font(note: isNote, title: isTitle, appearance: appearance)
            view.typingAttributes = OutlineTextStyler.baseAttributes(note: isNote, title: isTitle, appearance: appearance)
            OutlineTextStyler.style(view.textStorage, note: isNote, title: isTitle, appearance: appearance)
            view.selectedRange = selection
            view.invalidateIntrinsicContentSize()
        }
        if view.text != text && !view.isFirstResponder {
            context.coordinator.isApplyingModel = true
            view.text = text
            OutlineTextStyler.style(view.textStorage, note: isNote, title: isTitle, appearance: appearance)
            view.refreshPlaceholder()
            context.coordinator.isApplyingModel = false
        }
        if let req = pendingFocus(context.coordinator) {
            if view.window == nil {
                view.pendingFocusCaret = req.caret
            }
            Task { @MainActor in
                guard view.window != nil else {
                    view.pendingFocusCaret = req.caret
                    return
                }
                view.pendingFocusCaret = nil
                if view.text != text {
                    view.text = text
                    OutlineTextStyler.style(view.textStorage, note: isNote, title: isTitle, appearance: appearance)
                }
                _ = view.becomeFirstResponder()
                view.selectedRange = NSRange(location: Self.caretOffset(req.caret, in: view.text), length: 0)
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
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard textView.markedTextRange == nil else { return true }
        if text == "\n" {
            if parent.isNote { return true }
            let ns = textView.text as NSString
            if parent.isTitle {
                parent.callbacks.onReturn(textView.text, "")
                return false
            }
            let head = ns.substring(to: range.location)
            let tail = ns.substring(from: range.location + range.length)
            textView.text = head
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
            return // IME composition
        }
        let hadIME = wasComposingIME
        wasComposingIME = false
        let selection = view.selectedRange
        OutlineTextStyler.style(view.textStorage, note: parent.isNote, title: parent.isTitle, appearance: parent.appearance)
        view.selectedRange = selection
        view.invalidateIntrinsicContentSize()
        parent.callbacks.onChange(view.text, view.isPasting, hadIME)
    }
}

#endif
