import Foundation

/// A pure edit of a caller-supplied, already owned span. Applying it in an
/// editor requires a second proof of ownership immediately before the write.
struct SpokenEdit: Equatable {
    let updated: String
    var continuing = false

    static func plan(_ command: SpokenCommand, in original: String, selected: Bool,
                     undo: String? = nil, automaticSpace: Bool = false, beforeTake: String? = nil) -> SpokenEdit? {
        guard original.utf16.count <= 16_384 else { return nil }
        if command == .undoThat {
            guard !selected, let undo else { return nil }
            return SpokenEdit(updated: undo)
        }
        guard !original.isEmpty else { return nil }
        switch command {
        case .deleteThat:
            guard !selected else { return nil }
            guard beforeTake != original else { return nil }
            return SpokenEdit(updated: beforeTake ?? "")
        case .deleteLastSentence:
            let body = original.trimmingCharacters(in: .whitespacesAndNewlines)
            let leading = String(original.prefix(while: \.isWhitespace))
            guard !body.isEmpty else { return nil }
            let parts = SentenceUnits.ranges(body)
            guard let last = parts.last else { return nil }
            var remaining = (body as NSString).substring(to: last.location)
            // An unpunctuated previous paragraph may share a sentence range.
            if let mark = body.range(of: "\n\n", options: .backwards),
               body[..<mark.lowerBound].utf16.count > remaining.utf16.count {
                remaining = String(body[..<mark.lowerBound])
            }
            if remaining.trimmedForCleanup.isEmpty { return SpokenEdit(updated: "") }
            return SpokenEdit(updated: leading + remaining.trimmedForCleanup + (automaticSpace ? " " : ""))
        case .replace(let query, let value):
            guard !value.isEmpty, let range = uniqueWordRange(query, in: original) else { return nil }
            let starting = original[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let atStart = starting.isEmpty || starting.last.map { ".!?".contains($0) } == true
            var replacement = value
            if atStart && original[range.lowerBound].isUppercase && value.first?.isLowercase == true {
                replacement = value.prefix(1).uppercased() + value.dropFirst()
            }
            let result = original.replacingCharacters(in: range, with: replacement)
            guard result != original else { return nil }
            return SpokenEdit(updated: result)
        case .replaceSelection(let replacement):
            return selected && !replacement.isEmpty ? SpokenEdit(updated: replacement) : nil
        case .changeParagraph(let value):
            let tail = String(original.reversed().prefix(while: \.isWhitespace).reversed())
            let text = original.dropLast(tail.count)
            let start = text.range(of: "\n\n", options: .backwards)?.upperBound ?? text.startIndex
            let spaces = text[start...].prefix(while: \.isWhitespace)
            guard !value.trimmedForCleanup.isEmpty else { return nil }
            return SpokenEdit(updated: String(text[..<start]) + spaces + value.trimmedForCleanup + tail)
        case .continueText:
            guard !selected, !original.contains(where: \.isNewline) || original.last?.isNewline == false else { return nil }
            var text = original.trimmingCharacters(in: .whitespaces)
            guard let last = text.last, !"?!.…".contains(last) || (last == "." && !text.hasSuffix("..")) else { return nil }
            if text.last == "." { text.removeLast() }
            guard !text.isEmpty else { return nil }
            return SpokenEdit(updated: String(original.prefix { $0 == " " }) + text + " ", continuing: true)
        case .literal, .undoThat: return nil
        }
    }

    private static func uniqueWordRange(_ query: String, in text: String) -> Range<String.Index>? {
        guard !query.isEmpty else { return nil }
        var result: Range<String.Index>?
        var cursor = text.startIndex
        func word(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "'" || c == "’" }
        while cursor < text.endIndex,
              let hit = text.range(of: query, options: [.caseInsensitive, .literal], range: cursor..<text.endIndex) {
            guard hit.upperBound > cursor else { break }
            cursor = hit.upperBound
            if hit.lowerBound > text.startIndex && word(text[text.index(before: hit.lowerBound)]) { continue }
            if hit.upperBound < text.endIndex && word(text[hit.upperBound]) { continue }
            guard result == nil else { return nil }
            result = hit
        }
        return result
    }
}
