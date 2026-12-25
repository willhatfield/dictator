import FluidAudio
import Foundation

/// A large jump in recording level or language can make the recognizer omit
/// a complete phrase. Recover only audio outside the emitted word times.
struct SpeechCoverage {
    var text: String
    var timings: [TokenTiming]

    init(_ result: ASRResult) {
        text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        timings = result.tokenTimings ?? []
    }

    private static func lexical(_ token: TokenTiming) -> Bool {
        token.startTime.isFinite && token.endTime.isFinite &&
            token.token.contains(where: { $0.isLetter || $0.isNumber })
    }

    private static let rate = 16_000

    mutating func checkEdges(in audio: [Float], manager: AsrManager, detector: VoiceDetector) async {
        guard audio.count > 2 * Self.rate, !text.isEmpty,
              let first = timings.first(where: Self.lexical), let last = timings.last(where: Self.lexical),
              first.startTime >= 0, last.startTime >= first.startTime else { return }
        let duration = Double(audio.count) / Double(Self.rate)
        // Protect the onset and release of the nearest already-recognized
        // words. A punctuation token may lag well behind speech.
        let before = first.startTime - 0.16
        let after = max(last.startTime + 0.4, last.endTime + 0.08)
        if before >= 1.6, before < duration,
           let part = await Self.recover(audio, from: 0, to: min(12, before), manager: manager, detector: detector) {
            text = part.text + " " + text
            timings = part.timings + timings
        }
        if duration - after >= 1.6,
           let part = await Self.recover(audio, from: max(after, duration - 12), to: duration,
                                         manager: manager, detector: detector) {
            text += " " + part.text
            timings += part.timings
        }
    }

    private static func recover(_ audio: [Float], from start: Double, to end: Double,
                                manager: AsrManager, detector: VoiceDetector) async -> Self? {
        let lo = max(0, Int(start * Double(rate)))
        let hi = min(audio.count, Int(end * Double(rate)))
        guard hi - lo >= rate else { return nil }
        var clip = Array(audio[lo..<hi])
        // A loud sentence elsewhere in the take can mask a very soft phrase.
        // Apply the quiet setting's gain only to this isolated low-level edge.
        if !clip.contains(where: { abs($0) > 0.03 }) { clip = clip.map { $0 * 6 } }
        guard await detector.sustainedSpeech(clip) else { return nil }
        do {
            var state = try TdtDecoderState()
            let result = try await manager.transcribe(clip, decoderState: &state)
            var candidate = Self(result)
            let words = candidate.timings.filter(lexical)
            guard words.count >= 3, let first = words.first, let last = words.last,
                  last.startTime - first.startTime >= 0.5,
                  words.reduce(Float(0), { $0 + $1.confidence }) >= 0.55 * Float(words.count),
                  candidate.text.split(whereSeparator: \.isWhitespace).count >= 3 else { return nil }
            if lo > 0 {
                let offset = Double(lo) / Double(rate)
                candidate.timings = candidate.timings.map {
                    TokenTiming(token: $0.token, tokenId: $0.tokenId, startTime: offset + $0.startTime,
                                endTime: offset + $0.endTime, confidence: $0.confidence)
                }
            }
            return candidate
        } catch {
            // A failed supplemental pass must never turn a valid result into an error.
            return nil
        }
    }
}
