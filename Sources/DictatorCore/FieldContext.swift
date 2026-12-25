import Foundation

/// A short-lived, non-Codable view of a single verified text field. Built from
/// bounded AX ranges only, never from a window title, screenshot or AXValue.
public struct FieldContext: Sendable {
    let before: String
    let after: String
    public let selection: String?
    public static let leftLimit = 384
    public static let rightLimit = 160
    public static let selectionLimit = 256

    public init?(before: String, after: String, selection: String? = nil) {
        guard before.utf16.count <= Self.leftLimit, after.utf16.count <= Self.rightLimit,
              (selection?.utf16.count ?? 0) <= Self.selectionLimit,
              Self.safe([before, selection ?? "", after].joined(separator: " ")) else { return nil }
        self.before = before
        self.after = after
        self.selection = selection
    }

    static func safe(_ value: String) -> Bool {
        !value.hasCleanupMatch(#"(?i)(?:\b(?:password|passcode|passwords|passphrase|secret|bearer|authorization|token|private[_ -]?key|api[_ -]?key|cvv|otp|pin code|verification code|recovery code|credit card)\b|(?:sk|ghp|xoxb)[_-][\w-]{8,}|(?:\d[ -]?){12,}|[\w/+_-]{36,}=*)"#
        )
    }

    private static let ignored = Set("""
        hello there dear regards sincerely best thank thanks okay please yesterday tomorrow monday tuesday
        wednesday thursday friday saturday sunday today now that when then first second third however finally
        because also these they this example introduction section another every before after which people what
        where someone sample their would could should rather really actually would everyone about working
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Only return candidates with a matching spoken form. Never copy
    /// unrelated text into a matcher, journal, model prompt or suggestion.
    public func matchingTerms(in speech: String) -> [VocabularyEntry] {
        guard speech.utf8.count < 32_768 else { return [] }
        let context = before + "\n" + after
        let source = context as NSString
        let spoken = speech.lowercased()
        let tokens = Set(spoken.split { !$0.isLetter }.map(String.init))
        var known = [String: Set<String>]()
        var proper = Set<String>()
        let pattern = #"(?<![\w@./-])[\p{L}][\p{L}\d_]{1,37}(?:\.(?:swift|h|m|cpp|go|rs|py|json|md|txt|js|ts|jsx|tsx|html|csv|css|pdf|yml|yaml|sh|java|kt|sql|toml|xml))?(?![\w@/-]|\.\w)"#
        for match in context.cleanupMatches(pattern) {
            let token = source.substring(with: match.range)
            let key = token.lowercased()
            let upper = token.filter(\.isUppercase).count
            let technical = token.contains("_") || token.contains(".") || upper > 1 ||
                upper > 0 && token.first?.isLowercase == true
            guard (technical || upper == 1 && token.count > 2), !Self.ignored.contains(key),
                  token.filter(\.isNumber).count <= 3, token.count <= 38 else { continue }
            if !technical {
                // A capital at the beginning of a sentence alone is weak evidence.
                let start = max(0, match.range.location - 6)
                let left = source.substring(with: NSRange(location: start, length: match.range.location - start))
                guard let prior = left.last(where: { !$0.isWhitespace }), !".!?:".contains(prior) else { continue }
                proper.insert(token)
            }
            known[key, default: []].insert(token)
            if technical {
                let separated = token.changing(#"(?-i:([a-z0-9])([A-Z]))"#) { $0[1] + " " + $0[2] }
                    .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " dot ").lowercased()
                known[separated, default: []].insert(token)
                if upper == token.count && (2...7).contains(upper) {
                    known[Array(key).map(String.init).joined(separator: " "), default: []].insert(token)
                }
            }
        }
        var aliases = [String: Set<String>]()
        for (key, candidates) in known where candidates.count == 1 && spoken.contains(key) {
            aliases[candidates.first!, default: []].insert(key)
        }
        // A one-letter spelling repair is only considered between unambiguous,
        // capitalized proper names, never short words or arbitrary prose.
        if !proper.isEmpty {
            for word in Set(speech.split { !$0.isLetter }.map(String.init)) where
                word.first?.isUppercase == true && (6...22).contains(word.count) && !Self.ignored.contains(word.lowercased()) {
                let key = word.lowercased()
                guard known[key] == nil, tokens.contains(key) else { continue }
                let candidates = proper.filter {
                    $0.count >= 6 && $0.first == word.first &&
                        Self.neighboringSpellings(key, $0.lowercased())
                }
                if candidates.count == 1 { aliases[candidates.first!, default: []].insert(word) }
            }
        }
        return aliases.keys.sorted().map { VocabularyEntry(phrase: $0, aliases: Array(aliases[$0]!).sorted()) }
    }

    private static func neighboringSpellings(_ a: String, _ b: String) -> Bool {
        let left = Array(a), right = Array(b)
        guard abs(left.count - right.count) <= 1 else { return false }
        var i = 0, j = 0, changes = 0
        while i < left.count && j < right.count {
            if left[i] == right[j] { i += 1; j += 1; continue }
            changes += 1
            if changes > 1 { return false }
            if left.count >= right.count { i += 1 }
            if right.count >= left.count { j += 1 }
        }
        return changes + left.count - i + right.count - j == 1
    }

    public func adjust(_ text: String, raw: String, protected terms: [VocabularyEntry] = []) -> String {
        guard !text.isEmpty, !text.contains("\n") else { return text }
        let prefix = before.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let suffix = after.split(separator: "\n", omittingEmptySubsequences: false).first ?? ""
        let left = prefix.last(where: { !$0.isWhitespace })
        let right = suffix.first(where: { !$0.isWhitespace })
        let middle = left.map { !".!?…".contains($0) } ?? false
        let replacingFragment = selection.map {
            !$0.isEmpty && $0.trimmedForCleanup.last.map { !".!?…".contains($0) } == true
        } ?? false
        var value = text
        if (right != nil || replacingFragment) && value.hasSuffix(".") && !value.hasSuffix("..") &&
            !raw.hasCleanupMatch(#"\b(?:period|full stop)[.!?]*$"#) { value.removeLast() }
        if middle, selection?.first?.isUppercase != true { value = Self.continued(value, raw: raw, protected: terms) }
        return value
    }

    static func continued(_ text: String, raw: String, protected terms: [VocabularyEntry] = []) -> String {
        guard let first = text.first, first.isUppercase,
              let word = text.split(whereSeparator: { !$0.isLetter }).first, word.count > 1,
              word.dropFirst().allSatisfy(\.isLowercase),
              !terms.contains(where: { $0.phrase == word }),
              !text.hasCleanupMatch(#"^(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|January|February|March|April|May|June|July|August|September|October|November|December)\b"#) else { return text }
        let common = text.hasCleanupMatch(#"^(?:an|the|my|our|your|their|of|to|with|at|for|who|when|which|what|we|it|its|this|that|these|those|as|and|but|or|so|then|from|in|on|please|also|very|really|just|by|about|after|because|will|can|could|would|should|have|has|had|want|need|was|were|are|is|more|new|next|first|second|last|better|different|another|some|all|now|still|not|most|only|quick|small|large|right|wrong|red|blue|green|update|send|review|use|check|make|read|start|finish|run|work|go|see|meet|you|they|he|she)\b"#)
        guard common || raw.first?.isLowercase == true else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
