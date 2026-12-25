import Foundation
import WhisperKit

/// Optional acoustic baseline. Run from the project root after downloading the
/// comparison weights. Only the small tokenizer may need a first-run fetch.
@main
enum KitBench {
    static func elapsed(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    // Match the normalization used by Comparison/compare.py for English fixtures.
    static func score(_ reference: String, _ output: String) -> (Int, Int) {
        func words(_ sentence: String) -> [Substring] {
            sentence.lowercased()
                .replacingOccurrences(of: #"\bmr\b"#, with: "mister", options: .regularExpression)
                .split { !$0.isASCII || (!$0.isLetter && !$0.isNumber) }
        }
        let expected = words(reference)
        let recognized = words(output)
        var row = Array(0...recognized.count)
        for (i, lhs) in expected.enumerated() {
            var next = [i + 1]
            for (j, rhs) in recognized.enumerated() {
                next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (lhs == rhs ? 0 : 1)))
            }
            row = next
        }
        return (row[recognized.count], expected.count)
    }

    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("KitBench failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() async throws {
        let arguments = CommandLine.arguments.dropFirst()
        let gpu = arguments.contains("--gpu")
        let base = URL(fileURLWithPath: arguments.first { $0 != "--gpu" } ?? ".bench", isDirectory: true)
        let model = base.appendingPathComponent("whisperkit-coreml/openai_whisper-large-v3-v20240930_turbo_632MB")
        let compute = gpu ? ModelComputeOptions(audioEncoderCompute: .cpuAndGPU, textDecoderCompute: .cpuAndGPU) : nil
        let config = WhisperKitConfig(
            modelFolder: model.path, tokenizerFolder: base.appendingPathComponent("kit-tokenizer"),
            computeOptions: compute, verbose: false, prewarm: false, load: true, download: false
        )
        let options = DecodingOptions(
            language: "en", temperature: 0, temperatureFallbackCount: 0,
            skipSpecialTokens: true, withoutTimestamps: true, chunkingStrategy: .vad
        )
        let fixtures = try ["short", "medium", "long"].map { name in
            let path = base.appendingPathComponent("fixtures/\(name).wav").path
            let reference = try String(contentsOf: base.appendingPathComponent("fixtures/\(name).txt"), encoding: .utf8)
            return (name, try AudioProcessor.loadAudioAsFloatArray(fromPath: path), reference)
        }
        let start = DispatchTime.now().uptimeNanoseconds
        let kit = try await WhisperKit(config)
        print("WhisperKit 1.2.0 \(model.lastPathComponent) gpu=\(gpu) load_ms=\(elapsed(start))")
        let warmup = DispatchTime.now().uptimeNanoseconds
        _ = try await kit.transcribe(audioArray: fixtures[0].1, decodeOptions: options)
        print("warmup_short_ms=\(elapsed(warmup))")
        for (name, audio, reference) in fixtures {
            var times: [Double] = []
            for iteration in 1...3 {
                let t = DispatchTime.now().uptimeNanoseconds
                let output = try await kit.transcribe(audioArray: audio, decodeOptions: options)
                let text = output.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                let ms = elapsed(t)
                times.append(ms)
                let (errors, count) = score(reference, text)
                print("\(name) trial=\(iteration) audio_s=\(Double(audio.count) / 16000) asr_ms=\(ms) errors=\(errors)/\(count) text=\(text)")
            }
            print("\(name) median_asr_ms=\(times.sorted()[1])")
        }
    }
}
