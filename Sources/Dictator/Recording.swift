import Foundation
import DictatorCore

struct Take {
    var pcm: [Float]
    let prefix: String
    let activation: Double
    let seconds: Double
    let previewMS: Double
    var cues: [SpeechCue] = []
    var firstSampleMS: Double?
    var inputScale: Float = 1
    var canPersonalize = true
    var speechThreshold: Float? = InputSensitivity.standard.speechThreshold
}

/// Capture callbacks are serialized by Microphone. The lock also coordinates
/// cancellation and completion of background inference with the audio stream.
final class Recording: @unchecked Sendable {
    let id = UUID()
    let start = uptime()
    private let engine: SpeechEngine
    private var buffer: DictatorCore.AudioBuffer
    private let liveText: (@Sendable (UUID, String) -> Void)?
    private var resume: Take?
    private let canPersonalize: Bool
    private let speechThreshold: Float?
    private let lock = NSLock()
    private var first: Double?
    private var firstSampleMS: Double?
    private var lastLevel = 0.0
    private var previewMS = 0.0
    private var previewTask: Task<Void, Never>?
    private var sampleCount = 0
    private var segments: [String] = []
    private var cues: [SpeechCue] = []
    private var prefixLength = 0
    private var retryAfter = 0
    private var hasPreview = false
    private var cancelled = false
    private var closed = false

    init(engine: SpeechEngine, sensitivity: InputSensitivity = .standard, filterNoise: Bool = true,
         resuming: Take? = nil,
         liveText: (@Sendable (UUID, String) -> Void)? = nil) {
        self.engine = engine
        self.liveText = liveText
        resume = resuming
        canPersonalize = resuming?.canPersonalize ?? true
        speechThreshold = filterNoise ? sensitivity.speechThreshold : nil
        buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, sensitivity: sensitivity,
                                        rejectSteady: true, live: liveText != nil,
                                        voiceDetector: filterNoise && engine.hasVoiceDetector)
    }

    /// Anchor the two device-relative times to the same monotonic clock as
    /// the shortcut. Missing or stale hardware timestamps stay unavailable.
    func started(_ packet: Microphone.Startup) {
        let arrival = uptime()
        lock.withLock {
            guard first == nil, !closed, !cancelled else { return }
            first = arrival
            if let sample = packet.firstSampleMS {
                let offset = (arrival - start) * 1000 - (packet.firstBufferMS - sample)
                if offset >= 0 { firstSampleMS = offset }
            }
        }
    }

    func push(_ batch: [Float], level: (Float) -> Void, limit: () -> Void) {
        guard !batch.isEmpty else { return }
        lock.withLock {
            guard !closed, !cancelled else { return }
            let now = uptime()
            if first == nil { first = now }
            if let prior = resume {
                if !prior.prefix.isEmpty {
                    segments = [prior.prefix]
                    prefixLength = prior.prefix.utf16.count + 1
                    cues = prior.cues
                }
                sampleCount = Int(prior.seconds * 16_000)
                // Resumed audio is already decoder-ready. Restore the input
                // scale so quiet speech cannot be amplified twice.
                buffer.append(prior.inputScale == 1 ? prior.pcm : prior.pcm.map { $0 / prior.inputScale })
                buffer.append(Array(repeating: 0, count: 4_800))
                resume = nil
            }
            sampleCount += batch.count
            let value = buffer.append(batch)
            if now - lastLevel >= 0.045 { lastLevel = now; level(value) }
            if sampleCount > 7200 * 16_000 { closed = true; limit(); return }
            guard previewTask == nil, sampleCount >= retryAfter else { return }
            // Finalize one bounded window before its cached frames are evicted.
            // Do not publish or discard provisional audio on a failed decode.
            let segment = buffer.segment()
            guard let chunk = segment?.pcm ?? buffer.preview() else { return }
            previewTask = Task.detached(priority: .userInitiated) { [weak self, engine, id, speechThreshold] in
                let result = try? await engine.decode(chunk, session: id, final: segment != nil,
                                                      speechThreshold: speechThreshold)
                self?.previewCompleted(result, segment: segment)
                if Task.isCancelled { engine.forget(id) }
            }
        }
    }

    private func previewCompleted(_ result: SpeechEngine.Result?, segment: DictatorCore.AudioBuffer.Segment?) {
        lock.withLock {
            previewTask = nil
            guard !cancelled else { return }
            previewMS += result?.milliseconds ?? 0
            hasPreview = segment == nil
            if !closed, let liveText, let partial = result?.text, !partial.isEmpty {
                liveText(id, String(partial.suffix(155)))
            }
            guard let segment else { return }
            guard let text = result?.text, !text.isEmpty else {
                // Retry once during capture, then keep the full remaining PCM
                // for the final decode rather than repeatedly retrying a stall.
                retryAfter = retryAfter == 0 ? sampleCount + 10 * 16_000 : .max
                return
            }
            retryAfter = 0
            cues += (result?.cues ?? []).map { $0.shifted(by: prefixLength) }
            prefixLength += text.utf16.count + 1
            segments.append(text)
            buffer.commit(segment)
        }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            resume = nil
            previewTask?.cancel()
            cues.removeAll()
            segments.removeAll()
            buffer = DictatorCore.AudioBuffer()
            if previewTask == nil && hasPreview { engine.forget(id) }
            hasPreview = false
        }
    }

    func finish() async -> Take {
        let prior = lock.withLock { closed = true; return previewTask }
        await prior?.value
        return lock.withLock {
            let take = Take(pcm: buffer.finished(), prefix: segments.joined(separator: " "),
                            activation: ((first ?? start) - start) * 1000,
                            seconds: Double(sampleCount) / 16_000, previewMS: previewMS, cues: cues,
                            firstSampleMS: firstSampleMS, inputScale: buffer.inputScale,
                            canPersonalize: canPersonalize, speechThreshold: speechThreshold)
            cues.removeAll()
            segments.removeAll()
            buffer = DictatorCore.AudioBuffer()
            return take
        }
    }
}
