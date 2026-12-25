import Foundation
import FluidAudio
import LocalProtocol
import CoreML

@main struct Worker {
    static func main() async {
        // Isolate the binary stream from accidental third-party stdout logging.
        let output = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        let input = FileHandle.standardInput
        guard CommandLine.arguments.count == 4 else { return }
        let started = ProcessInfo.processInfo.systemUptime
        AppLogger.minimumLevel = .error
        AppLogger.mirrorsToConsole = false
        let manager = AsrManager()
        let speechFolder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let detector: VoiceDetector?
        do {
            let models = try AsrModels.loadLocal(
                from: speechFolder,
                version: .v3,
                encoderPrecision: CommandLine.arguments[2] == "int4" ? .int4 : .int8V2,
                encoderComputeUnits: CommandLine.arguments[3] == "gpu" ? .cpuAndGPU : .cpuAndNeuralEngine)
            try await manager.loadModels(models)
            var state = try TdtDecoderState()
            _ = try await manager.transcribe([Float](repeating: 0, count: 16000), decoderState: &state)
            detector = await VoiceDetector(beside: speechFolder)
            try output.send(Reply(ms: (ProcessInfo.processInfo.systemUptime - started) * 1000,
                                  hasVoiceDetector: detector != nil))
        } catch {
            try? output.send(Reply(failure: "Could not load Parakeet. Check model files or run install.sh again. \(error.localizedDescription)"))
            return
        }
        var session: UUID?
        var cache: BatchWindowReuseContext?
        while let request: Request = try? input.receive() {
            guard (0...128_000_000).contains(request.samples) else { return }
            let start = ProcessInfo.processInfo.systemUptime
            if request.samples == 0 {
                // A delayed cancellation must not evict a newer recording.
                if session == request.session { cache = nil; session = nil }
                do { try output.send(Reply()) } catch { return }
                continue
            }
            if session != request.session {
                session = request.session
                cache = request.final ? nil : BatchWindowReuseContext(maximumEntries: 32)
            }
            defer { if request.final { cache = nil; session = nil } }
            do {
                let pcm = try input.readExactly(request.samples * 4)
                let samples = pcm.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                if let detector, let threshold = request.speechThreshold,
                   !(await detector.accepts(samples, threshold: threshold)) {
                    try output.send(Reply(ms: (ProcessInfo.processInfo.systemUptime - start) * 1000,
                                          rejectedNoise: true))
                    continue
                }
                var state = try TdtDecoderState()
                let result = try await manager.transcribe(samples, decoderState: &state, reuse: cache)
                let hits = await cache?.statistics().hits ?? 0
                var speech = SpeechCoverage(result)
                if request.final, request.speechThreshold != nil, let detector {
                    await speech.checkEdges(in: samples, manager: manager, detector: detector)
                }
                let cues = request.final ? alignedCues(speech.timings, text: speech.text) : nil
                // A lone burst of noise can pass one low-threshold voice
                // frame and elicit a couple of weak tokens. Corroborate these
                // before delivery. Leave short commands and confident words alone.
                if let detector, request.speechThreshold != nil, samples.count >= 32_000,
                   let cues, (1...3).contains(cues.count), cues.allSatisfy({ $0.confidence < 0.5 }),
                   !(await detector.accepts(samples, threshold: 0.5)) {
                    try output.send(Reply(ms: (ProcessInfo.processInfo.systemUptime - start) * 1000,
                                          rejectedNoise: true))
                    continue
                }
                try output.send(Reply(speech.text, ms: (ProcessInfo.processInfo.systemUptime - start) * 1000,
                                      hits: hits, cues: cues))
            } catch {
                try? output.send(Reply(failure: "Speech recognition failed. \(error.localizedDescription)"))
            }
        }
    }
}
