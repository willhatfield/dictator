import Foundation

/// Keep quoted and explicitly spelled text out of destructive passes, including
/// built-in dictionary aliases. Restore it before final typography. No index or
/// text escapes the current call.
struct QuotedSpeech {
    // Match a quoted span at word boundaries, including contractions inside
    // it. Never pair the apostrophes in two unrelated names or contractions.
    static let singleQuote = #"(?<=')(?<![\p{L}\p{M}\d]')(?=[^\s'])(?:[^'\r\n]++|'(?=[\p{L}\p{M}\d]))++(?='(?![\p{L}\p{M}\d]))"#

    let masked: String
    private let spans: [String]
    init(_ raw: String) {
        let couldQuote = raw.utf8.contains { $0 == 34 || $0 == 39 || $0 == 96 || $0 == 194 || $0 == 226 }
        guard couldQuote ||
                raw.hasCleanupMatch(#"\b(?:spell(?:ing|ed)?|initials?|variables?|triangle|separate letters|letter by letter|chapter|alphabet)\b"#)
        else { masked = raw; spans = []; return }
        guard !raw.unicodeScalars.contains(where: { (0xE000...0xE0FF).contains($0.value) }) else {
            masked = raw; spans = []; return
        }
        var values = [String]()
        let quote = #"(?<=“)[^”\n]+(?=”)|(?<=\x22)[^\x22\n]+(?=\x22)|(?<=`)[^`\n]+(?=`)|(?<=‘)(?:[^’\r\n]++|’(?=[\p{L}\p{M}\d]))++(?=’)|(?<=«)[^»\n]+(?=»)|(?<=‹)[^›\n]+(?=›)|"# + Self.singleQuote
        let deliberate = #"\b(?:spell(?:ing|ed)?|initials?|variables?|triangle|separate letters|letter by letter|chapter|alphabet)\b[^.!?\n]{0,42}?\b(?:[a-z]\.?[ -]){1,11}[a-z]\.?(?![a-z])"#
        masked = raw.changing(quote + "|" + deliberate) { match in
            guard values.count < 256, let marker = UnicodeScalar(0xE000 + values.count) else { return match[0] }
            values.append(match[0])
            return String(marker)
        }
        spans = values
    }

    func restore(_ text: String) -> String {
        guard !spans.isEmpty else { return text }
        return text.changing(#"[\x{E000}-\x{E0FF}]"#) {
            guard let code = $0[0].unicodeScalars.first else { return $0[0] }
            let position = Int(code.value) - 0xE000
            return spans.indices.contains(position) ? spans[position] : $0[0]
        }
    }
}

