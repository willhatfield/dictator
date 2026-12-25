import CoreML
import FluidAudio
import Foundation

/// A recording-level veto for short non-stationary noise, after the energy
/// gate. Never start, stop or trim microphone capture from a classification.
struct VoiceDetector {
    let manager: VadManager

    init?(beside speechFolder: URL) async {
        let location = speechFolder.deletingLastPathComponent()
            .appendingPathComponent("VoiceActivity/silero-vad-unified-256ms-v6.2.1.mlmodelc")
        guard FileManager.default.fileExists(atPath: location.path) else { return nil }
        do {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuOnly
            let model = try MLModel(contentsOf: location, configuration: configuration)
            // Supplying MLModel explicitly avoids the network-loading initializer.
            manager = VadManager(config: .default, vadModel: model)
            let state = await manager.makeStreamState()
            _ = try await manager.processStreamingChunk([Float](repeating: 0, count: VadManager.chunkSize),
                                                        state: state)
        } catch { return nil }
    }

    func accepts(_ samples: [Float], threshold: Float) async -> Bool {
        guard threshold > 0, threshold <= 1 else { return true }
        // Never discard a take on an error or timeout.
        return await detect(samples, threshold: threshold, required: 1) ?? true
    }

    /// Only attempt a second decode with sustained evidence of speech.
    /// Skip the extra work on a timeout.
    func sustainedSpeech(_ samples: [Float]) async -> Bool {
        await detect(samples, threshold: 0.55, required: 3) == true
    }

    private func detect(_ samples: [Float], threshold: Float, required: Int) async -> Bool? {
        var positive = 0
        let start = ProcessInfo.processInfo.systemUptime
        do {
            var state = await manager.makeStreamState()
            let size = VadManager.chunkSize
            for index in stride(from: 0, to: samples.count, by: size) {
                if ProcessInfo.processInfo.systemUptime - start > 0.025 { return nil }
                var chunk = Array(samples[index..<min(index + size, samples.count)])
                if chunk.count < size { chunk += repeatElement(0, count: size - chunk.count) }
                let result = try await manager.processStreamingChunk(chunk, state: state)
                guard result.probability.isFinite else { return nil }
                if result.probability >= threshold {
                    positive += 1
                    if positive >= required { return true }
                } else if positive > 0 { positive -= 1 }
                state = result.state
            }
            return false
        } catch {
            return nil
        }
    }
}
