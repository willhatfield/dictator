import Foundation
import LocalProtocol
import Darwin

public typealias SpeechCue = LocalProtocol.WordCue

public enum Encoder: String, Codable, CaseIterable, Sendable {
    case int8, int4
    public var title: String { self == .int8 ? "8-bit • Higher fidelity" : "4-bit • Compact" }
}
public enum Accelerator: String, Codable, CaseIterable, Sendable {
    case ane, gpu
    public var title: String { self == .ane ? "Neural Engine" : "GPU" }
}

public struct AppError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct Usage: Sendable {
    public let megabytes: Double
    public let cpuSeconds: Double
    public init(pid: pid_t = getpid()) {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else {
            megabytes = 0
            cpuSeconds = .nan
            return
        }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        megabytes = Double(info.pti_resident_size) / 1_048_576
        cpuSeconds = Double(info.pti_total_user + info.pti_total_system) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }
}

// Shared with the installer and uninstaller. Keep application data local to this user.
public let supportFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Dictator", isDirectory: true)
public func uptime() -> Double { ProcessInfo.processInfo.systemUptime }

/// Blocking pipe I/O always runs on a dedicated serial queue. The worker is
/// replaceable independently of the menu, permissions and active recording.
public final class SpeechEngine: @unchecked Sendable {
    public struct Result: Sendable {
        public let text: String
        public let milliseconds: Double
        public let reused: Int
        public let cues: [SpeechCue]
        public let rejectedNoise: Bool
    }
    private let queue = DispatchQueue(label: "Dictator.inference", qos: .userInitiated)
    private let lock = NSLock()
    private let executable: URL
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var model: Encoder = .int8
    private var device: Accelerator = .ane
    private var warming: Double = 0
    private var stopped = false
    private var voiceDetector = false
    public var hasVoiceDetector: Bool { lock.withLock { voiceDetector } }

    public init(executable: URL) {
        self.executable = executable
        signal(SIGPIPE, SIG_IGN)
    }

    public var pid: pid_t { lock.withLock { process?.processIdentifier ?? 0 } }

    public func shutdown() {
        lock.withLock {
            stopped = true
            if let process, process.isRunning { process.terminate() }
        }
    }

    public func reload() { queue.async { self.disconnect() } }

    public func prepare(_ model: Encoder, _ device: Accelerator) async throws -> Double {
        try await perform {
            if self.model != model || self.device != device { self.disconnect() }
            self.model = model
            self.device = device
            try self.ensureReady()
            return self.warming
        }
    }

    private func perform<T>(_ job: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Swift.Result { try job() }) }
        }
    }

    private func disconnect() {
        try? input?.close()
        try? output?.close()
        input = nil
        output = nil
        lock.withLock {
            if let process, process.isRunning { process.terminate() }
            process = nil
            voiceDetector = false
        }
    }

    private func ensureReady() throws {
        if lock.withLock({ process?.isRunning == true && !stopped }) { return }
        disconnect()
        let next = Process()
        next.executableURL = executable
        next.arguments = [supportFolder.appendingPathComponent("Parakeet").path, model.rawValue, device.rawValue]
        let incoming = Pipe(), outgoing = Pipe()
        next.standardInput = outgoing
        next.standardOutput = incoming
        next.standardError = FileHandle.nullDevice
        try lock.withLock {
            guard !stopped else { throw CancellationError() }
            try next.run()
            process = next
        }
        output = incoming.fileHandleForReading
        input = outgoing.fileHandleForWriting
        do {
            let reply = try exchange(nil, pcm: [], timeout: 120)
            warming = reply.milliseconds
            lock.withLock { voiceDetector = reply.hasVoiceDetector == true }
        } catch {
            disconnect()
            throw error
        }
    }

    private func exchange(_ request: Request?, pcm: [Float], timeout: Double) throws -> Reply {
        guard let output, let input, let current = lock.withLock({ process }) else { throw WireError.closed }
        let timeoutTask = DispatchWorkItem { [weak current] in
            if let current, current.isRunning { kill(current.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutTask)
        defer { timeoutTask.cancel() }
        if let request {
            try input.send(request)
            try pcm.withUnsafeBytes { if !$0.isEmpty { try input.write(contentsOf: $0) } }
        }
        let reply: Reply = try output.receive()
        if let failure = reply.failure { throw AppError(failure) }
        return reply
    }

    public func decode(_ audio: [Float], session: UUID = UUID(), final: Bool = true,
                       speechThreshold: Float? = nil) async throws -> Result {
        try Task.checkCancellation()
        return try await perform {
            for attempt in 0...1 {
                do {
                    try self.ensureReady()
                    let reply = try self.exchange(Request(session: session, samples: audio.count, final: final,
                                                          speechThreshold: speechThreshold),
                                                  pcm: audio, timeout: max(10, Double(audio.count) / 120_000))
                    return Result(text: reply.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                  milliseconds: reply.milliseconds, reused: reply.hits, cues: reply.cues ?? [],
                                  rejectedNoise: reply.rejectedNoise == true)
                } catch let error as AppError { throw error }
                catch is CancellationError { throw CancellationError() }
                catch {
                    self.disconnect()
                    if attempt == 1 { throw AppError("Speech engine interrupted. Reload it in Model settings.") }
                }
            }
            throw WireError.closed
        }
    }

    public func forget(_ session: UUID) {
        queue.async {
            if self.pid > 0 {
                _ = try? self.exchange(Request(session: session, samples: 0, final: true), pcm: [], timeout: 3)
            }
        }
    }
    deinit { shutdown() }
}
