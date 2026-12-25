import Foundation

/// Only these values can leave the formatter as a control request. The app
/// validates the insertion target and the previous text before any deletion.
public enum SpokenCommand: Equatable, Sendable {
    case deleteThat
    case undoThat
    case deleteLastSentence
    case replace(find: String, with: String)
    case replaceSelection(String)
    case changeParagraph(String)
    case continueText
    case literal(String)

    public var ambiguousInPrompts: Bool {
        switch self {
        case .continueText, .replace, .changeParagraph, .replaceSelection: true
        default: false
        }
    }
}

extension Cleanup {
    private static let spokenMarks = [
        "comma": ",", "period": ".", "full stop": ".", "question mark": "?",
        "exclamation point": "!", "exclamation mark": "!", "colon": ":", "semicolon": ";",
        "semi colon": ";", "ellipsis": "…", "em dash": "—", "en dash": "–",
        "new paragraph": "\n\n", "paragraph break": "\n\n", "new line": "\n", "line break": "\n",
        "bullet point": "• ", "bullet": "• ", "new bullet": "• ", "new bullet point": "• ",
        "open quote": "“", "close quote": "”", "end quote": "”",
        "open parenthesis": "(", "close parenthesis": ")", "open paren": "(", "close paren": ")"
    ]
    private static let commandPattern: String = {
        let marks = spokenMarks.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        return #"(?<!\S)("# + marks + #")[,.?!:;]{0,3}(?=\s|$)"#
    }()

    private static let commandPrefix = #"^(?:dictation )?command[:,]? +"#

    public static func explicitlyRequestedCommand(_ raw: String) -> Bool {
        raw.utf8.count <= 2048 && raw.trimmedForCleanup.hasCleanupMatch(commandPrefix)
    }

    public static func standaloneCommand(_ raw: String) -> SpokenCommand? {
        guard raw.utf8.count <= 2048, !raw.contains(where: \.isNewline) else { return nil }
        let whole = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .changing(commandPrefix) { _ in "" }
        let text = whole.lowercased()
        // A quoted mention, a question, or an instruction about something
        // else must never request deletion from the editor.
        // A deliberate pause in a short command can add an ASR stop after
        // its first word. Remove one such separator for exact matches only.
        // Keep all punctuation intact in open-ended replacement arguments.
        let brief = text.changing(#"^([a-z]+)[.,] +(?=[a-z]+(?: [a-z]+){0,3}[.!]?$)"#) { $0[1] + " " }
        let intent = brief.changing(#"[.!]$"#) { _ in "" }
        switch intent {
        case "delete that", "scratch that": return .deleteThat
        case "undo that", "undo last dictation", "undo my last dictation": return .undoThat
        case "delete the last sentence", "delete last sentence", "scratch the last sentence": return .deleteLastSentence
        case "continue", "continue,", "continue the sentence": return .continueText
        default: break
        }
        if let match = whole.cleanupMatches(#"^change (?:the )?(?:previous|last) paragraph to[:,]? (.+)$"#).first {
            let paragraph = (whole as NSString).substring(with: match.range(at: 1))
            guard !paragraph.isEmpty, !paragraph.hasCleanupMatch(#"^(?:what|which|whom|something|anything)\b"#) else {
                return nil
            }
            return .changeParagraph(paragraph)
        }
        if let match = whole.cleanupMatches(#"^replace ([^.,;!?\n]{1,90}) with (.{1,400}?)\.?$"#).first, !whole.hasSuffix("?") {
            let source = whole as NSString
            let original = source.substring(with: match.range(at: 1)).trimmedForCleanup
            let replacement = source.substring(with: match.range(at: 2)).trimmedForCleanup
            guard !original.isEmpty, !replacement.isEmpty, !original.localizedCaseInsensitiveContains(" with "),
                  !replacement.localizedCaseInsensitiveContains(" with "),
                  !replacement.hasCleanupMatch(#"[.!?] +|^(?:what|which|whom|something|anything)\b"#) else { return nil }
            if ["the selection", "selected text", "the selected text", "selection"].contains(original.lowercased()) {
                return .replaceSelection(replacement)
            }
            guard original.split(separator: " ").count <= 8, replacement.split(separator: " ").count <= 18 else { return nil }
            return .replace(find: original, with: replacement)
        }
        let phrase = brief.changing(#"[,.?!:;]{1,3}$"#) { _ in "" }
        return spokenMarks[phrase].map(SpokenCommand.literal)
    }

    /// Explicit escape, evaluated before edits, formatting or snippet lookup.
    public static func literalSpeech(_ raw: String) -> String? {
        let value = raw.trimmedForCleanup
        guard let matched = value.cleanupMatches(#"^(dictate literally|literal text|literal)[:,]? +(.+)$"#).first else { return nil }
        let source = value as NSString
        let phrase = source.substring(with: matched.range(at: 2))
        guard source.substring(with: matched.range(at: 1)).lowercased() != "literal" ||
            standaloneCommand(phrase) != nil || phrase.hasCleanupMatch(#"^insert\b"#) else { return nil }
        return phrase
    }

    private static let mentionWords: Set<String> = [
        "a", "an", "the", "our", "your", "their", "his", "her", "my", "this", "that", "each", "every",
        "another", "its", "one", "first", "second", "third", "last", "next", "serial", "oxford", "literal",
        "called", "word", "term", "phrase", "character", "symbol", "say", "saying", "type", "spell", "insert", "remove", "use", "add"
    ]
    private static func isMention(_ word: String, previous: String, next: String) -> Bool {
        if word.hasPrefix("open "), previous == "say" { return false }
        if mentionWords.contains(previous) { return true }
        if ["means", "meaning", "goes", "symbol", "separated", "splice", "placement"].contains(next) ||
            previous.isEmpty && ["is", "was", "are"].contains(next) {
            return true
        }
        switch word {
        case "period":
            return ["time", "final", "trailing", "extra", "grace", "pay", "class", "waiting", "incubation", "trial", "billing", "short",
                    "long", "brief", "menstrual", "observation", "probation", "historical", "return", "rest",
                    "refractory", "given", "extended", "exam", "reporting", "oscillation"].contains(previous)
                || ["of", "during", "in", "between", "where", "when", "pain", "cramps", "lasts", "ended"].contains(next)
        case "bullet", "bullet point", "new bullet":
            return ["train", "proof", "wound", "points", "holes", "hole", "list", "journal", "speed"].contains(next)
                || ["silver", "stray", "rubber", "magic"].contains(previous)
        case "new line", "new paragraph": return next == "of"
        case "colon": return ["cancer", "surgery", "health"].contains(next)
        default: return false
        }
    }

    static func spokenFormatting(_ input: String, mode: OutputMode) -> String {
        let matches = input.cleanupMatches(commandPattern)
        let source = input as NSString
        var output = ""
        var cursor = 0
        for match in matches {
            let word = source.substring(with: match.range(at: 1)).lowercased()
            guard var mark = spokenMarks[word] else { continue }
            if mode == .programming, !mark.hasPrefix("\n") { continue }
            let start = match.range.location, end = NSMaxRange(match.range)
            let left = source.substring(with: NSRange(location: max(0, start - 32), length: min(32, start)))
            let right = source.substring(with: NSRange(location: end, length: min(32, source.length - end)))
            let previous = left.split(whereSeparator: \.isWhitespace).last.map(String.init)?.lowercased() ?? ""
            let next = right.split(whereSeparator: \.isWhitespace).first.map {
                $0.lowercased().trimmingCharacters(in: .punctuationCharacters)
            } ?? ""
            guard !isMention(word, previous: previous, next: next) else { continue }
            if mode == .plain {
                mark = ["• ": "- ", "“": "\"", "”": "\"", "…": "...", "—": "-", "–": "-"][mark] ?? mark
            }
            output += source.substring(with: NSRange(location: cursor, length: start - cursor))
            cursor = end
            while cursor < source.length, source.character(at: cursor) == 32 { cursor += 1 }
            while output.last == " " { output.removeLast() }
            switch mark {
            case "\n", "\n\n":
                if output.last == ",", previous.trimmingCharacters(in: .punctuationCharacters) != "comma" {
                    output.removeLast()
                }
                output += mark
            case "• ", "- ":
                if output.last == "," { output.removeLast() }
                if !output.isEmpty && output.last != "\n" { output += "\n" }
                output += mark
            case "—", "–", "-":
                output += " " + mark + " "
            default:
                if word.hasPrefix("open ") {
                    output += " " + mark
                } else {
                    // ASR often returns e.g. "Hello, comma, how are you?
                    // Question mark." The spoken mark wins over inferred marks.
                    if !word.hasPrefix("close "), word != "end quote" {
                        while let last = output.last, ".,?!:;".contains(last) { output.removeLast() }
                    }
                    output += mark + " "
                }
            }
        }
        output += source.substring(from: cursor)
        if mode != .programming, output.hasCleanupMatch(#"[.!?] +(?:delete|scratch) that[.!]?(?: +|$)"#) {
            output = discardRetractedSentences(output)
        }
        return output.trimmingCharacters(in: .whitespaces)
    }

    /// Only retract a complete sentence inside this take. Never touch the
    /// document here. "Please delete that file" remains ordinary text.
    private static func discardRetractedSentences(_ input: String) -> String {
        let source = input as NSString
        let boundaries = input.cleanupMatches(#"(?<!\bDr)(?<!\bProf)(?<!\bMr)(?<!\bMs)(?<!\bMrs)[.!?]+(?=\s|$)"#)
        var sentences: [String] = []
        var cursor = 0
        for end in boundaries.map({ NSMaxRange($0.range) }) + [source.length] where end > cursor {
            let part = source.substring(with: NSRange(location: cursor, length: end - cursor))
            cursor = end
            if !sentences.isEmpty, standaloneCommand(part) == .deleteThat {
                sentences.removeLast()
            } else {
                sentences.append(part)
            }
        }
        return sentences.joined().trimmingCharacters(in: .whitespaces)
    }
}
