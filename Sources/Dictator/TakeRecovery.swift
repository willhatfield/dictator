import Foundation
import SwiftUI
import DictatorCore

/// One optional, expiring recording in RAM. It contains the same committed
/// prefix and bounded tail used by live recognition. No file URL or Codable
/// representation is provided. Retry never calls the editor or records stats.
@MainActor final class TakeRecovery: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let bundle: String
        let email: Bool
        let replayField: FieldKind?
        let interrupted: Bool
        let seconds: Double
        let expires: ContinuousClock.Instant
    }

    @Published private(set) var item: Item?
    @Published private(set) var retrying = false
    @Published private(set) var armed = false
    @Published private(set) var text: String?
    @Published private(set) var error: String?

    private var audio: Take?
    private var expiry: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var generation = UUID()

    @discardableResult
    func store(_ take: Take, id: UUID, bundle: String, email: Bool, interrupted: Bool,
               mode: RecoveryMode, lifetime: Duration = .seconds(120), replayField: FieldKind? = nil) -> Bool {
        guard mode == .latest || mode == .interrupted && interrupted,
              !take.pcm.isEmpty || !take.prefix.isEmpty,
              take.pcm.count <= 16_000 * 210 else { return false }
        discard()
        let deadline = ContinuousClock.now + lifetime
        let scope = replayField.flatMap {
            take.canPersonalize && !bundle.isEmpty && LearningContext(bundle: bundle, field: $0).eligible ? $0 : nil
        }
        var retained = take
        retained.canPersonalize = scope != nil
        audio = retained
        item = Item(id: id, bundle: bundle, email: email, replayField: scope, interrupted: interrupted,
                    seconds: take.seconds, expires: deadline)
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            self?.discard()
        }
        return true
    }

    func toggleResume() {
        guard let item, item.interrupted, item.expires > .now, !retrying else { return }
        armed.toggle()
    }

    /// Called only from a new physical recording gesture. Require an explicit
    /// resume request and the same application. A press never starts itself.
    func reservation(in bundle: String) throws -> (id: UUID, take: Take)? {
        guard armed else { return nil }
        guard let item, item.expires > .now, let take = audio else {
            discard()
            throw AppError("The interrupted recording has expired.")
        }
        guard !bundle.isEmpty, item.bundle == bundle else {
            throw AppError("Return to the original app to resume, or discard the interrupted recording.")
        }
        // Pressing Fn once must not consume the interrupted recording.
        // The first tap of a double-tap is always provisional.
        return (item.id, take)
    }

    func consume(_ id: UUID?) {
        guard let id, id == item?.id else { return }
        discard()
    }

    func retry(engine: SpeechEngine, settings: Preferences, improvements: ImprovementCenter? = nil) {
        guard var take = audio, let item, item.expires > .now, !retrying else { return }
        let sensitivity = settings.capture.sensitivity
        // Repeating Balanced with the same sensitivity keeps its automatic
        // gain. An explicit switch to Noisy room still returns to unity.
        let adaptive = settings.capture.filterNoise && sensitivity == .standard &&
            take.speechThreshold == InputSensitivity.standard.speechThreshold
        take.speechThreshold = settings.capture.filterNoise ? sensitivity.speechThreshold : nil
        let scale: Float = sensitivity == .quiet ? 6 : (adaptive ? take.inputScale : 1)
        if scale != take.inputScale {
            let multiplier = scale / take.inputScale
            take.pcm = take.pcm.map { min(1, max(-1, $0 * multiplier)) }
            take.inputScale = scale
        }
        text = nil
        error = nil
        retrying = true
        let token = generation
        let options = settings.options(bundle: item.bundle, email: item.email, field: item.replayField ?? .unknown)
        let permit = item.replayField != nil && take.canPersonalize
        job = Task { [weak self] in
            defer {
                if self?.generation == token {
                    self?.retrying = false
                    self?.job = nil
                }
            }
            do {
                let replay = try await engine.recognize(take, id: UUID(), settings: settings, email: item.email,
                                                        options: options, personalization: permit ? improvements?.selection(for: item.bundle) : nil,
                                                        bundle: item.bundle, scorer: permit ? improvements?.scorer(for: item.bundle) : nil,
                                                        canPersonalize: permit)
                guard !Task.isCancelled, self?.generation == token, item.expires > .now else { return }
                switch replay.action {
                case .text(let value) where !value.isEmpty: self?.text = value
                case .command: self?.text = replay.raw
                default: self?.error = "No speech was recognized."
                }
            } catch is CancellationError { return }
            catch { if self?.generation == token { self?.error = error.localizedDescription } }
        }
    }

    func discard() {
        generation = UUID()
        job?.cancel()
        expiry?.cancel()
        job = nil
        expiry = nil
        armed = false
        retrying = false
        item = nil
        audio = nil
        text = nil
        error = nil
    }
}

struct RecoveryControls: View {
    @ObservedObject var app: Controller
    @ObservedObject var recovery: TakeRecovery
    var historyID: UUID? = nil
    var body: some View {
        if let item = recovery.item, historyID == nil || historyID == item.id {
            Section(item.interrupted ? "Interrupted recording" : "Recent recording") {
                Text("Available for two minutes in memory. Retrying previews text here without inserting it.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(recovery.retrying ? "Retrying…" : "Retry recognition") { app.retry() }
                        .disabled(recovery.retrying || app.busy || app.testing || !app.ready)
                    if item.interrupted {
                        Button(recovery.armed ? "Cancel resume" : "Resume on next press") { recovery.toggleResume() }
                            .disabled(recovery.retrying || app.busy || app.testing)
                    }
                    Spacer()
                    Button("Discard", role: .destructive) { recovery.discard() }
                }
                if recovery.armed {
                    Text("Focus the original app and start dictating to append to this recording.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let text = recovery.text {
                    Text(text).textSelection(.enabled)
                    Button("Copy retry") { HistoryView.copy(text) }
                }
                if let error = recovery.error { Text(error).foregroundStyle(.orange) }
            }
        }
    }
}
