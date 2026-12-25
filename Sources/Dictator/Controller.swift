import AppKit
import Carbon
import AVFoundation
import ServiceManagement
import SwiftUI
import DictatorCore

@MainActor final class Controller: ObservableObject {
    @Published var preferences = Preferences() {
        didSet {
            guard !starting else { return }
            if oldValue.learn != preferences.learn || oldValue.improvement != preferences.improvement ||
                oldValue.retention != preferences.retention || oldValue.retainsRaw != preferences.retainsRaw ||
                oldValue.tracksApplications != preferences.tracksApplications || oldValue.writing != preferences.writing {
                insertion.stopLearning()
                improvements.discard()
                improvements.configure(preferences)
            }
            if oldValue.retention != preferences.retention {
                if preferences.retention == .off { insertion.discardRecovery() }
                do {
                    try journal?.setRetention(preferences.retention)
                    expire()
                    refresh()
                } catch { alert = error.localizedDescription }
            }
            if oldValue.retainsRaw && !preferences.retainsRaw {
                do { try journal?.removeRaw() } catch { alert = error.localizedDescription }
                history = history.map(\.withoutRaw)
                previous = previous?.withoutRaw
            }
            if oldValue.tracksApplications && !preferences.tracksApplications {
                do {
                    try journal?.clearApplicationNames()
                    previous = nil
                    refresh()
                } catch { alert = error.localizedDescription }
            }
            if oldValue.capture.recovery != preferences.capture.recovery { recovery.discard() }
            if oldValue.copyIfUnavailable != preferences.copyIfUnavailable, preferences.copyIfUnavailable == false {
                insertion.withdrawClipboardOffer()
            }
            if (oldValue.device != preferences.device || oldValue.capture.fallbackInput != preferences.capture.fallbackInput) && !busy {
                testReport = ""
                prepareInput()
            }
            if oldValue.spokenCommands != preferences.spokenCommands { insertion.forgetLast() }
            if oldValue.keys != preferences.keys || oldValue.paused != preferences.paused {
                interrupt()
                keys.stop()
                refreshAccess()
            }
            if oldValue.model != preferences.model || oldValue.accelerator != preferences.accelerator {
                warm()
            }
            if oldValue.login != preferences.login { syncLogin() }
            if oldValue.writingConfiguration?.instructions != preferences.writingConfiguration?.instructions {
                pendingSave?.cancel()
                pendingSave = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    self?.save()
                }
            } else { save() }
            updateIcon?()
        }
    }
    @Published var section: SectionName? = .general
    @Published var micAccess = false
    @Published var access = false
    @Published var shortcutReady = false
    @Published var ready = false
    @Published var voiceDetector = false
    @Published var modelMessage = "Loading Parakeet…"
    @Published var alert = ""
    @Published var loginMessage = ""
    @Published var devices = [Microphone.Device]()
    @Published var history = [Entry]()
    @Published var totals = Totals()
    @Published var modelMemory: Double = 0
    @Published var busy = false
    @Published var testing = false
    @Published var testReport = ""
    @Published var lastDestination = ""
    private var diagnostic: Task<Void, Never>?
    private var sleeping = false
    private var handsFree = false
    private var receiving = false
    private var journal: Journal?
    private var diskError = false
    private var pendingSave: Task<Void, Never>?
    private var starting = true
    let recovery = TakeRecovery()
    let improvements = ImprovementCenter()
    private let feedback = RecordingFeedback()
    private let mic = Microphone()
    private let insertion = Insertion()
    private let indicator = Indicator()
    private let engine = SpeechEngine(executable: Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("DictatorASR"))
    private lazy var keys = Hotkeys { [weak self] in self?.action($0) }
    private var active: (recording: Recording, target: Insertion.Target, press: Double, resumeID: UUID?)?
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var tail: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var previous: Entry?
    private var retentionTimer: Timer?
    private var returningFromPrivacy = false
    var updateIcon: (() -> Void)?
    var recording: Bool { active != nil }
    var requiresSetup: Bool { !micAccess || !access || (!preferences.paused && !shortcutReady) }

    func start() {
        do {
            if FileManager.default.fileExists(atPath: Preferences.file.path) {
                preferences = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: Preferences.file))
            }
        } catch {
            diskError = true
            preferences.paused = true
            preferences.login = false
            preferences.learn = false
            alert = "Couldn’t read Preferences.json. Dictation paused. Your saved file has been preserved."
        }
        do {
            journal = try Journal(directory: supportFolder, retention: preferences.retention)
            if !diskError && !preferences.retainsRaw { try journal?.removeRaw() }
            if !diskError && !preferences.tracksApplications { try journal?.clearApplicationNames() }
        } catch { alert = error.localizedDescription }
        var migrated = Set<UUID>()
        if !diskError {
            if preferences.improvementConfiguration == nil {
                preferences.improvementConfiguration = ImprovementSettings(background: preferences.learn)
            }
            migrated = improvements.load(directory: supportFolder, preferences: preferences)
            if !migrated.isEmpty { preferences.learned.removeAll { migrated.contains($0.id) } }
        }
        starting = false
        if !migrated.isEmpty { save() }
        expire()
        refresh()
        refreshAccess()
        if !diskError { syncLogin() }
        warm()
        retentionTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.expire() }
        }
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = nil
        guard !diskError else { return }
        do {
            try JSONEncoder().encode(preferences).write(to: Preferences.file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Preferences.file.path)
        } catch { alert = "Changes could not be saved. \(error.localizedDescription)" }
    }

    private func prepareInput() {
        if micAccess && access && !preferences.paused && !sleeping {
            mic.configureFallback(preferences.capture.fallbackInput) { [weak self] devices in
                Task { @MainActor in self?.devices = devices }
            }
            mic.prepare(deviceID: preferences.device)
        } else {
            mic.suspend()
        }
    }

    func refreshAccess() {
        returningFromPrivacy = false
        applyAccess(trusted: AXIsProcessTrusted(), authorized: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
    }

    func returnedToSettings() {
        // Only after the user opened a Privacy pane. No recurring access checks.
        if returningFromPrivacy { refreshAccess() }
    }

    private func applyAccess(trusted: Bool, authorized: Bool) {
        micAccess = authorized
        access = trusted
        if !trusted || !micAccess { insertion.stopLearning() }
        improvements.authorize(trusted && micAccess && !preferences.paused && !sleeping)
        keys.config = preferences.keys
        if testing {
            if !trusted || !authorized || sleeping || preferences.paused { diagnostic?.cancel() }
            return
        }
        if !trusted || !micAccess || preferences.paused || sleeping {
            if busy || recovery.item != nil { interrupt() }
            keys.stop()
            shortcutReady = false
        } else { shortcutReady = keys.start() }
        if !busy { prepareInput() }
        updateIcon?()
    }

    func requestMic() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in self?.refreshAccess() }
            }
        } else { privacy("Microphone") }
    }
    func privacy(_ pane: String) {
        if pane == "Accessibility" {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        returningFromPrivacy = NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
    }
    private func syncLogin() {
        let service = SMAppService.mainApp
        do {
            if preferences.login && service.status != .enabled && service.status != .requiresApproval {
                try service.register()
            } else if !preferences.login && [.enabled, .requiresApproval].contains(service.status) {
                try service.unregister()
            }
            loginMessage = service.status == .requiresApproval ? "Approve Dictator in System Settings → General → Login Items." : ""
        } catch { loginMessage = error.localizedDescription }
    }

    func runTimingTest() {
        guard !testing, !busy, ready, !sleeping, !preferences.paused else { return }
        testing = true
        improvements.setActive(true)
        keys.stop()
        updateIcon?()
        insertion.stopLearning()
        insertion.forgetLast()
        testReport = "Checking the editor and recognition engine…"
        diagnostic = Task {
            let window = TimingWindow()
            defer {
                window.close()
                self.testing = false
                self.improvements.setActive(false)
                self.diagnostic = nil
                self.refreshAccess()
            }
            do {
                let report = try await window.measure(engine: engine, settings: preferences,
                                                      microphone: micAccess ? mic : nil,
                                                      insertion: access ? insertion : nil)
                self.testReport = report
            } catch is CancellationError {
                self.testReport = "Test cancelled."
            } catch {
                self.testReport = error.localizedDescription
            }
        }
    }

    func reload() { engine.reload(); warm() }

    func warm() {
        loading?.cancel()
        ready = false
        updateIcon?()
        modelMessage = "Warming up Parakeet…"
        Task.detached(priority: .utility) { Cleanup.prewarm() }
        loading = Task {
            do {
                let ms = try await engine.prepare(preferences.model, preferences.accelerator)
                guard !Task.isCancelled else { return }
                voiceDetector = engine.hasVoiceDetector
                ready = true
                modelMessage = "Ready · Loaded and warmed in \(Int(ms)) ms"
                modelMemory = Usage(pid: engine.pid).megabytes
            } catch {
                guard !Task.isCancelled else { return }
                modelMessage = error.localizedDescription
                alert = modelMessage
            }
            updateIcon?()
        }
    }

    func refresh() {
        devices = Microphone.devices()
        modelMemory = Usage(pid: engine.pid).megabytes
        do {
            if let journal {
                history = try journal.history()
                totals = try journal.stats()
                if previous == nil { previous = history.first }
            }
        } catch { alert = error.localizedDescription }
    }

    func expire() {
        improvements.expire()
        do { try journal?.purge() } catch { alert = error.localizedDescription }
        let cutoff = preferences.retention.cutoff(now: Date())
        if let previous, previous.date <= cutoff { self.previous = nil }
        history.removeAll { $0.date <= cutoff }
        if preferences.learned.contains(where: { $0.expired }) {
            preferences.learned.removeAll { $0.expired }
        }
    }
    func reviewEntry(_ entry: Entry) -> Entry {
        if let previous, previous.id == entry.id, previous.raw != nil { return previous }
        return entry
    }

    func removeEntry(_ entry: Entry) {
        improvements.discard()
        do {
            try journal?.remove(entry.id)
            if recovery.item?.id == entry.id { recovery.discard() }
            history.removeAll { $0.id == entry.id }
            if previous?.id == entry.id {
                insertion.stopLearning()
                insertion.forgetLast()
                previous = history.first
            }
        } catch { alert = error.localizedDescription }
    }

    func clearHistory() {
        improvements.discard()
        recovery.discard()
        insertion.discardRecovery()
        do {
            try journal?.clearHistory()
            previous = nil
            history = []
        } catch { alert = error.localizedDescription }
    }
    func resetLearning() {
        insertion.stopLearning()
        preferences.learned.removeAll { $0.review != .approved }
        do { try improvements.update({ $0.resetVocabulary() }, allowUndo: false) }
        catch { alert = error.localizedDescription }
    }
    func remember(_ correction: LearnedCorrection, manual: Bool = false) {
        guard preferences.learn || manual else { return }
        preferences.learned = CorrectionReview.observing(correction, in: preferences.learned, manual: manual)
    }

    func decide(_ correction: LearnedCorrection, accept: Bool) {
        guard let i = preferences.learned.firstIndex(where: { $0.id == correction.id }) else { return }
        var updated = preferences
        if accept {
            updated.dictionary = CorrectionReview.approvedDictionary(correction, entries: updated.dictionary)
            updated.learned.remove(at: i)
        } else {
            updated.learned[i].review = .rejected
            updated.learned[i].observedAt = Date()
        }
        preferences = updated
    }

    private func action(_ action: Hotkeys.Action) {
        guard !preferences.paused, !testing, !sleeping else { return }
        switch action {
        case .begin: begin()
        case .lock:
            handsFree = true
            if recording && receiving { indicator.show("Hands-free", "lock.fill", active: true) }
        case .finish: finish()
        case .discardTap:
            if active != nil { cancelCapture(silently: true, keepResume: true) }
            updateActivity()
        case .cancel:
            if active != nil { cancelCapture() }
            else { cancelJobs() }
            updateActivity()
        case .reinsert: reinsert()
        case .undo: undoLastInsertion()
        case .interrupted:
            if let active { interrupted(active.recording, message: "The recording shortcut was interrupted.") }
        }
    }

    private func begin() {
        guard active == nil else { return }
        guard micAccess, access else { keys.reset(); return }
        // Revalidate only on a real recording gesture, before opening input.
        // Never request either permission from the hotkey path.
        let trusted = AXIsProcessTrusted()
        let authorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        guard trusted && authorized else {
            applyAccess(trusted: trusted, authorized: authorized)
            return
        }
        guard !IsSecureEventInputEnabled() else {
            keys.reset()
            showError(InsertionError.unsafe.localizedDescription)
            return
        }
        handsFree = false
        receiving = false
        let options = preferences.capture
        var resumed: (id: UUID, take: Take)?
        if recovery.armed {
            do { resumed = try recovery.reservation(in: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") }
            catch { keys.reset(); showError(error.localizedDescription); return }
        }
        var preview: (@Sendable (UUID, String) -> Void)?
        if options.livePreview {
            preview = { [weak self] id, text in
                Task { @MainActor in
                    guard let self, let active = self.active, active.recording.id == id else { return }
                    guard (try? active.target.validate()) != nil else {
                        self.keys.reset()
                        self.cancelCapture()
                        self.updateActivity()
                        self.showError("The focused field changed. Preview cancelled.")
                        return
                    }
                    self.indicator.updatePreview(text)
                }
            }
        }
        let current = Recording(engine: engine, sensitivity: options.sensitivity, filterNoise: options.filterNoise,
                                resuming: resumed?.take, liveText: preview)
        let press = keys.eventTime ?? current.start
        // Dispatch hardware startup before AX IPC and before touching the overlay.
        mic.start(deviceID: preferences.device, startup: current.started, samples: { [weak self] samples in
            current.push(samples, level: { value in
                DispatchQueue.main.async {
                    guard self?.active?.recording === current else { return }
                    if let self, !self.receiving {
                        self.receiving = true
                        self.feedback.started(options)
                        self.indicator.show(self.handsFree ? "Hands-free" : "Listening",
                                            self.handsFree ? "lock.fill" : "mic.fill", active: true)
                    }
                    self?.indicator.meter(value)
                }
            }, limit: { DispatchQueue.main.async { self?.finishIfActive(current) } })
        }, failure: { [weak self] message in
            DispatchQueue.main.async {
                guard self?.active?.recording === current else { return }
                self?.interrupted(current, message: message)
            }
        })
        improvements.setActive(true)
        do {
            let target = try insertion.capture(detectSites: preferences.writing.automaticProfiles)
            if let resumed, (recovery.item?.id != resumed.id || recovery.item?.bundle != target.bundle || target.terminal) {
                throw AppError("Return to the original app to resume dictation.")
            }
            active = (current, target, press, resumed?.id)
            if target.supportsObservation { improvements.prepareSpelling(for: target.bundle) }
            alert = ""
            updateActivity()
            indicator.show("Starting mic", "mic")
        } catch {
            improvements.setActive(!jobs.isEmpty)
            mic.stop()
            current.cancel()
            keys.reset()
            showError(error.localizedDescription)
        }
    }

    func retry() {
        guard !busy, !testing, !sleeping, !preferences.paused, ready else { return }
        recovery.retry(engine: engine, settings: preferences, improvements: improvements)
    }

    private func interrupted(_ recording: Recording, message: String) {
        guard let current = active, current.recording === recording else { return }
        active = nil
        keys.reset()
        feedback.ended(cancelled: true)
        let stopped = AsyncStream<Void>.makeStream()
        mic.stop { stopped.continuation.finish() }
        guard preferences.capture.recovery != .off, !current.target.terminal,
              (try? current.target.validate()) != nil else {
            recording.cancel()
            updateActivity()
            showError(message)
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            for await _ in stopped.stream {}
            let captured = await recording.finish()
            guard !Task.isCancelled else { recording.cancel(); return }
            self.engine.forget(recording.id)
            self.jobs[recording.id] = nil
            if self.jobs.isEmpty { self.tail = nil }
            let retained = !IsSecureEventInputEnabled() && (try? current.target.validate()) != nil && self.recovery.store(
                captured, id: recording.id, bundle: current.target.bundle, email: current.target.emailContext,
                interrupted: true, mode: self.preferences.capture.recovery,
                replayField: self.improvements.permits(current.target.bundle) ? current.target.learningField : nil)
            self.updateActivity()
            self.showError(retained ? "Recording interrupted. Resume or retry from Microphone within two minutes." : message)
        }
        jobs[recording.id] = task
        updateActivity()
    }

    private func finishIfActive(_ session: Recording) {
        guard active?.recording === session else { return }
        keys.reset()
        finish()
    }

    private func finish() {
        guard let (session, target, press, resumeID) = active else { return }
        let release = keys.eventTime ?? uptime()
        active = nil
        recovery.consume(resumeID)
        feedback.ended(cancelled: false)
        let stream = AsyncStream<Void>.makeStream()
        mic.stop { stream.continuation.finish() }
        let earlier = tail
        let settings = preferences
        let generationAtRelease = improvements.generation
        let task = Task { [weak self] in
            guard let self else { return }
            var failure: String?
            defer {
                self.jobs[session.id] = nil
                if self.jobs.isEmpty { self.tail = nil }
                self.updateActivity()
                if let failure, !Task.isCancelled { self.showError(failure) }
            }
            for await _ in stream.stream {}
            let take = await session.finish()
            await earlier?.value
            guard !Task.isCancelled else { session.cancel(); return }
            guard !take.pcm.isEmpty || !take.prefix.isEmpty else {
                session.cancel()
                failure = take.seconds == 0 ? "No input. Check the selected microphone." : "No speech detected."
                return
            }
            do {
                guard !IsSecureEventInputEnabled() else { session.cancel(); return }
                var validated = false
                do { try target.resolveEditor(); validated = true }
                catch InsertionError.unsafe { session.cancel(); failure = "Protected field. Speech discarded."; return }
                catch { /* Preserve recognized speech for manual recovery after a focus change. */ }
                let options = settings.options(bundle: target.bundle, email: target.emailContext,
                                               terminal: target.terminal, singleLine: target.singleLine, field: target.intent)
                self.lastDestination = target.intent == .unknown || !settings.writing.automaticProfiles
                    ? options.style.title : "\(target.intent.title) · \(options.style.title)"
                var field: FieldContext?
                if options.useContext {
                    do { field = try target.surroundingText() }
                    catch InsertionError.unsafe { session.cancel(); failure = "Protected field. Speech discarded."; return }
                    catch { field = nil; validated = false }
                }
                let eligible = validated && generationAtRelease == self.improvements.generation &&
                    target.learningField == options.field && take.canPersonalize
                var result = try await self.engine.recognize(take, id: session.id, settings: settings,
                                                              email: target.emailContext, options: options, context: field,
                                                              personalization: eligible ? self.improvements.selection(for: target.bundle) : nil,
                                                              bundle: target.bundle, scorer: eligible ? self.improvements.scorer(for: target.bundle) : nil,
                                                              canPersonalize: eligible)
                if result.learnable && generationAtRelease != self.improvements.generation {
                    // A privacy choice changed while inference was running.
                    // Use the same speech result, with all learned inputs withheld.
                    result = try await Recognition.process(result.raw, cues: result.cues, settings: self.preferences,
                        policy: options, inference: result.inferenceMS, bundle: target.bundle, canPersonalize: false)
                }
                let text: String
                switch result.action {
                case .empty:
                    let kept = !target.terminal && (try? target.validate()) != nil && self.recovery.store(
                        take, id: session.id, bundle: target.bundle, email: target.emailContext,
                        interrupted: false, mode: self.preferences.capture.recovery,
                        replayField: eligible && self.improvements.permits(target.bundle) ? target.learningField : nil)
                    failure = kept ? "No speech detected. Try Quiet speech and retry in Microphone." : "No speech detected."
                    return
                case .command(let command):
                    do {
                        switch command {
                        case .literal(let mark):
                            try await self.insertion.insert(mark, into: target, learn: false, commandLiteral: true,
                                                            sentenceSpacing: options.sentenceSpacing,
                                                            selectionSnapshot: field?.selection) { _, _ in }
                        default:
                            try await self.insertion.edit(command, into: target, selectionSnapshot: field?.selection)
                        }
                    } catch is CancellationError { return }
                    catch { failure = error.localizedDescription }
                    return
                case .text(let output): text = output
                }
                guard !text.isEmpty else { return }
                var delivery: Insertion.Delivery?
                do { delivery = try await self.deliver(text, target, options: options, selection: field?.selection,
                                                       snippet: result.snippet, recognition: result) }
                catch is CancellationError { return }
                catch InsertionError.unsafe { failure = "Protected field. Speech discarded."; return }
                catch {
                    let message = error.localizedDescription
                    // Never copy in a protected field, after a focus change or
                    // over a clipboard whose representations we cannot save.
                    if (settings.copyIfUnavailable ?? true),
                       [.noField, .paste].contains(error as? InsertionError ?? .empty),
                       (try? await self.insertion.offerForManualPaste(text, target: target)) != nil {
                        failure = "Check the field. Text copied for 45 seconds."
                    } else { failure = message + " Saved for reinsertion." }
                }
                guard !Task.isCancelled else { return }
                let eventDelay = max(0, (session.start - press) * 1000)
                let replayField = result.learnable && self.improvements.permits(target.bundle) &&
                    target.learningField == options.field ? target.learningField : nil
                let entry = Entry(text: text, seconds: take.seconds, activationMS: take.activation + eventDelay,
                                  recognitionMS: result.inferenceMS, cleanupMS: result.cleanupMS,
                                  insertionMS: ((delivery?.written ?? uptime()) - release) * 1000, delivered: failure == nil,
                                  application: self.preferences.tracksApplications ? target.bundle : "",
                                  raw: result.raw, cues: result.cues, snippet: result.snippet, email: target.emailContext,
                                  firstSampleMS: take.firstSampleMS.map { $0 + eventDelay },
                                  confirmedMS: delivery?.confirmed.map { ($0 - release) * 1000 }, replayField: replayField)
                if self.preferences.capture.recovery == .latest && !options.terminal {
                    _ = self.recovery.store(take, id: entry.id, bundle: target.bundle, email: target.emailContext,
                                            interrupted: false, mode: .latest, replayField: replayField)
                }
                let saved = self.preferences.retainsRaw ? entry : entry.withoutRaw
                self.previous = self.preferences.retention == .off ? nil : entry
                do { try self.journal?.append(saved) }
                catch { failure = error.localizedDescription }
                if self.preferences.retention != .off {
                    self.history.insert(saved, at: 0)
                } else if failure != nil, !(failure?.contains("copied") ?? false) {
                    failure = "Insertion failed. History is off."
                }
            } catch is CancellationError { return }
            catch {
                let kept = !Task.isCancelled && !target.terminal && (try? target.validate()) != nil &&
                    self.recovery.store(take, id: session.id, bundle: target.bundle, email: target.emailContext,
                                        interrupted: true, mode: self.preferences.capture.recovery,
                                        replayField: self.improvements.permits(target.bundle) ? target.learningField : nil)
                failure = kept ? "Recognition interrupted. Retry in Microphone within two minutes." : error.localizedDescription
                self.engine.forget(session.id)
                self.warm()
            }
        }
        jobs[session.id] = task
        tail = task
        updateActivity()
    }

    @discardableResult
    private func deliver(_ text: String, _ target: Insertion.Target, options: WritingOptions? = nil,
                         selection: String? = nil, snippet: Bool = false, recognition: Recognition? = nil) async throws -> Insertion.Delivery {
        let policy = options ?? preferences.options(bundle: target.bundle, email: target.emailContext,
                                                    terminal: target.terminal, singleLine: target.singleLine, field: target.intent)
        let bundle = target.bundle, generation = improvements.generation, id = UUID()
        // Validate the real destination even when usage tracking is off.
        // The privacy flag controls what can be persisted, never eligibility.
        let context = LearningContext(style: policy.style, bundle: bundle, field: target.intent,
                                      storeApplication: preferences.tracksApplications)
        let learning = recognition?.learnable == true && !snippet && improvements.permits(bundle) &&
            target.learningField == policy.field && context.eligible && policy.mode == .intelligent && !policy.terminal && policy.output != .programming
        let applied = recognition?.applied ?? []
        let observe = learning && preferences.learn && target.supportsObservation && LearningPrivacy.allows(text) &&
            LearningPrivacy.allows(recognition?.raw ?? "") && !LearningPrivacy.protectedText(text) &&
            !LearningPrivacy.protectedText(recognition?.raw ?? "")
        let delivery = try await insertion.insert(text, into: target, learn: observe,
            sentenceSpacing: policy.sentenceSpacing, formatEmail: policy.formatEmail,
            selectionSnapshot: selection, preserveWhitespace: snippet, onVerified: { [weak self] prepared in
                guard let self, learning, let recognition, !Task.isCancelled,
                      generation == self.improvements.generation, target.learningField == policy.field else { return }
                let accepted = prepared.trimmingCharacters(in: .whitespacesAndNewlines)
                let input = ReviewInput(id: id, raw: recognition.raw, final: accepted, options: policy, bundle: bundle,
                                        cues: recognition.cues, applied: applied, considered: recognition.considered,
                                        supplementalBytes: recognition.supplementalBytes, storeApplication: context.storeApplication)
                self.improvements.delivered(input, bundle: bundle, scored: recognition.scored, score: recognition.score)
            }, onObservation: { [weak self] in
                self?.improvements.beganObservation(bundle: bundle, generation: generation)
            }, onEdit: { [weak self] original, edited in
                self?.improvements.edit(id, before: original, after: edited, context: context,
                                        applied: applied, bundle: bundle, generation: generation)
            })
        return delivery
    }
    private func undoLastInsertion() {
        guard !busy else { return }
        do {
            let target = try insertion.capture(detectSites: preferences.writing.automaticProfiles)
            let id = UUID()
            let task = Task {
                var failure: String?
                do { try await insertion.edit(.undoThat, into: target) }
                catch { failure = error.localizedDescription }
                jobs[id] = nil
                if jobs.isEmpty { tail = nil }
                updateActivity()
                if let failure, !Task.isCancelled { showError(failure) }
            }
            jobs[id] = task
            tail = task
            updateActivity()
        } catch { showError(error.localizedDescription) }
    }

    private func reinsert() {
        expire()
        guard !busy, let previous else { showError("No recent transcription available."); return }
        do {
            let target = try insertion.capture(detectSites: preferences.writing.automaticProfiles)
            let id = UUID()
            let task = Task {
                var failure: String?
                do { try await deliver(previous.text, target, snippet: previous.snippet) }
                catch { failure = error.localizedDescription }
                jobs[id] = nil
                updateActivity()
                if let failure, !Task.isCancelled { showError(failure) }
            }
            jobs[id] = task
            tail = task
            updateActivity()
        } catch { showError(error.localizedDescription) }
    }
    private func cancelCapture(silently: Bool = false, keepResume: Bool = false) {
        if !keepResume { recovery.consume(active?.resumeID) }
        feedback.ended(cancelled: true, silently: silently)
        mic.stop()
        active?.recording.cancel()
        active = nil
    }
    private func cancelJobs() {
        for (id, job) in jobs { job.cancel(); engine.forget(id) }
        jobs.removeAll()
        tail = nil
    }
    private func updateActivity() {
        keys.processing = !jobs.isEmpty
        busy = recording || !jobs.isEmpty
        improvements.setActive(busy || testing)
        if !recording {
            if busy { indicator.show("Processing", "waveform") }
            else { indicator.hide() }
        }
        updateIcon?()
    }
    private func showError(_ message: String) {
        alert = message
        if !recording { indicator.show(message, "exclamationmark.triangle.fill", failure: true) }
    }
    func interrupt() {
        improvements.discard()
        insertion.stopLearning()
        if !preferences.retainsRaw { previous = previous?.withoutRaw }
        diagnostic?.cancel()
        recovery.discard()
        keys.reset()
        cancelCapture(silently: true)
        cancelJobs()
        insertion.discardRecovery()
        updateActivity()
    }
    func sleep() {
        sleeping = true
        shortcutReady = false
        interrupt()
        mic.suspend()
        keys.stop()
        improvements.authorize(false)
        improvements.flush()
    }
    func wake() {
        sleeping = false
        expire()
        refreshAccess()
        warm()
    }
    func quit() {
        if pendingSave != nil { save() }
        sleeping = true
        retentionTimer?.invalidate()
        sleep()
        loading?.cancel()
        feedback.shutdown()
        insertion.shutdown()
        engine.shutdown()
    }
}
