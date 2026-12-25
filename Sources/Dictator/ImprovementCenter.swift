import Foundation
import Combine
import DictatorCore

enum ReviewIntensity: String, CaseIterable, Codable, Sendable {
    case light, balanced, responsive
    var title: String {
        switch self {
        case .light: "Low power"
        case .balanced: "Balanced"
        case .responsive: "Prompt"
        }
    }
    var depth: Int { self == .light ? 4 : (self == .balanced ? 8 : 12) }
    var delay: Duration { self == .light ? .seconds(5) : (self == .balanced ? .milliseconds(900) : .milliseconds(240)) }
}

struct ImprovementSettings: Equatable, Codable, Sendable {
    var background = true
    var intensity = ReviewIntensity.balanced
    var excluded = Set<String>()
    private var localSpelling: Bool?
    var useSpelling: Bool {
        get { localSpelling ?? true }
        set { localSpelling = newValue }
    }
    init(background: Bool = true) { self.background = background }
}

private struct PublishedReview: Sendable {
    let data: LearningLedger
    let decision: LearningLedger.Decision?
    let index: PersonalizationIndex?
}

private struct ReviewWork: Sendable {
    enum Payload: Sendable {
        case completed(ReviewInput)
        case edit(UUID, String, String, LearningContext, [UUID])
    }
    let created = ContinuousClock.now
    let payload: Payload
    var isManual: Bool { if case .edit = payload { return true }; return false }
    var expired: Bool { created.duration(to: .now) >= .seconds(60) }

    /// Only immutable inputs and a copy-on-write ledger snapshot cross queues.
    /// Recheck cancellation between analysis, validation and publication.
    func perform(_ snapshot: LearningLedger, manual: Bool, background: Bool, model: Bool) -> PublishedReview? {
        guard !Task.isCancelled, !expired else { return nil }
        var result = snapshot
        switch payload {
        case .completed(let input):
            let start = uptime()
            guard let report = AutonomousReview.evaluate(input, rules: snapshot.rules), !Task.isCancelled else { return nil }
            result.reviewed(report, milliseconds: (uptime() - start) * 1000)
        case .edit(let id, let before, let after, let context, let applied):
            result.edited(id, inserted: before, edited: after, context: context, applied: applied)
        }
        guard !Task.isCancelled, !expired else { return nil }
        // A large validated dictionary can take more than one display frame
        // to index. Do the work on this same preemptible utility task.
        let changed = result.revision != snapshot.revision
        let next = changed ? PersonalizationIndex(rules: result.rules, manual: manual,
                                                 background: background, model: model) : nil
        guard !Task.isCancelled, !expired else { return nil }
        let decision = result.rules == snapshot.rules ? nil : result.decision(since: snapshot.rules)
        return PublishedReview(data: result, decision: decision, index: next)
    }
}

/// Serializes rule decisions with foreground activity. Only one analysis may
/// run at a time. No polling, microphone, AX access or model loads here.
@MainActor final class ImprovementCenter: ObservableObject {
    @Published private(set) var ledger = LearningLedger()
    @Published private(set) var pending = 0
    @Published private(set) var analyzing = false
    @Published private(set) var active = false
    @Published private var lastDecision: LearningLedger.Decision?
    @Published private(set) var error = ""
    private(set) var generation = 0
    private var settings = ImprovementSettings()
    private var manual = true
    private var permission = true
    private var storageReady = false
    private var file: LearningFile?
    private var index = PersonalizationIndex()
    private var queue = [ReviewWork]()
    private var worker: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var epoch = 0
    private let writes = DispatchQueue(label: "io.github.willhatfield.dictator.personalization.write", qos: .utility)
    private var delayedSave: Task<Void, Never>?
    private let languageModel: SpellingEngine?
    var installedModel: Bool { languageModel?.available == true }

    init(scorer: SpellingEngine? = SpellingEngine.installed()) { languageModel = scorer }

    func scorer(for bundle: String) -> SpellingEngine? {
        guard permits(bundle), manual || settings.background, settings.useSpelling, index.hasConditional else { return nil }
        return languageModel
    }

    func prepareSpelling(for bundle: String) { scorer(for: bundle)?.prepare() }

    private var writeGeneration = 0

    var activeCount: Int { operational ? index.activeCount : 0 }
    var canUndo: Bool { lastDecision != nil }
    var operational: Bool { storageReady && permission }
    var status: String {
        if !storageReady { return "Storage unavailable" }
        if !permission { return "Paused" }
        if !settings.background { return manual ? "Edits only" : "Off" }
        if active { return "Paused for dictation" }
        if analyzing { return "Reviewing on this Mac" }
        if pending > 0 { return "\(pending) waiting" }
        return "Ready"
    }

    @discardableResult
    func load(directory: URL, preferences: Preferences) -> Set<UUID> {
        let disk = LearningFile(directory: directory)
        do {
            var data = try disk.load()
            let previous = data
            let migrated = data.migrate(preferences.learned)
            // The caller may now remove these legacy keys. Retrying after
            // failure or interruption is idempotent.
            if previous != data { try disk.save(data) }
            file = disk
            ledger = data
            storageReady = true
            error = ""
            configure(preferences)
            rebuild()
            return migrated
        } catch {
            storageReady = false
            self.error = "Learning paused. " + error.localizedDescription
            return []
        }
    }

    func configure(_ preferences: Preferences) {
        let changed = preferences.learn != manual || preferences.improvement != settings
        manual = preferences.learn
        settings = preferences.improvement
        if changed { discard(); rebuild() }
    }

    func permits(_ bundle: String) -> Bool {
        operational && !settings.excluded.contains(bundle.lowercased()) && LearningContext(bundle: bundle).eligible
    }
    func selection(for bundle: String) -> PersonalizationIndex? {
        permits(bundle) && !index.isEmpty ? index : nil
    }

    func authorize(_ allowed: Bool) {
        if permission == allowed { return }
        permission = allowed
        if !allowed { discard(); languageModel?.suspend() }
        else if index.hasConditional { languageModel?.prepare() }
        objectWillChange.send()
    }

    func setActive(_ state: Bool) {
        guard state != active else { return }
        active = state
        if state { preempt() } else { schedule() }
    }

    func delivered(_ input: ReviewInput, bundle: String, scored: UUID? = nil, score: SpellingScore? = nil) {
        guard permits(bundle), manual || settings.background || !input.considered.isEmpty, input.eligible else { return }
        if analyzing { preempt() }
        let rev = ledger.revision
        ledger.delivered(input.id, considered: input.considered, applied: input.applied, observable: false, scored: scored, score: score)
        if ledger.revision != rev { lastDecision = nil; rebuild() }
        saveSoon()
        if settings.background { enqueue(ReviewWork(payload: .completed(input))) }
    }

    func beganObservation(bundle: String, generation: Int) {
        guard generation == self.generation, manual, permits(bundle) else { return }
        if analyzing { preempt() }
        ledger.observationStarted()
        saveSoon()
        schedule()
    }

    func edit(_ id: UUID, before: String, after: String, context: LearningContext, applied: [UUID],
              bundle: String, generation: Int) {
        guard generation == self.generation, manual, permits(bundle), context.eligible,
              LearningPrivacy.allows(before), LearningPrivacy.allows(after) else { return }
        enqueue(ReviewWork(payload: .edit(id, before, after, context, applied)))
    }

    private func enqueue(_ work: ReviewWork) {
        if queue.count >= settings.intensity.depth {
            let slot = queue.firstIndex(where: { !$0.isManual })
            if slot == nil && !work.isManual { return }
            preempt()
            queue.remove(at: slot ?? 0)
        }
        if work.isManual && !analyzing {
            preempt()
            queue.insert(work, at: 0)
        } else { queue.append(work) }
        pending = queue.count
        if expiry == nil { scheduleExpiry() }
        schedule()
    }

    private func scheduleExpiry() {
        guard let first = queue.map(\.created).min() else { return }
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: first.advanced(by: .seconds(60)), clock: .continuous) } catch { return }
            guard let self else { return }
            self.expiry = nil
            if self.queue.contains(where: \.expired) {
                self.preempt()
                self.queue.removeAll(where: \.expired)
                self.pending = self.queue.count
                self.schedule()
            }
            self.scheduleExpiry()
        }
    }

    private func schedule(immediate: Bool = false) {
        guard operational, !active, worker == nil, let job = queue.first else { return }
        let token = epoch
        let delay = immediate ? Duration.milliseconds(15) : (job.isManual ? .milliseconds(40) : settings.intensity.delay)
        worker = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.epoch == token, !self.active, !Task.isCancelled else { return }
            let data = self.ledger
            self.analyzing = true
            let manual = self.manual, background = self.settings.background
            let model = self.installedModel && self.settings.useSpelling
            let task = Task.detached(priority: .utility) {
                job.perform(data, manual: manual, background: background, model: model)
            }
            let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard token == self.epoch, !Task.isCancelled, !self.active else { return }
            self.worker = nil
            self.analyzing = false
            if !self.queue.isEmpty { self.queue.removeFirst() }
            self.pending = self.queue.count
            if let result, !job.expired {
                if let decision = result.decision { self.lastDecision = decision }
                self.ledger = result.data
                if let index = result.index { self.publish(index) }
                self.saveSoon()
            }
            if self.queue.isEmpty { self.expiry?.cancel(); self.expiry = nil }
            self.schedule(immediate: self.settings.intensity != .light)
        }
    }

    private func preempt() {
        epoch += 1
        worker?.cancel()
        worker = nil
        if analyzing { analyzing = false }
    }

    func discard() {
        generation += 1
        preempt()
        expiry?.cancel()
        expiry = nil
        queue.removeAll()
        pending = 0
        lastDecision = nil
    }

    private func rebuild() {
        publish(PersonalizationIndex(rules: ledger.rules, manual: manual, background: settings.background,
                                     model: installedModel && settings.useSpelling))
    }

    private func publish(_ replacement: PersonalizationIndex) {
        index = replacement
        if index.hasConditional && operational { languageModel?.prepare() }
        else { languageModel?.suspend() }
    }


    func update(_ change: (inout LearningLedger) throws -> Void, allowUndo: Bool = true) throws {
        guard storageReady else { throw LearningError.unreadable }
        preempt()
        defer { schedule() }
        var data = ledger
        try change(&data)
        // Destructive decisions discard queued observations, including a
        // potentially rescheduled re-creation of the rule being removed.
        if !allowUndo { discard() }
        guard data != ledger else { return }
        lastDecision = allowUndo ? data.decision(since: ledger.rules) : nil
        ledger = data
        rebuild()
        saveSoon()
        if !allowUndo { flush() }
    }

    func undo() {
        guard let lastDecision, storageReady else { return }
        discard()
        ledger.undo(lastDecision)
        rebuild()
        saveSoon()
    }

    func expire() {
        guard storageReady else { return }
        var data = ledger
        data.expire()
        if data != ledger {
            preempt()
            lastDecision = nil
            ledger = data
            rebuild()
            saveSoon()
            schedule()
        }
    }

    private func saveSoon() {
        guard storageReady, file != nil else { return }
        guard delayedSave == nil else { return }
        // Collapse a batch of reviews and edits into a single atomic save.
        delayedSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, let disk = self.file else { return }
            self.delayedSave = nil
            let data = self.ledger
            self.writeGeneration += 1
            let serial = self.writeGeneration
            self.writes.async {
                do {
                    try disk.save(data)
                    Task { @MainActor [weak self] in
                        if self?.writeGeneration == serial { self?.error = "" }
                    }
                } catch {
                    let message = error.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self, self.writeGeneration == serial else { return }
                        self.error = "Couldn’t save personalization. " + message
                    }
                }
            }
        }
    }

    func flush() {
        guard let file, storageReady else { return }
        delayedSave?.cancel()
        delayedSave = nil
        let data = ledger
        writeGeneration += 1
        do {
            try writes.sync { try file.save(data) }
            error = ""
        } catch {
            self.error = "Couldn’t save personalization. " + error.localizedDescription
        }
    }
}

