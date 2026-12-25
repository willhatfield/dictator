import Foundation
import NaturalLanguage

/// Language classification is performed by macOS, entirely on this device.
/// When the model switches language, leave that span in the recognizer's
/// spelling and punctuation. English filler and grammar rules can destroy
/// legitimate words such as "um" in German and Portuguese.
enum LanguagePass {
    static func preserve(_ text: String) -> Bool {
        if text.hasCleanupMatch(#"[\p{Han}\p{Hangul}\p{Hiragana}\p{Katakana}\p{Cyrillic}\p{Arabic}\p{Devanagari}\p{Hebrew}¿¡]"#) { return true }
        let words = text.split(whereSeparator: \.isWhitespace)
        let marked = text.hasCleanupMatch(#"[à-öø-ÿā-ž]|\b(?:hola|bonjour|gracias|hallo|merci|ciao|buenos|guten|obrigad[oa]|ich|nous|uma|por favor|buenas|buongiorno|und|für|schon)\b"#)
        if words.count < 4 && !marked && !text.hasCleanupMatch(#"^um (?:dia|bom|novo|outro|pouco)\b"#) { return false }
        // Skip language inference for common unambiguously English spans.
        if !marked && text.hasCleanupMatch(#"\b(?:the|should|would|could|i['’]m|don['’]t|won['’]t|you|your|what|which|this|that|please|because|they|there|where|when|through|their|before|with)\b"#) { return false }
        let detector = NLLanguageRecognizer()
        detector.processString(String(text.prefix(500)))
        let scores = detector.languageHypotheses(withMaximum: 2)
        guard let best = scores.max(by: { $0.value < $1.value }), best.key != .english,
              best.value >= (marked ? 0.68 : 0.92) else { return false }
        return true
    }

    static func segments(_ raw: String, email: Bool = false) -> [(text: String, preserve: Bool)] {
        func protected(_ sentence: String) -> Bool {
            preserve(sentence) && !(email && Cleanup.englishMailEdge(sentence))
        }
        let source = raw as NSString
        let ranges = SentenceUnits.ranges(raw)
        if ranges.count <= 1 { return [(raw, protected(raw))] }
        var groups = [(range: NSRange, preserve: Bool)]()
        for span in ranges {
            let foreign = protected(source.substring(with: span).trimmedForCleanup)
            if groups.last?.preserve == foreign {
                groups[groups.count - 1].range.length += span.length
            } else { groups.append((span, foreign)) }
        }
        return groups.map { (source.substring(with: $0.range), $0.preserve) }
    }
}
