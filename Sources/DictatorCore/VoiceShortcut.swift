import Foundation

public struct VoiceShortcut: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable { case snippet, replacement }
    public var id: UUID
    public var kind: Kind
    public var trigger: String
    public var expansion: String
    public var enabled: Bool

    public init(id: UUID = UUID(), kind: Kind = .snippet, trigger: String = "", expansion: String = "",
                enabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.trigger = trigger
        self.expansion = expansion
        self.enabled = enabled
    }

    private static func key(_ raw: String) -> String {
        raw.lowercased().changing(#"[,.;:!?]+(?=\s|$)"#) { _ in "" }
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public func validation(against entries: [Self]) -> String? {
        let name = Self.key(trigger)
        if name.isEmpty || expansion.trimmedForCleanup.isEmpty { return "Enter both a phrase and the text to insert." }
        if trigger.count > 100 || trigger.contains(where: \.isNewline) { return "Use a single trigger up to 100 characters." }
        if expansion.utf16.count > 16_384 { return "The expansion exceeds 16,384 characters." }
        if kind == .replacement && (expansion.contains(where: \.isNewline) || expansion.count > 160) {
            return "Use a snippet for multiple lines or longer text."
        }
        if Cleanup.standaloneCommand(name) != nil || Cleanup.literalSpeech(name) != nil ||
            name == "literal" || name.hasPrefix("literal ") || name.hasPrefix("dictate literally ") {
            return "This phrase is reserved for dictation commands."
        }
        if entries.contains(where: { $0.id != id && $0.kind == kind && Self.key($0.trigger) == name }) {
            return "That trigger is already in use."
        }
        return nil
    }

    public static func expansion(for input: String, in entries: [Self]) -> String? {
        guard !entries.isEmpty, input.utf8.count <= 420, !input.contains(where: \.isNewline),
              !input.trimmedForCleanup.hasSuffix("?") else { return nil }
        let key = key(input)
        let hits = entries.filter { $0.kind == .snippet && $0.enabled && Self.key($0.trigger) == key }
        guard hits.count == 1, let item = hits.first, item.validation(against: []) == nil else { return nil }
        return item.expansion
    }

    public static func replacements(_ entries: [Self]) -> [VocabularyEntry] {
        entries.compactMap { entry in
            guard entry.enabled, entry.kind == .replacement, entry.validation(against: []) == nil else { return nil }
            return VocabularyEntry(id: entry.id, phrase: entry.expansion, aliases: [entry.trigger])
        }
    }
}

public struct SnippetSuggestion: Identifiable, Sendable, Equatable {
    public let phrase: String
    public let count: Int
    public var id: String { phrase }

    /// Count distinct takes. No extra text database or persistent phrase log.
    /// Look at whole sentences as well as recurring starts, middles and endings.
    public static func find(in texts: [String], excluding saved: [VoiceShortcut] = []) -> [Self] {
        var phrases = [String: (sample: String, count: Int)]()
        let skip = Set(saved.map { $0.expansion.trimmedForCleanup.lowercased() })
        for value in texts.prefix(300) {
            guard (20...4096).contains(value.utf8.count), FieldContext.safe(value),
                  !value.hasCleanupMatch(#"@|://|\d{3}|[\\{}]|\b(?:account|medical|social security|confidential|bank|passport|routing number)\b"#),
                  !skip.contains(value.trimmedForCleanup.lowercased()) else { continue }
            var seen = Set<String>()
            func observe(_ sample: String) {
                guard (21...160).contains(sample.count) else { return }
                let key = sample.lowercased().trimmingCharacters(in: .punctuationCharacters)
                guard seen.insert(key).inserted else { return }
                phrases[key, default: (sample, 0)].count += 1
            }
            for part in SentenceUnits.parts(value).prefix(12) {
                let words = part.split(whereSeparator: \.isWhitespace)
                if (4...22).contains(words.count) { observe(part) }
                if words.count > 6 {
                    for start in 0...min(24, words.count - 6) {
                        observe(words[start..<(start + 6)].joined(separator: " "))
                    }
                }
            }
        }
        let sorted = phrases.values.filter { $0.count >= 3 }
            .sorted { $0.count == $1.count ? ($0.sample.count == $1.sample.count ? $0.sample < $1.sample :
                                              $0.sample.count > $1.sample.count) : $0.count > $1.count }
        var accepted: [Self] = []
        for result in sorted {
            let phrase = result.sample.lowercased().trimmingCharacters(in: .punctuationCharacters)
            let words = Set(phrase.split(whereSeparator: \.isWhitespace))
            guard !skip.contains(where: { $0.contains(phrase) }),
                  !accepted.contains(where: { existing in
                      let other = existing.phrase.lowercased()
                      return other.contains(phrase) || words.intersection(other.split(whereSeparator: \.isWhitespace)).count >= 4
                  }) else { continue }
            accepted.append(Self(phrase: result.sample, count: result.count))
            if accepted.count == 6 { break }
        }
        return accepted
    }
}
