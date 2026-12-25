import Foundation

extension Cleanup {
    /// Keep the insertion path independent of a slow, synchronous formatting
    /// step. A task group would wait for that step even after cancellation.
    public static func applyTimed(
        _ text: String, mode: OutputMode = .automatic,
        dictionary: [VocabularyEntry] = VocabularyEntry.defaults,
        learned: [LearnedCorrection] = [],
        emailContext: Bool = false, commands: Bool = true, formatEmail: Bool = true,
        options: WritingOptions? = nil, cues: [SpeechCue] = [], guidance: CleanupGuidance? = nil
    ) async -> String {
        let pureFiller = options?.keepFillers != true && options?.mode != .verbatim &&
            (options?.output ?? mode) != .programming &&
            text.utf8.count <= 256 &&
            text.hasCleanupMatch(#"^(?:(?:u+m+|u+h+|uhm+|erm+)[, .!?\t]+)+(?:u+m+|u+h+|uhm+|erm+)[, .!?\t]*$"#)
        let mayErase = pureFiller || (options?.commands ?? commands) && text.hasCleanupMatch(#"\b(?:delete|scratch) that[.!]?\s*$"#)
        return await timed(text, limit: .milliseconds(180), allowEmpty: mayErase, onFallback: { guidance?.invalidate() }) {
            apply(text, mode: mode, dictionary: dictionary, learned: learned,
                  emailContext: emailContext, commands: commands, formatEmail: formatEmail, options: options, cues: cues, guidance: guidance)
        }
    }

    static func timed(_ raw: String, limit: Duration, allowEmpty: Bool = false,
                      onFallback: @escaping @Sendable () -> Void = {},
                      work: @escaping @Sendable () async -> String) async -> String {
        let deadline = ContinuousClock.now + limit
        let result = CleanupResult()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard result.begin(continuation) else {
                    onFallback()
                    continuation.resume(returning: raw)
                    return
                }
                let timer = Task.detached(priority: .userInitiated) {
                    do { try await Task.sleep(until: deadline, clock: .continuous) }
                    catch { return }
                    result.finish(raw, fallback: onFallback)
                }
                Task.detached(priority: .userInitiated) {
                    let cleaned = await work()
                    if (allowEmpty || !cleaned.isEmpty) && ContinuousClock.now < deadline { result.finish(cleaned) }
                    else { result.finish(raw, fallback: onFallback) }
                    timer.cancel()
                }
            }
        } onCancel: {
            result.finish(raw, fallback: onFallback)
        }
    }
}

// Cancellation can run before registration. The first completion unblocks
// the caller, and any late result is discarded without touching the editor.
private final class CleanupResult: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var pending: CheckedContinuation<String, Never>?

    func begin(_ continuation: CheckedContinuation<String, Never>) -> Bool {
        lock.withLock {
            guard !finished else { return false }
            pending = continuation
            return true
        }
    }

    func finish(_ value: String, fallback: (() -> Void)? = nil) {
        let continuation = lock.withLock {
            finished = true
            defer { pending = nil }
            return pending
        }
        if let continuation {
            fallback?()
            continuation.resume(returning: value)
        }
    }
}
