import Foundation

extension Cleanup {
    /// Pass only the text inside the tracked insertion, after the edit settles.
    /// Compatibility helper for older clients. The live learner uses EditLearning.
    public static func inferCorrection(original: String, edited: String) -> LearnedCorrection? {
        guard original != edited, !original.isEmpty, !edited.isEmpty,
              original.utf8.count <= 8_192, edited.utf8.count <= 8_192,
              !original.hasCleanupMatch(sensitiveContext), !edited.hasCleanupMatch(sensitiveContext)
        else { return nil }

        // Keep punctuation and line changes out of the diff so a changed period
        // doesn't become part of an otherwise useful term.
        let surrounding = CharacterSet(charactersIn: ".,!?;:\"“”()[]{}")
        func words(_ text: String) -> [String] {
            text.split(whereSeparator: \.isWhitespace)
                .map { String($0).trimmingCharacters(in: surrounding) }
                .filter { !$0.isEmpty }
        }
        let old = words(original), new = words(edited)
        var start = 0, endOld = old.count, endNew = new.count
        while start < min(endOld, endNew), old[start] == new[start] { start += 1 }
        while min(endOld, endNew) > start, old[endOld - 1] == new[endNew - 1] {
            endOld -= 1
            endNew -= 1
        }
        guard (1...4).contains(endOld - start), (1...4).contains(endNew - start) else { return nil }

        // Keep the technical noun in "new salt number" => "Nusselt number".
        // Learning "new salt" alone could interfere with everyday dictation.
        if endOld < old.count, ["number", "law", "laws", "notation", "equilibrium"].contains(old[endOld].lowercased()) {
            endOld += 1
            endNew += 1
        }
        let before = old[start..<endOld].joined(separator: " ")
        let after = new[start..<endNew].joined(separator: " ")
        guard before != after, before.count <= 40, after.count <= 40,
              before.hasCleanupMatch(validTerm), after.hasCleanupMatch(validTerm)
        else { return nil }

        let left = before.lowercased().filter(\.isLetter)
        let right = after.lowercased().filter(\.isLetter)
        guard min(left.count, right.count) >= 3 else { return nil }

        let correction = LearnedCorrection(original: before, replacement: after, review: .pending)
        if VocabularyEntry.defaults.contains(where: {
            $0.phrase == after && $0.aliases.contains { $0.lowercased() == before.lowercased() }
        }) { return correction }

        // Restrict learned phrases to terms and acronyms. Exclude sentence
        // fragments, combined edits, and changes that could still be in progress.
        let beforeWords = old[start..<endOld].map { $0.lowercased() }
        let afterWords = new[start..<endNew].map { $0.lowercased() }
        guard stopWords.isDisjoint(with: beforeWords + afterWords) else { return nil }
        if left == right {
            // A simple shift to sentence case is almost always editing.
            if before.dropFirst() == after.dropFirst(), before.first?.isLowercase == true,
               after.first?.isUppercase == true, start == 0 { return nil }
            return correction
        }

        // No unrelated multi-word rewrites. Only accept high lexical similarity
        // or small spelling changes characteristic of transcription errors.
        guard min(left.count, right.count) >= 5,
              !left.hasPrefix(right), !right.hasPrefix(left),
              !beforeWords.dropFirst().dropLast().contains(where: afterWords.contains),
              editDistance(left, right) <= min(3, max(left.count, right.count) / 4)
        else { return nil }
        return correction
    }

    private static let stopWords: Set<String> = [
        "a", "an", "the", "it", "we", "i", "to", "is", "at", "and", "as", "of", "in", "on", "with", "my",
        "your", "this", "that", "for", "so", "but", "not", "no", "yes", "or", "you", "are", "was", "were",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "yesterday", "tomorrow", "today"
    ]
    private static let sensitiveContext = #"\b(?:pass(?:word|code|phrase|key)s?|pin|sign[- ]?in|log[- ]?in|auth(?:entication)?|(?:access|security|verification) code|one[- ]time|otp|2fa|mfa|secret|private key|api key|credit card|cvv|cvc|social security|seed phrase|recovery (?:code|key|phrase)|token)\b|@|://|\d{4}"#
    private static let validTerm = #"\A\p{L}[\p{L}\p{M} '’+.#–-]{0,39}\z"#

    static func editDistance(_ a: String, _ b: String) -> Int {
        let right = Array(b)
        var row = Array(0...right.count)
        for (i, char) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for j in right.indices {
                let saved = row[j + 1]
                row[j + 1] = min(row[j] + 1, saved + 1, diagonal + (char == right[j] ? 0 : 1))
                diagonal = saved
            }
        }
        return row[right.count]
    }
}

public enum CorrectionReview {
    /// Reject a specific pair for its remaining observation window. A different
    /// replacement is new evidence. Ordinary edits cannot overwrite an approval.
    public static func observing(_ item: LearnedCorrection, in entries: [LearnedCorrection],
                                 manual: Bool = false) -> [LearnedCorrection] {
        var result = entries
        var incoming = item
        incoming.review = manual ? .approved : .pending
        if manual { incoming.count = max(3, item.count) }
        if let index = result.firstIndex(where: { $0.original.caseInsensitiveCompare(item.original) == .orderedSame }) {
            let old = result[index]
            if manual { result[index] = incoming }
            else if old.active || old.review == .rejected && old.replacement == item.replacement { return entries }
            else if old.replacement == item.replacement {
                result[index].count += 1
                result[index].review = .pending
                result[index].observedAt = Date()
            } else { result[index] = incoming }
        } else { result.append(incoming) }
        return result
    }

    public static func approvedDictionary(_ item: LearnedCorrection, entries: [VocabularyEntry]) -> [VocabularyEntry] {
        var result = entries
        let index = result.firstIndex { $0.phrase.caseInsensitiveCompare(item.replacement) == .orderedSame }
        var term = index.map { result.remove(at: $0) } ?? VocabularyEntry(phrase: item.replacement)
        term.phrase = item.replacement
        if !term.aliases.contains(where: { $0.caseInsensitiveCompare(item.original) == .orderedSame }) {
            term.aliases.append(item.original)
        }
        result.insert(term, at: 0)
        return result
    }
}
