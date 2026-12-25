import AVFoundation
import Foundation
import DictatorCore

private func tokens(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }
        .map { $0 == "mr" ? "mister" : String($0) }
}

private func errors(_ a: [String], _ b: [String]) -> Int {
    var row = Array(0...b.count)
    for (i, x) in a.enumerated() {
        var next = [i + 1]
        for (j, y) in b.enumerated() {
            next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x == y ? 0 : 1)))
        }
        row = next
    }
    return row.last!
}

private func pcm(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1,
          file.length > 0, file.length <= 128_000_000,
          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
    else { throw AppError("Use mono 16 kHz WAV files.") }
    try file.read(into: buffer)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

private func fmt(_ d: Double) -> String { String(format: "%.2f", d) }
func median(_ values: [Double]) -> Double {
    let ordered = values.sorted()
    return (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
}

private final class Peak: @unchecked Sendable {
    let lock = NSLock()
    private var maximum = 0.0
    private let source = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    init(_ engine: SpeechEngine) {
        source.schedule(deadline: .now(), repeating: .milliseconds(10))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let combined = Usage().megabytes + Usage(pid: engine.pid).megabytes
            lock.withLock { self.maximum = max(combined, self.maximum) }
        }
        source.resume()
    }
    func finish() -> Double { source.cancel(); return lock.withLock { maximum } }
}

@main struct Bench {
    static func main() async {
        do { try await run() }
        catch { print("Benchmark failed — \(error.localizedDescription)"); exit(1) }
    }
    static func run() async throws {
        let args = CommandLine.arguments
        if args.contains("--writing") {
            try await writingBench()
            return
        }
        if args.contains("--live-metrics") {
            try reportMeasurements()
            return
        }
        let folder = URL(fileURLWithPath: args.count > 1 ? args[1] : ".bench/fixtures", isDirectory: true)
        let tests = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "wav" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        guard !tests.isEmpty else { throw AppError("Missing benchmark WAVs.") }
        let executable = URL(fileURLWithPath: args[0]).deletingLastPathComponent().appendingPathComponent("DictatorASR")
        Cleanup.prewarm()
        try cleanupTests()
        let engine = SpeechEngine(executable: executable)
        let live = args.contains("--preview")
        let sensitivity: InputSensitivity = args.contains("--quiet") ? .quiet : .standard
        let options = WritingPreferences().resolve()
        defer { engine.shutdown() }
        let encoder = args.contains("--int4") ? DictatorCore.Encoder.int4 : .int8
        let device = args.contains("--gpu") ? Accelerator.gpu : .ane
        let peak = Peak(engine)
        let ms = try await engine.prepare(encoder, device)
        let idle = Usage(pid: engine.pid)
        print("Voice detector \(engine.hasVoiceDetector ? "ready" : "unavailable")")
        print("Parakeet v3 \(encoder.rawValue) \(device.rawValue) load+warm \(fmt(ms)) ms, idle worker \(fmt(idle.megabytes)) MiB")
        if args.contains("--commands") {
            try await checkCommands(engine, folder: folder, verbose: args.contains("--verbose"),
                                    levels: args.contains("--levels"))
            _ = peak.finish()
            return
        }
        if args.contains("--speech-in-noise") {
            try await speechInNoise(engine, tests: tests)
            _ = peak.finish()
            return
        }
        if args.contains("--noise") {
            for level in args.contains("--levels") ? [0, -20, -35, -45] : [0] {
                try await checkNoise(engine, tests: tests, level: level)
            }
            _ = peak.finish()
            return
        }
        if args.contains("--extended") {
            try await extended(engine, source: folder.appendingPathComponent("long.wav"), live: live)
            print("Sampled peak runner + worker RSS \(fmt(peak.finish())) MiB")
            return
        }
        if args.contains("--levels") {
            try await checkLevels(engine, tests: tests)
            _ = peak.finish()
            return
        }
        if args.contains("--onset") {
            try await checkFirstWords(engine)
            _ = peak.finish()
            return
        }
        for test in tests {
            let recorded = try pcm(test)
            let audio = sensitivity == .quiet ? recorded.map { $0 * 0.01 } : recorded
            let reference = try String(contentsOf: test.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)
            var raw = "", clean = ""
            var durations = [Double](), polishing = [Double](), tails = [Double]()
            var hits = 0
            let baseline = Usage(pid: engine.pid)
            let wall = uptime()
            for _ in 0..<3 {
                let result = try await engine.decode(audio)
                durations.append(result.milliseconds)
                raw = result.text
                let start = uptime()
                clean = await Cleanup.applyTimed(raw, options: options, cues: result.cues)
                polishing.append((uptime() - start) * 1000)
                // Simulate press and release. Do not count already completed preview work as tail latency.
                var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, sensitivity: sensitivity,
                                                     rejectSteady: true, live: live, voiceDetector: engine.hasVoiceDetector)
                let session = UUID()
                for index in stride(from: 0, to: audio.count, by: 640) {
                    buffer.append(Array(audio[index..<min(audio.count, index + 640)]))
                    if let part = buffer.preview() { _ = try await engine.decode(part, session: session, final: false, speechThreshold: sensitivity.speechThreshold) }
                }
                let release = uptime()
                let final = try await engine.decode(buffer.finished(), session: session, speechThreshold: sensitivity.speechThreshold)
                _ = await Cleanup.applyTimed(final.text, options: options, cues: final.cues)
                hits = final.reused
                tails.append((uptime() - release) * 1000)
                if final.text != raw {
                    print("Gated WER \(errors(tokens(reference), tokens(final.text)))/\(tokens(reference).count)")
                }
            }
            let cpu = (Usage(pid: engine.pid).cpuSeconds - baseline.cpuSeconds) / (uptime() - wall) * 100
            print("\(test.lastPathComponent) \(fmt(Double(audio.count)/16000)) s | batch \(fmt(median(durations))) ms | cleanup \(fmt(median(polishing))) ms | simulated tail to text \(fmt(median(tails))) ms | reused \(hits) | worker CPU \(fmt(cpu))%")
            print("Word errors raw/clean \(errors(tokens(reference), tokens(raw)))/\(errors(tokens(reference), tokens(clean))) of \(tokens(reference).count)")
            if args.contains("--verbose") { print(raw, "\n", clean) }
        }
        print("Sampled peak runner + worker RSS \(fmt(peak.finish())) MiB")
        let before = Usage(pid: engine.pid)
        let start = uptime()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let after = Usage(pid: engine.pid)
        print("Idle worker \(fmt(after.megabytes)) MiB, CPU \(fmt((after.cpuSeconds - before.cpuSeconds) / (uptime() - start) * 100))%")
        if args.contains("--recovery-test") {
            let old = engine.pid
            guard old > 0 else { throw AppError("No worker") }
            kill(old, SIGKILL)
            try await Task.sleep(nanoseconds: 100_000_000)
            let result = try await engine.decode(pcm(tests[0]))
            guard old != engine.pid, !result.text.isEmpty else { throw AppError("Worker recovery failed") }
            print("Worker recovery passed")
        }
        print("Real press-to-audio and release-to-insert measurements require permissioned dictations. See History.")
    }

    /// Test directory must contain only mono 16 kHz non-speech clips.
    static func checkNoise(_ engine: SpeechEngine, tests: [URL], level: Int) async throws {
        let scale = pow(Float(10), Float(level) / 20)
        guard engine.hasVoiceDetector else { throw AppError("Missing Silero voice model.") }
        for sensitivity in InputSensitivity.allCases {
            var gated = 0, vetoed = 0, empty = 0, transcribed = 0
            for test in tests {
                var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, sensitivity: sensitivity,
                                                    rejectSteady: true, voiceDetector: engine.hasVoiceDetector)
                buffer.append(try pcm(test).map { $0 * scale })
                let samples = buffer.finished()
                if samples.isEmpty { gated += 1; continue }
                let result = try await engine.decode(samples, speechThreshold: sensitivity.speechThreshold)
                if result.rejectedNoise { vetoed += 1 }
                else if result.text.isEmpty { empty += 1 }
                else { transcribed += 1; print("Nonempty result for \(test.lastPathComponent)") }
            }
            print("Gain \(level) dB · \(sensitivity.title) · \(tests.count) noises · energy \(gated) · detector \(vetoed) · ASR empty \(empty) · false text \(transcribed)")
        }
    }

    /// Mix only existing fixtures. One public utterance at two measured RMS
    /// ratios tests speech retention. Unmixed bookends check for extra words
    /// when the speech coverage check sees non-speech at either edge.
    static func speechInNoise(_ engine: SpeechEngine, tests: [URL]) async throws {
        let directory = URL(fileURLWithPath: ".bench/fixtures")
        let reference = try String(contentsOf: directory.appendingPathComponent("short.txt"), encoding: .utf8)
        let speech = try pcm(directory.appendingPathComponent("short.wav"))
        let expected = tokens(reference)
        func rms(_ signal: [Float]) -> Float {
            sqrt(signal.reduce(Float.zero) { $0 + $1 * $1 } / Float(signal.count))
        }
        let level = rms(speech)
        let noise = try tests.map(pcm)
        guard !expected.isEmpty, level > 0, noise.allSatisfy({ $0.count >= speech.count }) else {
            throw AppError("Use the standard speech and five-second noise fixtures.")
        }
        for name in ["Before", "After", "12 dB", "5 dB"] {
            var batchErrors = 0, fullErrors = 0, starts = 0, empty = 0
            var elapsed: [Double] = []
            for noiseClip in noise {
                let mixed: [Float]
                if name == "Before" { mixed = noiseClip + speech }
                else if name == "After" { mixed = speech + noiseClip }
                else {
                    let noisePart = Array(noiseClip.prefix(speech.count))
                    let ratio = pow(Float(10), (name == "12 dB" ? 12 : 5) / 20)
                    let gain = level / max(rms(noisePart) * ratio, 0.0000001)
                    let sum = zip(speech, noisePart).map { $0 + $1 * gain }
                    let peak = max(1, sum.reduce(Float.zero) { max($0, abs($1)) })
                    mixed = sum.map { $0 / peak }
                }
                var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, rejectSteady: true, voiceDetector: engine.hasVoiceDetector)
                buffer.append(mixed)
                let gated = buffer.finished()
                let baseline = try await engine.decode(gated)
                let result = try await engine.decode(gated, speechThreshold: InputSensitivity.standard.speechThreshold)
                let words = tokens(result.text)
                if words.first == expected.first { starts += 1 }
                if words.isEmpty { empty += 1 }
                batchErrors += errors(expected, tokens(baseline.text))
                fullErrors += errors(expected, words)
                elapsed.append(result.milliseconds)
            }
            print("\(name) · \(tests.count) clips · correct start \(starts) · empty \(empty) · errors without/with voice checks \(batchErrors)/\(fullErrors) of \(expected.count * tests.count) · \(fmt(median(elapsed))) ms median")
        }
    }

    /// Feed six copies of the public long sample as one recording, using the
    /// production split points, cache, gating, cue offsets and final cleanup.
    /// Fast-forward through wall-clock silences and await each preview.
    static func extended(_ engine: SpeechEngine, source: URL, live: Bool) async throws {
        let pcm = try pcm(source)
        let reference = try String(contentsOf: source.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)
        let sensitivity = InputSensitivity.standard
        let id = UUID()
        var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, sensitivity: sensitivity, rejectSteady: true, live: live, voiceDetector: engine.hasVoiceDetector)
        var words = "", cues: [SpeechCue] = [], windows = 0, previews = 0, reuse = 0
        let count = 6
        func append(_ response: SpeechEngine.Result) {
            guard !response.text.isEmpty else { return }
            let offset = words.isEmpty ? 0 : words.utf16.count + 1
            cues += response.cues.map { $0.shifted(by: offset) }
            if !words.isEmpty { words.append(" ") }
            words += response.text
            reuse += response.reused
        }
        for _ in 0..<count {
            for index in stride(from: 0, to: pcm.count, by: 640) {
                buffer.append(Array(pcm[index..<min(pcm.count, index + 640)]))
                if let chunk = buffer.segment() {
                    let reply = try await engine.decode(chunk.pcm, session: id, speechThreshold: sensitivity.speechThreshold)
                    guard !reply.text.isEmpty else { throw AppError("Empty rolling segment.") }
                    append(reply)
                    buffer.commit(chunk)
                    windows += 1
                } else if let part = buffer.preview() {
                    _ = try await engine.decode(part, session: id, final: false, speechThreshold: sensitivity.speechThreshold)
                    previews += 1
                }
            }
        }
        let release = uptime()
        append(try await engine.decode(buffer.finished(), session: id, speechThreshold: sensitivity.speechThreshold))
        let cleanupStart = uptime()
        let clean = await Cleanup.applyTimed(words, options: WritingPreferences().resolve(), cues: cues)
        let end = uptime()
        let expected = tokens(String(repeating: reference + " ", count: count))
        let paragraphs = clean.components(separatedBy: "\n\n").count
        print("Extended \(fmt(Double(pcm.count * count) / 16000)) s · \(windows) committed · \(previews) previews · \(reuse) reused · \(cues.count) cues · \(paragraphs) paragraphs")
        print("Word errors raw/clean \(errors(expected, tokens(words)))/\(errors(expected, tokens(clean))) of \(expected.count)")
        print("Simulated tail to text \(fmt((end - release) * 1000)) ms including cleanup \(fmt((end - cleanupStart) * 1000)) ms")
        guard windows > 0, !cues.isEmpty, paragraphs >= 4, tokens(words) == tokens(clean),
              cues.allSatisfy({ $0.offset >= 0 && $0.offset + $0.length <= words.utf16.count })
        else { throw AppError("Long-take structure, vocabulary or alignment regression.") }
    }

    /// Real recorded words from Wikimedia Commons. The joined phrases are
    /// intentionally slow. These are classification checks only, with no editor.
    static func checkCommands(_ engine: SpeechEngine, folder: URL, verbose: Bool, levels: Bool) async throws {
        let commands: [(String, SpokenCommand)] = [
            ("comma", .literal(",")), ("period", .literal(".")), ("colon", .literal(":")),
            ("continue", .continueText), ("new line", .literal("\n")), ("new paragraph", .literal("\n\n")),
            ("bullet point", .literal("• ")), ("question mark", .literal("?")),
            ("delete that", .deleteThat), ("scratch that", .deleteThat)
        ]
        let controls = ["hello", "line", "point", "thanks"]
        let clips = try (commands.map(\.0) + controls).map { phrase in
            try phrase.split(separator: " ").flatMap { try pcm(folder.appendingPathComponent(String($0) + ".wav")) }
        }
        let gains = levels ? [-30, -35, -40, -45, -50] : [-40]
        let trials = [("original", 0), ("immediate", 0), ("cut 50 ms", 0)] + gains.map { ("\($0) dB", $0) }
        for (scenario, gain) in trials {
            let scale = pow(Float(10), Float(gain) / 20)
            var recognized = 0, controlMatches = 0, otherCommands = 0, ms = [Double]()
            for (index, frames) in clips.enumerated() {
                let cut: Int
                if scenario == "immediate" || scenario == "cut 50 ms" {
                    let voice = stride(from: 0, through: frames.count - 320, by: 320).first { i in
                        sqrt(frames[i..<(i + 320)].reduce(Float(0)) { $0 + $1 * $1 } / 320) > 0.0026
                    } ?? 0
                    cut = min(frames.count, voice + (scenario == "cut 50 ms" ? 800 : 0))
                } else { cut = 0 }
                var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, rejectSteady: true,
                                                     voiceDetector: engine.hasVoiceDetector)
                for i in stride(from: cut, to: frames.count, by: 640) {
                    let slice = frames[i..<min(i + 640, frames.count)]
                    buffer.append(scale != 1 ? slice.map { $0 * scale } : Array(slice))
                }
                let result = try await engine.decode(buffer.finished(), speechThreshold: InputSensitivity.standard.speechThreshold)
                ms.append(result.milliseconds)
                let action = Cleanup.standaloneCommand(result.text)
                if index < commands.count {
                    let (phrase, expected) = commands[index]
                    if action == expected { recognized += 1 }
                    else if action != nil { otherCommands += 1 }
                    if verbose && action != expected { print("\(phrase) returned \(result.text.debugDescription)") }
                } else {
                    let word = controls[index - commands.count]
                    if action != nil { otherCommands += 1 }
                    if tokens(result.text) == [word] { controlMatches += 1 }
                    else if verbose { print("\(word) returned \(result.text.debugDescription)") }
                }
            }
            print("Commands \(scenario) · correct \(recognized)/\(commands.count) · ordinary replies \(controlMatches)/\(controls.count) · wrong commands \(otherCommands) · \(fmt(median(ms))) ms median")
            guard otherCommands == 0 else { throw AppError("An unintended command was recognized.") }
        }
    }

    /// Attenuate the source recordings before the energy gate. Use the
    /// original text for all cases. No microphone access or speaker output.
    static func checkLevels(_ engine: SpeechEngine, tests: [URL]) async throws {
        let inputs = try tests.map { url in
            let speech = try pcm(url)
            let text = try String(contentsOf: url.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)
            return (speech, tokens(text))
        }
        let wordCount = inputs.reduce(0) { $0 + $1.1.count }
        for level in [0, -20, -30, -35, -40, -45, -50] {
            let scale = pow(Float(10), Float(level) / 20)
            for sensitivity in [InputSensitivity.standard, .quiet] {
                var lost = 0, leading = 0, trailing = 0, empty = 0
                for (source, reference) in inputs {
                    var buffer = DictatorCore.AudioBuffer(recognitionLeadIn: true, sensitivity: sensitivity, rejectSteady: true, voiceDetector: engine.hasVoiceDetector)
                    for start in stride(from: 0, to: source.count, by: 640) {
                        buffer.append(source[start..<min(start + 640, source.count)].map { $0 * scale })
                    }
                    let samples = buffer.finished()
                    var result = [String]()
                    if !samples.isEmpty {
                        let reply = try await engine.decode(samples, speechThreshold: sensitivity.speechThreshold)
                        result = tokens(reply.text)
                    }
                    if result.isEmpty { empty += 1 }
                    if result.first == reference.first { leading += 1 }
                    if result.last == reference.last { trailing += 1 }
                    lost += errors(reference, result)
                }
                print("Gain \(level) dB · \(sensitivity.title) · \(inputs.count) clips · first \(leading) · last \(trailing) · empty \(empty) · errors \(lost)/\(wordCount)")
            }
        }
    }

    /// Clip the beginning of real, public test speech. No microphone or
    /// production history involved. A detected onset is an approximation.
    static func checkFirstWords(_ engine: SpeechEngine) async throws {
        let root = URL(fileURLWithPath: ".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary")
        let clips = [("quilter-possessive", "nor"), ("sort-of-shell", "the"),
                     ("quilter", "mister"), ("solanki", "police")]
        let cuts = [0, 20, 50, 75, 105, 150, 385, 490]
        let pads = [0, 80, 160]
        var counts = Array(repeating: Array(repeating: 0, count: pads.count), count: cuts.count)
        for (name, word) in clips {
            let frames = try pcm(root.appendingPathComponent(name + ".wav"))
            guard let start = stride(from: 0, through: frames.count - 320, by: 320).first(where: { i in
                let power = frames[i..<(i + 320)].reduce(Float(0)) { $0 + $1 * $1 }
                return sqrt(power / 320) > 0.0026
            }) else { throw AppError("Missing speech in onset fixture.") }
            print("\(name) · first above-threshold frame at \(start / 16) ms")
            for (index, cut) in cuts.enumerated() {
                for (column, pad) in pads.enumerated() {
                    let clipped = [Float](repeating: 0, count: pad * 16) + frames.dropFirst(start + cut * 16)
                    let reply = try await engine.decode(Array(clipped), speechThreshold: InputSensitivity.standard.speechThreshold)
                    if tokens(reply.text).first == word { counts[index][column] += 1 }
                }
            }
        }
        print("Correct first word out of \(clips.count) · columns for silent prefix (ms) \(pads)")
        for (i, cut) in cuts.enumerated() { print("Cut \(cut) ms · \(counts[i])") }
    }

    // Process only the local app journal. Never print recorded text.
    static func reportMeasurements() throws {
        var last: Int?
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--last") {
            guard flag + 1 < args.count, let n = Int(args[flag + 1]), n > 0 else {
                throw AppError("Supply a positive number of dictations after --last.")
            }
            last = n
        }
        var since: Date?
        if let flag = args.firstIndex(of: "--since") {
            guard flag + 1 < args.count, let value = ISO8601DateFormatter().date(from: args[flag + 1]) else {
                throw AppError("Use an ISO 8601 time with a zone after --since.")
            }
            since = value
        }
        var items = try Journal.timings(directory: supportFolder, last: last, since: since)
        print("Attempts \(items.count), dispatched \(items.filter(\.delivered).count), saved for recovery \(items.filter { !$0.delivered }.count)")
        items = items.filter(\.delivered)
        guard !items.isEmpty else {
            print("No delivered dictations yet. Grant permissions and dictate into a text field to collect real timings.")
            return
        }
        for (title, range) in [("Short", 0.0..<6.0), ("Typical", 6.0..<25.0), ("Long", 25.0..<Double.infinity)] {
            let subset = items.filter { range.contains($0.seconds) }
            guard !subset.isEmpty else { continue }
            func metrics(_ unsorted: [Double]) -> String {
                let values = unsorted.sorted()
                let p95 = values[Int(ceil(Double(values.count) * 0.95)) - 1]
                let mid = (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
                return "\(fmt(mid))/\(fmt(p95))"
            }
            let samples = subset.compactMap(\.firstSampleMS)
            let sampleInfo = samples.isEmpty ? "" : "press to sample \(metrics(samples)) (n=\(samples.count)), "
            let starts = subset.map(\.activationMS)
            print("\(title) n=\(subset.count) median/p95 ms, " + sampleInfo +
                  "press to first buffer \(metrics(starts)) (\(starts.filter { $0 < 50 }.count) under 50 ms), " +
                  "ASR \(metrics(subset.map(\.recognitionMS))), cleanup \(metrics(subset.map(\.cleanupMS))), " +
                  "release to write or paste \(metrics(subset.map(\.insertionMS)))")
            let confirmed = subset.compactMap(\.confirmedMS)
            if !confirmed.isEmpty {
                print("  Release to verified text \(metrics(confirmed)) ms (n=\(confirmed.count))")
            }
        }
    }

    static func cleanupTests() throws {
        try evaluateCleanup("cases")
        try evaluateCleanup("check")
        let terms = [("Exxon mobile","ExxonMobil"), ("new salt number","Nusselt number"), ("risk five","RISC-V"),
                     ("pie torch","PyTorch"), ("W Madison","UW–Madison"), ("e c n l","ECNL")]
        let recognized = terms.filter { Cleanup.apply($0.0).contains($0.1) }.count
        let edits = terms.filter { Cleanup.inferCorrection(original: $0.0, edited: $0.1)?.replacement == $0.1 }.count
        let rejected = [("Let's meet Monday","Let's meet Friday"),("a new idea","summarize this document"),
                        ("We should leave","I might stay"),("abc","abc")]
        let negatives = rejected.filter { Cleanup.inferCorrection(original: $0.0, edited: $0.1) == nil }.count
        print("Technical aliases (text) \(recognized)/\(terms.count), corrections \(edits)/\(terms.count), rejected rewrites \(negatives)/\(rejected.count)")
    }

    static func evaluateCleanup(_ suite: String) throws {
        let cases = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: URL(fileURLWithPath: "Comparison/\(suite).json")))
        _ = Cleanup.apply("test")
        var times = [Double]()
        var exact = 0
        for row in cases {
            let start = uptime()
            let result = Cleanup.apply(row[0])
            times.append((uptime() - start) * 1000)
            if result == row[1] { exact += 1 } else { print("Cleanup mismatch: \(result)") }
        }
        print("Cleanup \(suite) exact \(exact)/\(cases.count), median \(fmt(median(times))) ms")
    }
}
