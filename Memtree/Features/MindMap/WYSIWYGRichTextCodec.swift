import Foundation
import MindAnkiCore
import Observation
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Live Active Format & Command Channel for Native WYSIWYG Editors (`v0.30.0`)

struct ActiveRichTextFormat: Equatable, Sendable {
    var isBold: Bool = false
    var isItalic: Bool = false
    var isUnderline: Bool = false
    var isStrike: Bool = false
    var textColorHex: UInt32? = nil
    var highlightColorHex: UInt32? = nil
}

enum WYSIWYGFormatCommand: Equatable, Sendable {
    case bold
    case italic
    case underline
    case strikethrough
    case color(UInt32?)
    case highlight(UInt32?, isDefaultYellow: Bool)
    case cloze
    case formula
    case clearFormatting
    case insertText(String)
    case insertWikiLink(title: String, targetNodeID: RowID)
    case applyNoteListStyle(InlineRichText.NoteListStyle)
}

/// Coordinates real-time selection format inspection and toolbar formatting commands
/// with whichever native `NSTextView` / `UITextView` WYSIWYG editor currently holds focus.
@MainActor
@Observable
final class ActiveWYSIWYGEditorController {
    static let shared = ActiveWYSIWYGEditorController()

    private(set) var activeFormat = ActiveRichTextFormat()
    private(set) var activeEditorID: ObjectIdentifier? = nil
    private(set) var hasActiveSelection: Bool = false
    private(set) var activeIsNote: Bool = false

    @ObservationIgnored private var activeHandler: ((WYSIWYGFormatCommand) -> Bool)?

    private init() {}

    func register(
        editor: AnyObject,
        isNote: Bool,
        format: ActiveRichTextFormat,
        hasSelection: Bool,
        handler: @escaping (WYSIWYGFormatCommand) -> Bool
    ) {
        activeEditorID = ObjectIdentifier(editor)
        activeIsNote = isNote
        activeFormat = format
        hasActiveSelection = hasSelection
        activeHandler = handler
    }

    func updateState(editor: AnyObject, format: ActiveRichTextFormat, hasSelection: Bool) {
        guard activeEditorID == ObjectIdentifier(editor) else { return }
        if activeFormat != format {
            activeFormat = format
        }
        if hasActiveSelection != hasSelection {
            hasActiveSelection = hasSelection
        }
    }

    func unregister(editor: AnyObject) {
        guard activeEditorID == ObjectIdentifier(editor) else { return }
        activeEditorID = nil
        activeHandler = nil
        hasActiveSelection = false
        activeIsNote = false
        activeFormat = ActiveRichTextFormat()
    }

    /// Dispatches a WYSIWYG formatting command directly to the focused native text view.
    /// Returns `true` if handled live by the active editor.
    @discardableResult
    func send(_ command: WYSIWYGFormatCommand) -> Bool {
        guard let handler = activeHandler else { return false }
        return handler(command)
    }
}

// MARK: - Lossless `InlineRichText` <-> `NSAttributedString` WYSIWYG Codec

extension NSAttributedString.Key {
    static let memtreeIsBold = NSAttributedString.Key("com.anymoice.memtree.isBold")
    static let memtreeIsItalic = NSAttributedString.Key("com.anymoice.memtree.isItalic")
    static let memtreeTextColorHex = NSAttributedString.Key("com.anymoice.memtree.textColorHex")
    static let memtreeHighlightHex = NSAttributedString.Key("com.anymoice.memtree.highlightHex")
    static let memtreeHighlightIsDefault = NSAttributedString.Key("com.anymoice.memtree.highlightIsDefault")
    static let memtreeWikiLinkTargetID = NSAttributedString.Key("com.anymoice.memtree.wikiLinkTargetID")
    static let memtreeWikiLinkTitle = NSAttributedString.Key("com.anymoice.memtree.wikiLinkTitle")
    static let memtreeClozeOrdinal = NSAttributedString.Key("com.anymoice.memtree.clozeOrdinal")
    static let memtreeClozeHint = NSAttributedString.Key("com.anymoice.memtree.clozeHint")
}

@MainActor
enum WYSIWYGRichTextCodec {

    static let defaultHighlightHex: UInt32 = 0xFACC15

    static func platformColor(hex: UInt32, alpha: CGFloat = 1.0) -> PlatformColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return PlatformColor(red: r, green: g, blue: b, alpha: alpha)
    }

    static func font(size: CGFloat, bold: Bool, semibold: Bool, italic: Bool) -> PlatformFont {
        let weight: PlatformFont.Weight = bold ? .bold : (semibold ? .semibold : .regular)
        let clampedSize = max(size, 11)
        let base = PlatformFont.systemFont(ofSize: clampedSize, weight: weight)
        guard italic else { return base }
        #if os(macOS)
        let desc = base.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: desc, size: clampedSize) ?? base
        #else
        guard let desc = base.fontDescriptor.withSymbolicTraits(.traitItalic) else { return base }
        return UIFont(descriptor: desc, size: clampedSize)
        #endif
    }

    static func paragraphStyle(lineSpacing: CGFloat) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = lineSpacing
        return p
    }

    static func baseAttributes(
        fontSize: CGFloat,
        baseBold: Bool,
        baseSemibold: Bool,
        baseItalic: Bool,
        baseUnderline: Bool = false,
        baseStrike: Bool = false,
        baseColor: PlatformColor,
        baseBackground: PlatformColor? = nil,
        lineSpacing: CGFloat
    ) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font(size: fontSize, bold: baseBold, semibold: baseSemibold, italic: baseItalic),
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle(lineSpacing: lineSpacing),
        ]
        if baseItalic {
            attrs[.obliqueness] = NSNumber(value: 0.16)
        }
        if baseUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if baseStrike {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if let baseBackground {
            attrs[.backgroundColor] = baseBackground
        }
        return attrs
    }

    /// Converts canonical `InlineRichText` storage markup into a WYSIWYG `NSMutableAttributedString`
    /// with zero visible markup tags (`<u>`, `**`, `<c:#...>`, etc.).
    static func attributedString(
        fromMarkup raw: String,
        fontSize: CGFloat,
        baseBold: Bool,
        baseSemibold: Bool,
        baseItalic: Bool,
        baseUnderline: Bool = false,
        baseStrike: Bool = false,
        baseColor: PlatformColor,
        baseBackground: PlatformColor? = nil,
        lineSpacing: CGFloat,
        isDark: Bool
    ) -> NSMutableAttributedString {
        let base = baseAttributes(
            fontSize: fontSize,
            baseBold: baseBold,
            baseSemibold: baseSemibold,
            baseItalic: baseItalic,
            baseUnderline: baseUnderline,
            baseStrike: baseStrike,
            baseColor: baseColor,
            baseBackground: baseBackground,
            lineSpacing: lineSpacing
        )
        guard !raw.isEmpty else {
            return NSMutableAttributedString(string: "", attributes: base)
        }

        let spans = InlineRichText.parse(raw)
        let result = NSMutableAttributedString()

        for span in spans {
            var attrs = base
            let spanBold = baseBold || span.isBold
            let spanItalic = baseItalic || span.isItalic
            attrs[.font] = font(size: fontSize, bold: spanBold, semibold: baseSemibold, italic: spanItalic)

            if span.isBold {
                attrs[.memtreeIsBold] = NSNumber(value: true)
            }
            if span.isItalic {
                attrs[.memtreeIsItalic] = NSNumber(value: true)
                attrs[.obliqueness] = NSNumber(value: 0.18)
            }
            if baseUnderline || span.isUnderline {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            if baseStrike || span.isStrike {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }

            if let customHex = span.hexColor {
                attrs[.foregroundColor] = platformColor(hex: customHex)
                attrs[.memtreeTextColorHex] = NSNumber(value: customHex)
            } else if let wikiTitle = span.wikiLinkTitle {
                attrs[.memtreeWikiLinkTitle] = wikiTitle as NSString
                if let tid = span.wikiLinkTargetNodeID {
                    attrs[.memtreeWikiLinkTargetID] = NSNumber(value: tid)
                }
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.foregroundColor] = isDark
                    ? PlatformColor(white: 0.94, alpha: 1.0)
                    : PlatformColor(white: 0.12, alpha: 1.0)
                attrs[.backgroundColor] = isDark
                    ? PlatformColor(white: 1.0, alpha: 0.12)
                    : PlatformColor(white: 0.0, alpha: 0.06)
            } else if let ord = span.clozeOrdinal {
                attrs[.memtreeClozeOrdinal] = NSNumber(value: ord)
                if let hint = span.clozeHint, !hint.isEmpty {
                    attrs[.memtreeClozeHint] = hint as NSString
                }
                attrs[.foregroundColor] = platformColor(hex: isDark ? 0xFBBF24 : 0xB45309)
                attrs[.backgroundColor] = platformColor(hex: 0xF59E0B, alpha: isDark ? 0.28 : 0.18)
            }

            if let bgHex = span.highlightHexColor {
                attrs[.backgroundColor] = platformColor(hex: bgHex, alpha: isDark ? 0.36 : 0.34)
                attrs[.memtreeHighlightHex] = NSNumber(value: bgHex)
                attrs[.memtreeHighlightIsDefault] = NSNumber(value: false)
            } else if span.isHighlight && span.clozeOrdinal == nil {
                attrs[.backgroundColor] = platformColor(hex: defaultHighlightHex, alpha: isDark ? 0.34 : 0.44)
                attrs[.memtreeHighlightHex] = NSNumber(value: defaultHighlightHex)
                attrs[.memtreeHighlightIsDefault] = NSNumber(value: true)
            }

            result.append(NSAttributedString(string: span.text, attributes: attrs))
        }
        return result
    }

    /// Serializes a live WYSIWYG `NSAttributedString` back into canonical `InlineRichText` storage markup.
    static func markup(
        from attributed: NSAttributedString,
        baseUnderline: Bool = false,
        baseStrike: Bool = false
    ) -> String {
        let length = attributed.length
        guard length > 0 else { return "" }
        let fullText = attributed.string as NSString
        var spans: [InlineRichSpan] = []

        attributed.enumerateAttributes(in: NSRange(location: 0, length: length), options: []) { attrs, range, _ in
            let text = fullText.substring(with: range)
            guard !text.isEmpty else { return }

            let isBold = (attrs[.memtreeIsBold] as? NSNumber)?.boolValue == true
            let isItalic = (attrs[.memtreeIsItalic] as? NSNumber)?.boolValue == true
            let underlineVal = (attrs[.underlineStyle] as? NSNumber)?.intValue ?? 0
            let strikeVal = (attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0
            let wikiTitle = attrs[.memtreeWikiLinkTitle] as? String
            let wikiTarget = (attrs[.memtreeWikiLinkTargetID] as? NSNumber)?.int64Value
            let clozeOrd = (attrs[.memtreeClozeOrdinal] as? NSNumber)?.intValue
            let clozeHint = attrs[.memtreeClozeHint] as? String

            let isUnderline = (wikiTitle == nil) && !baseUnderline && underlineVal != 0
            let isStrike = !baseStrike && strikeVal != 0
            let textHex = (attrs[.memtreeTextColorHex] as? NSNumber)?.uint32Value
            let bgHex = (attrs[.memtreeHighlightHex] as? NSNumber)?.uint32Value
            let bgIsDefault = (attrs[.memtreeHighlightIsDefault] as? NSNumber)?.boolValue == true

            let span = InlineRichSpan(
                text: text,
                isBold: isBold,
                isItalic: isItalic,
                isUnderline: isUnderline,
                isStrike: isStrike,
                isHighlight: bgHex != nil || clozeOrd != nil,
                highlightHexColor: bgIsDefault ? nil : bgHex,
                hexColor: textHex,
                wikiLinkTargetNodeID: wikiTarget,
                wikiLinkTitle: wikiTitle,
                clozeOrdinal: clozeOrd,
                clozeHint: clozeHint
            )
            spans.append(span)
        }
        return InlineRichText.serialize(spans)
    }

    /// Reads the live active formatting state at the current selection or typing attributes.
    static func activeFormat(
        in attributed: NSAttributedString,
        typingAttributes: [NSAttributedString.Key: Any],
        selectedRange: NSRange,
        baseUnderline: Bool = false,
        baseStrike: Bool = false
    ) -> ActiveRichTextFormat {
        let attrs: [NSAttributedString.Key: Any]
        if selectedRange.length > 0, selectedRange.location < attributed.length {
            attrs = attributed.attributes(at: selectedRange.location, effectiveRange: nil)
        } else if selectedRange.location > 0, selectedRange.location <= attributed.length, typingAttributes[.memtreeIsBold] == nil && typingAttributes[.memtreeIsItalic] == nil && typingAttributes[.memtreeTextColorHex] == nil && typingAttributes[.memtreeHighlightHex] == nil && (typingAttributes[.underlineStyle] as? NSNumber)?.intValue ?? 0 == 0 && (typingAttributes[.strikethroughStyle] as? NSNumber)?.intValue ?? 0 == 0 {
            attrs = typingAttributes
        } else {
            attrs = typingAttributes
        }

        let wikiTitle = attrs[.memtreeWikiLinkTitle] as? String
        let underlineVal = (attrs[.underlineStyle] as? NSNumber)?.intValue ?? 0
        let strikeVal = (attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0
        return ActiveRichTextFormat(
            isBold: (attrs[.memtreeIsBold] as? NSNumber)?.boolValue == true,
            isItalic: (attrs[.memtreeIsItalic] as? NSNumber)?.boolValue == true,
            isUnderline: (wikiTitle == nil) && !baseUnderline && underlineVal != 0,
            isStrike: !baseStrike && strikeVal != 0,
            textColorHex: (attrs[.memtreeTextColorHex] as? NSNumber)?.uint32Value,
            highlightColorHex: (attrs[.memtreeHighlightHex] as? NSNumber)?.uint32Value
        )
    }

    /// Applies a `WYSIWYGFormatCommand` directly to an `NSMutableAttributedString` (selection or typingAttributes),
    /// returning the updated selection range and updated typingAttributes.
    static func apply(
        command: WYSIWYGFormatCommand,
        to storage: NSMutableAttributedString,
        typingAttributes: inout [NSAttributedString.Key: Any],
        selectedRange: NSRange,
        fontSize: CGFloat,
        baseBold: Bool,
        baseSemibold: Bool,
        baseItalic: Bool,
        baseUnderline: Bool = false,
        baseStrike: Bool = false,
        baseColor: PlatformColor,
        baseBackground: PlatformColor? = nil,
        lineSpacing: CGFloat,
        isDark: Bool
    ) -> NSRange {
        let safeLoc = min(max(selectedRange.location, 0), storage.length)
        let safeLen = min(max(selectedRange.length, 0), storage.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)

        let cleanBase = baseAttributes(
            fontSize: fontSize,
            baseBold: baseBold,
            baseSemibold: baseSemibold,
            baseItalic: baseItalic,
            baseUnderline: baseUnderline,
            baseStrike: baseStrike,
            baseColor: baseColor,
            baseBackground: baseBackground,
            lineSpacing: lineSpacing
        )

        switch command {
        case .insertText(let snippet):
            var insertAttrs = typingAttributes
            if insertAttrs[.font] == nil { insertAttrs[.font] = cleanBase[.font] }
            if insertAttrs[.foregroundColor] == nil { insertAttrs[.foregroundColor] = cleanBase[.foregroundColor] }
            if insertAttrs[.paragraphStyle] == nil { insertAttrs[.paragraphStyle] = cleanBase[.paragraphStyle] }
            storage.replaceCharacters(in: safeRange, with: NSAttributedString(string: snippet, attributes: insertAttrs))
            return NSRange(location: safeRange.location + (snippet as NSString).length, length: 0)

        case .insertWikiLink(let title, let targetNodeID):
            var attrs = cleanBase
            attrs[.memtreeWikiLinkTitle] = title as NSString
            attrs[.memtreeWikiLinkTargetID] = NSNumber(value: targetNodeID)
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attrs[.foregroundColor] = isDark
                ? PlatformColor(white: 0.94, alpha: 1.0)
                : PlatformColor(white: 0.12, alpha: 1.0)
            attrs[.backgroundColor] = isDark
                ? PlatformColor(white: 1.0, alpha: 0.12)
                : PlatformColor(white: 0.0, alpha: 0.06)
            let token = NSAttributedString(string: title, attributes: attrs)
            // Replace trailing `[[` if user just typed it
            var replaceRange = safeRange
            if replaceRange.length == 0, replaceRange.location >= 2 {
                let probe = NSRange(location: replaceRange.location - 2, length: 2)
                if (storage.string as NSString).substring(with: probe) == "[[" {
                    replaceRange = probe
                }
            }
            storage.replaceCharacters(in: replaceRange, with: token)
            let afterLoc = replaceRange.location + token.length
            typingAttributes = cleanBase
            return NSRange(location: afterLoc, length: 0)

        case .applyNoteListStyle(let listStyle):
            let currentMarkup = markup(from: storage, baseUnderline: baseUnderline, baseStrike: baseStrike)
            let transformed = InlineRichText.applyNoteListStyle(listStyle, to: currentMarkup)
            let rebuilt = attributedString(
                fromMarkup: transformed,
                fontSize: fontSize,
                baseBold: baseBold,
                baseSemibold: baseSemibold,
                baseItalic: baseItalic,
                baseUnderline: baseUnderline,
                baseStrike: baseStrike,
                baseColor: baseColor,
                baseBackground: baseBackground,
                lineSpacing: lineSpacing,
                isDark: isDark
            )
            storage.setAttributedString(rebuilt)
            return NSRange(location: min(safeLoc, storage.length), length: 0)

        case .formula:
            let targetRange = safeRange.length > 0 ? safeRange : NSRange(location: 0, length: storage.length)
            guard targetRange.length > 0 else {
                let placeholder = NSAttributedString(string: "$$", attributes: cleanBase)
                storage.replaceCharacters(in: safeRange, with: placeholder)
                return NSRange(location: safeRange.location + 1, length: 0)
            }
            let sub = (storage.string as NSString).substring(with: targetRange)
            if sub.hasPrefix("$"), sub.hasSuffix("$"), sub.count >= 2 {
                let inner = String(sub.dropFirst().dropLast())
                storage.replaceCharacters(in: targetRange, with: NSAttributedString(string: inner, attributes: cleanBase))
                return NSRange(location: targetRange.location, length: (inner as NSString).length)
            } else {
                let wrapped = "$\(sub)$"
                storage.replaceCharacters(in: targetRange, with: NSAttributedString(string: wrapped, attributes: cleanBase))
                return NSRange(location: targetRange.location, length: (wrapped as NSString).length)
            }

        case .cloze:
            let targetRange = safeRange.length > 0 ? safeRange : NSRange(location: 0, length: storage.length)
            guard targetRange.length > 0 else { return safeRange }
            // Toggle cloze off if already cloze, otherwise assign next ordinal
            let existingOrd = (storage.attribute(.memtreeClozeOrdinal, at: targetRange.location, effectiveRange: nil) as? NSNumber)?.intValue
            storage.beginEditing()
            if existingOrd != nil {
                storage.removeAttribute(.memtreeClozeOrdinal, range: targetRange)
                storage.removeAttribute(.memtreeClozeHint, range: targetRange)
                storage.addAttribute(.foregroundColor, value: baseColor, range: targetRange)
                if let baseBackground {
                    storage.addAttribute(.backgroundColor, value: baseBackground, range: targetRange)
                } else {
                    storage.removeAttribute(.backgroundColor, range: targetRange)
                }
            } else {
                var maxOrd = 0
                storage.enumerateAttribute(.memtreeClozeOrdinal, in: NSRange(location: 0, length: storage.length)) { val, _, _ in
                    if let n = (val as? NSNumber)?.intValue, n > maxOrd { maxOrd = n }
                }
                let nextOrd = maxOrd + 1
                storage.addAttributes([
                    .memtreeClozeOrdinal: NSNumber(value: nextOrd),
                    .foregroundColor: platformColor(hex: isDark ? 0xFBBF24 : 0xB45309),
                    .backgroundColor: platformColor(hex: 0xF59E0B, alpha: isDark ? 0.28 : 0.18),
                ], range: targetRange)
            }
            storage.endEditing()
            return targetRange

        case .clearFormatting:
            if safeRange.length > 0 {
                storage.setAttributes(cleanBase, range: safeRange)
                typingAttributes = cleanBase
                return safeRange
            } else if storage.length > 0 {
                storage.setAttributes(cleanBase, range: NSRange(location: 0, length: storage.length))
                typingAttributes = cleanBase
                return safeRange
            } else {
                typingAttributes = cleanBase
                return safeRange
            }

        case .bold, .italic, .underline, .strikethrough, .color, .highlight:
            // When selection exists, toggle/apply directly on selection; when caret only, update typingAttributes!
            if safeRange.length == 0 {
                mutateAttributeDict(
                    &typingAttributes,
                    command: command,
                    fontSize: fontSize,
                    baseBold: baseBold,
                    baseSemibold: baseSemibold,
                    baseItalic: baseItalic,
                    baseUnderline: baseUnderline,
                    baseStrike: baseStrike,
                    baseColor: baseColor,
                    baseBackground: baseBackground,
                    lineSpacing: lineSpacing,
                    isDark: isDark
                )
                return safeRange
            }

            // Inspect first char of selection to determine toggle direction
            let firstAttrs = storage.attributes(at: safeRange.location, effectiveRange: nil)
            let toggleTarget: Bool
            switch command {
            case .bold:
                toggleTarget = !((firstAttrs[.memtreeIsBold] as? NSNumber)?.boolValue == true)
            case .italic:
                toggleTarget = !((firstAttrs[.memtreeIsItalic] as? NSNumber)?.boolValue == true)
            case .underline:
                let cur = (firstAttrs[.underlineStyle] as? NSNumber)?.intValue ?? 0
                toggleTarget = (cur == 0)
            case .strikethrough:
                let cur = (firstAttrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0
                toggleTarget = (cur == 0)
            default:
                toggleTarget = true
            }

            storage.beginEditing()
            storage.enumerateAttributes(in: safeRange, options: []) { attrs, subRange, _ in
                var mutable = attrs
                applyInlineTrait(
                    &mutable,
                    command: command,
                    enable: toggleTarget,
                    fontSize: fontSize,
                    baseBold: baseBold,
                    baseSemibold: baseSemibold,
                    baseItalic: baseItalic,
                    baseUnderline: baseUnderline,
                    baseStrike: baseStrike,
                    baseColor: baseColor,
                    baseBackground: baseBackground,
                    lineSpacing: lineSpacing,
                    isDark: isDark
                )
                storage.setAttributes(mutable, range: subRange)
            }
            storage.endEditing()
            if safeRange.location < storage.length {
                typingAttributes = storage.attributes(at: safeRange.location, effectiveRange: nil)
            }
            return safeRange
        }
    }

    private static func mutateAttributeDict(
        _ attrs: inout [NSAttributedString.Key: Any],
        command: WYSIWYGFormatCommand,
        fontSize: CGFloat,
        baseBold: Bool,
        baseSemibold: Bool,
        baseItalic: Bool,
        baseUnderline: Bool,
        baseStrike: Bool,
        baseColor: PlatformColor,
        baseBackground: PlatformColor?,
        lineSpacing: CGFloat,
        isDark: Bool
    ) {
        let enable: Bool
        switch command {
        case .bold:
            enable = !((attrs[.memtreeIsBold] as? NSNumber)?.boolValue == true)
        case .italic:
            enable = !((attrs[.memtreeIsItalic] as? NSNumber)?.boolValue == true)
        case .underline:
            enable = ((attrs[.underlineStyle] as? NSNumber)?.intValue ?? 0) == 0
        case .strikethrough:
            enable = ((attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0) == 0
        default:
            enable = true
        }
        applyInlineTrait(
            &attrs,
            command: command,
            enable: enable,
            fontSize: fontSize,
            baseBold: baseBold,
            baseSemibold: baseSemibold,
            baseItalic: baseItalic,
            baseUnderline: baseUnderline,
            baseStrike: baseStrike,
            baseColor: baseColor,
            baseBackground: baseBackground,
            lineSpacing: lineSpacing,
            isDark: isDark
        )
    }

    private static func applyInlineTrait(
        _ attrs: inout [NSAttributedString.Key: Any],
        command: WYSIWYGFormatCommand,
        enable: Bool,
        fontSize: CGFloat,
        baseBold: Bool,
        baseSemibold: Bool,
        baseItalic: Bool,
        baseUnderline: Bool,
        baseStrike: Bool,
        baseColor: PlatformColor,
        baseBackground: PlatformColor?,
        lineSpacing: CGFloat,
        isDark: Bool
    ) {
        if attrs[.paragraphStyle] == nil {
            attrs[.paragraphStyle] = paragraphStyle(lineSpacing: lineSpacing)
        }
        switch command {
        case .bold:
            if enable {
                attrs[.memtreeIsBold] = NSNumber(value: true)
            } else {
                attrs.removeValue(forKey: .memtreeIsBold)
            }
            let curItalic = baseItalic || ((attrs[.memtreeIsItalic] as? NSNumber)?.boolValue == true)
            attrs[.font] = font(size: fontSize, bold: baseBold || enable, semibold: baseSemibold, italic: curItalic)

        case .italic:
            if enable {
                attrs[.memtreeIsItalic] = NSNumber(value: true)
                attrs[.obliqueness] = NSNumber(value: 0.18)
            } else {
                attrs.removeValue(forKey: .memtreeIsItalic)
                if !baseItalic {
                    attrs.removeValue(forKey: .obliqueness)
                }
            }
            let curBold = baseBold || ((attrs[.memtreeIsBold] as? NSNumber)?.boolValue == true)
            attrs[.font] = font(size: fontSize, bold: curBold, semibold: baseSemibold, italic: baseItalic || enable)

        case .underline:
            if enable || baseUnderline {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            } else {
                attrs.removeValue(forKey: .underlineStyle)
            }

        case .strikethrough:
            if enable || baseStrike {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            } else {
                attrs.removeValue(forKey: .strikethroughStyle)
            }

        case .color(let hex):
            if let hex {
                attrs[.memtreeTextColorHex] = NSNumber(value: hex)
                attrs[.foregroundColor] = platformColor(hex: hex)
            } else {
                attrs.removeValue(forKey: .memtreeTextColorHex)
                attrs[.foregroundColor] = baseColor
            }

        case .highlight(let hex, let isDefaultYellow):
            if let hex {
                attrs[.memtreeHighlightHex] = NSNumber(value: hex)
                attrs[.memtreeHighlightIsDefault] = NSNumber(value: isDefaultYellow)
                attrs[.backgroundColor] = platformColor(hex: hex, alpha: isDark ? 0.36 : (isDefaultYellow ? 0.44 : 0.34))
            } else {
                attrs.removeValue(forKey: .memtreeHighlightHex)
                attrs.removeValue(forKey: .memtreeHighlightIsDefault)
                if let baseBackground {
                    attrs[.backgroundColor] = baseBackground
                } else {
                    attrs.removeValue(forKey: .backgroundColor)
                }
            }

        default:
            break
        }
    }
}
