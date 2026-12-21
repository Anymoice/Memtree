import Foundation

/// Extracts `#tags` from node text.
///
/// Rules:
/// - A tag starts with `#` at the beginning of the text or after whitespace
///   (so `C#`, `a#b` and URL fragments are not tags).
/// - The body is letters (incl. CJK), digits, `_`, `-` and `/` (hierarchy: `#数学/线代`).
/// - Tags inside cloze markup are still tags (Anki keeps tags separate, we inline them).
/// - Results are de-duplicated case-insensitively, preserving first spelling and order.
public enum TagParser {
    public static func tags(in text: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        var previous: Character?
        var index = text.startIndex

        while index < text.endIndex {
            let ch = text[index]
            if ch == "#", previous == nil || previous!.isWhitespace {
                var end = text.index(after: index)
                while end < text.endIndex, isTagCharacter(text[end]) {
                    end = text.index(after: end)
                }
                var body = text[text.index(after: index)..<end]
                while let last = body.last, last == "/" || last == "-" {
                    body = body.dropLast()
                }
                // Pure numbers (`#1`, `#2024`) are list markers / issue refs, not tags.
                if !body.isEmpty, !body.allSatisfy(\.isNumber) {
                    let tag = String(body)
                    if seen.insert(tag.lowercased()).inserted {
                        result.append(tag)
                    }
                }
                previous = text[text.index(before: end)]
                index = end
                continue
            }
            previous = ch
            index = text.index(after: index)
        }
        return result
    }

    /// Tags from both content and note.
    public static func tags(content: String, note: String?) -> [String] {
        var all = tags(in: content)
        var seen = Set(all.map { $0.lowercased() })
        for tag in tags(in: note ?? "") where seen.insert(tag.lowercased()).inserted {
            all.append(tag)
        }
        return all
    }

    private static func isTagCharacter(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_" || c == "-" || c == "/"
    }
}
