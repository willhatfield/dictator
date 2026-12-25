import Foundation

public enum InputSensitivity: String, CaseIterable, Codable, Sendable {
    case standard, quiet, noisy
    public var title: String {
        switch self {
        case .standard: "Balanced"
        case .quiet: "Quiet speech"
        case .noisy: "Noisy room"
        }
    }
    /// Probability for a single 256 ms window. A positive decision retains
    /// the entire utterance, including all leading consonants and pauses.
    public var speechThreshold: Float {
        switch self {
        case .quiet: 0.035
        case .standard: 0.15
        case .noisy: 0.45
        }
    }
    var initial: Float { self == .quiet ? 0.00007 : self == .noisy ? 0.002 : 0.001 }
    func threshold(_ noise: Float) -> Float {
        switch self {
        case .standard: max(0.0014, min(noise * 2.6, 0.007))
        case .quiet: max(0.00012, min(noise * 1.9, 0.0012))
        case .noisy: max(0.0034, min(noise * 3, 0.016))
        }
    }
}

/// Energy gate over 20 ms frames. Preserve 240 ms before first voice and
/// 200 ms after last voice. No microphone runs ahead of the press.
public struct AudioBuffer {
    public private(set) var samples: [Float] = []
    private var analyzed = 0
    private var gate: EnergyGate
    private var soft: EnergyGate?
    private var softHead: Int?
    private var softTail = EnergyGate(.quiet)
    private var nextPreview = 16 * 16_000
    private let recognitionLeadIn: Bool
    private let live: Bool
    private let sensitivity: InputSensitivity
    private let rejectSteady: Bool
    private var lastPreviewVoice = 0
    // Both gates share the same samples and the same 20 ms RMS calculation.
    // The ordinary gate stays authoritative for normal speech. Very soft
    // takes can use the sensitive boundaries only with a second voice check.
    private struct EnergyGate {
        let sensitivity: InputSensitivity
        var first: Int?
        var last = 0
        var voiced = 0
        var noise: Float
        var priorRMS: Float = 0
        var strongest: Float = 0
        var weakest = Float.infinity
        var changes = 0

        init(_ sensitivity: InputSensitivity) {
            self.sensitivity = sensitivity
            noise = sensitivity.initial
        }

        mutating func inspect(_ rms: Float, at frame: Int) {
            guard rms.isFinite else { return }
            guard rms > sensitivity.threshold(noise) else {
                noise = noise * 0.94 + rms * 0.06
                return
            }
            strongest = max(strongest, rms)
            weakest = min(weakest, rms)
            if priorRMS > 0 && max(priorRMS, rms) > min(priorRMS, rms) * 1.18 { changes += 1 }
            priorRMS = rms
            if first == nil { first = frame }
            last = frame + 320
            voiced += 1
        }

        func detected(rejectSteady: Bool) -> Bool {
            guard voiced >= 4 else { return false }
            guard rejectSteady else { return true }
            let minimumChanges = voiced < 9 ? 1 : sensitivity == .noisy ? 4 : 2
            return changes >= minimumChanges && strongest > weakest * (sensitivity == .noisy ? 1.85 : 1.42)
        }
    }

    private var selected: EnergyGate {
        if let soft, (gate.strongest < 0.012 || !gate.detected(rejectSteady: rejectSteady)),
           soft.detected(rejectSteady: true) { return soft }
        return gate
    }
    /// A short word may be faint overall but contain a strong vowel.
    /// Cap automatic amplification by its loudest 20 ms speech frame. Never
    /// turn down the original signal or override an explicit Quiet choice.
    public var inputScale: Float {
        let voice = selected
        guard voice.sensitivity == .quiet else { return 1 }
        if sensitivity == .standard {
            // The sensitive gate can own the boundaries even when only
            // a single loud syllable passed the ordinary energy threshold.
            if voice.strongest >= 0.012 { return 1 }
            if shortSoftInput, voice.strongest > 0 {
                return min(6, max(1, 0.015 / voice.strongest))
            }
        }
        return 6
    }
    private var shortSoftInput: Bool {
        guard recognitionLeadIn, soft != nil || sensitivity == .quiet,
              selected.strongest < 0.025 else { return false }
        let lead = max(0, 1_280 - (first ?? 0))
        return min(samples.count, last + 3_200) - lowerBound + lead <= 35_200
    }
    private var first: Int? { softHead ?? selected.first }
    private var last: Int {
        let end = selected.last
        // Do not expand the normal 200 ms tail for one weak click.
        guard softTail.last - end > 3200, softTail.voiced >= 8,
              softTail.detected(rejectSteady: true) else { return end }
        return softTail.last
    }

    public init(recognitionLeadIn: Bool = false, sensitivity: InputSensitivity = .standard,
                rejectSteady: Bool = false, live: Bool = false, voiceDetector: Bool = false) {
        self.recognitionLeadIn = recognitionLeadIn
        self.sensitivity = sensitivity
        self.rejectSteady = rejectSteady
        self.live = live
        gate = EnergyGate(sensitivity)
        if voiceDetector && sensitivity == .standard && rejectSteady { soft = EnergyGate(.quiet) }
        if live { nextPreview = 20_000 }
        samples.reserveCapacity(160_000)
    }
    public var seconds: Double { Double(samples.count) / 16_000 }
    public var hasSpeech: Bool { selected.detected(rejectSteady: rejectSteady) }
    private var lowerBound: Int { max(0, (first ?? 0) - 3_840) }

    @discardableResult public mutating func append(_ batch: [Float]) -> Float {
        samples.append(contentsOf: batch)
        var peak: Float = 0
        while analyzed + 320 <= samples.count {
            let frame = samples[analyzed..<(analyzed + 320)]
            let rms = sqrt(frame.reduce(Float(0)) { $0 + $1 * $1 } / 320)
            peak = max(peak, rms)
            gate.inspect(rms, at: analyzed)
            if soft != nil {
                soft?.inspect(rms, at: analyzed)
                // Preserve a sustained soft introduction even when louder words
                // switch the rest of this take back to the ordinary gain.
                if gate.first == nil, softHead == nil, let soft, soft.voiced >= 8,
                   soft.detected(rejectSteady: true) { softHead = soft.first }
                if gate.last == analyzed + 320 { softTail = EnergyGate(.quiet) }
                else if gate.first != nil { softTail.inspect(rms, at: analyzed) }
            }
            analyzed += 320
        }
        if rejectSteady && gate.first == nil && !hasSpeech && analyzed > 16_000 * 8 {
            // Silence before first voice never needs an unbounded allocation.
            let discard = analyzed - 3_840
            samples.removeFirst(discard)
            analyzed -= discard
            // No retained detector state may refer to discarded samples.
            if soft != nil { soft = EnergyGate(.quiet); softHead = nil }
        }
        return min(1, sqrt(peak * (sensitivity == .quiet ? 40 : 7)))
    }

    public mutating func preview() -> [Float]? {
        guard hasSpeech, samples.count - lowerBound >= nextPreview else { return nil }
        if live {
            guard last > lastPreviewVoice else { return nil }
            lastPreviewVoice = last
            let duration = samples.count - lowerBound
            nextPreview = duration + (duration < 30 * 16_000 ? 28_000 : 52_000)
        } else { nextPreview += 12 * 16_000 }
        return input(through: samples.count)
    }

    public func finished() -> [Float] {
        guard hasSpeech else { return [] }
        return audio(through: samples.count)
    }

    /// A short silent prefix gives the recognizer context when the very first
    /// packet already contains a word. Never delay capture, replace real input
    /// or count the prefix as recorded time. Previews use the identical prefix.
    private func input(through end: Int) -> [Float] {
        let lead = recognitionLeadIn ? max(0, 1_280 - (first ?? 0)) : 0
        let audio = samples[lowerBound..<end]
        let gain = inputScale
        if lead == 0 && gain == 1 { return Array(audio) }
        var result = [Float]()
        result.reserveCapacity(lead + audio.count)
        result.append(contentsOf: repeatElement(0, count: lead))
        if gain != 1 {
            // The cache compares actual PCM bytes. An increase in volume can
            // switch back to unity gain without reusing a stale quiet window.
            for sample in audio { result.append(min(1, max(-1, sample * gain))) }
        } else { result.append(contentsOf: audio) }
        return result
    }

    private func audio(through end: Int) -> [Float] {
        var audio = input(through: min(last + 3200, end))
        if audio.count < 8000 { audio += [Float](repeating: 0, count: 8000 - audio.count) }
        // On a faint isolated word, short cuts can produce extra tokens.
        // Silence here is decoder context only. No microphone wait, change
        // to the recorded duration, or alteration of any captured sample.
        if shortSoftInput {
            let quiet = [Float](repeating: 0, count: 1_600)
            return quiet + audio + quiet
        }
        return audio
    }

    /// A candidate remains in the live buffer until recognition succeeds.
    /// Audio appended during recognition belongs to the following segment.
    public struct Segment: Sendable {
        public let pcm: [Float]
        fileprivate let end: Int
    }

    public func segment() -> Segment? {
        let threshold = lowerBound + 180 * 16_000
        guard hasSpeech, samples.count >= threshold else { return nil }

        // Find the quietest 160 ms in the last 4 s and split at its midpoint.
        // Leave at least 400 ms for the next segment even on immediate release.
        let frame = 320
        let searchStart = threshold - 4 * 16_000
        let searchEnd = threshold - 6_400
        var best = Float.infinity
        var cut = searchStart
        var energies = [Float](repeating: 0, count: 8)
        var energy: Float = 0
        for (i, index) in stride(from: searchStart, to: searchEnd, by: frame).enumerated() {
            let value = samples[index..<(index + frame)].reduce(Float(0)) { $0 + $1 * $1 }
            let slot = i % energies.count
            energy += value - energies[slot]
            energies[slot] = value
            if i >= energies.count - 1, energy <= best {
                best = energy
                cut = index + frame - (energies.count / 2) * frame
            }
        }
        return Segment(pcm: audio(through: cut), end: cut)
    }

    public mutating func commit(_ segment: Segment) {
        let tail = Array(samples[segment.end...])
        self = AudioBuffer(recognitionLeadIn: recognitionLeadIn, sensitivity: sensitivity,
                           rejectSteady: rejectSteady, live: live, voiceDetector: soft != nil)
        append(tail)
    }
}
