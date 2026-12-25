import Foundation
import FluidAudio
import LocalProtocol

/// Align only exact token spans. If ASR normalizes part of a word, omit the
/// corresponding cue instead of highlighting another word by accident.
func alignedCues(_ tokens: [TokenTiming], text: String) -> [WordCue] {
    guard !tokens.isEmpty, !text.isEmpty else { return [] }
    let source = text as NSString
    var cues = [WordCue]()
    var previousEnd: Double?
    var cursor = 0, start = 0, gap = 0, parts = 0
    var sum: Float = 0
    func flush() {
        if parts > 0, cursor > start {
            cues.append(WordCue(offset: start, length: cursor - start,
                                pauseMS: gap, confidence: sum / Float(parts)))
        }
        parts = 0
        sum = 0
    }
    for token in tokens {
        let piece = token.token.replacingOccurrences(of: "▁", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !piece.isEmpty, cursor < source.length else { continue }
        let search = NSRange(location: cursor, length: min(piece.utf16.count + 12, source.length - cursor))
        let hit = source.range(of: piece, options: .literal, range: search)
        guard hit.location != NSNotFound else { flush(); continue }
        if hit.location > cursor || parts == 0 {
            flush()
            start = hit.location
            let delay = token.startTime - (previousEnd ?? token.startTime)
            gap = delay.isFinite ? Int(min(60, max(0, delay)) * 1000) : 0
        }
        if piece.contains(where: { $0.isLetter || $0.isNumber }), token.confidence.isFinite {
            sum += min(1, max(0, token.confidence))
            parts += 1
            // A punctuation token may be emitted at the *end* of a long
            // silence. Only lexical tokens establish acoustic boundaries.
            previousEnd = min(token.endTime, token.startTime + 0.32)
        }
        cursor = NSMaxRange(hit)
    }
    flush()
    return cues
}
