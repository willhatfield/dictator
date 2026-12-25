import Foundation

public struct LearningTotals: Codable, Sendable, Equatable {
    public internal(set) var deliveries = 0
    public internal(set) var observable = 0
    public internal(set) var reviewed = 0
    public internal(set) var potential = 0
    public internal(set) var confirmed = 0
    public internal(set) var submittedEdits = 0
    public internal(set) var proposed = 0
    public internal(set) var validated = 0
    public internal(set) var activated = 0
    public internal(set) var reverted = 0
    public internal(set) var uses = 0
    public internal(set) var modelChecks = 0
    public internal(set) var modelAccepted = 0
    public internal(set) var categories = [String: Int]()
    public internal(set) var resolved = 0
}

public struct LearningDay: Codable, Identifiable, Sendable, Equatable {
    public let id: Date
    public internal(set) var counts = LearningTotals()
}

public struct LearningActivity: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public let date: Date
    public let categories: [ErrorCategory]
    public let findings: Int
    public let proposals: Int
    public let resolved: Int
    public let milliseconds: Double
}

public enum LearningError: LocalizedError {
    case invalid, conflict, wrongVersion, capacity, unreadable, missing

    public var errorDescription: String? {
        switch self {
        case .invalid: "Check the spelling and scope. Use short, distinct words or names without sensitive details."
        case .conflict: "Another active rule has a conflicting spelling. Disable that rule first."
        case .wrongVersion: "This file uses another version. The existing data has been left intact."
        case .capacity: "Personalization is full. Remove unused suggestions to make more room."
        case .unreadable: "The personalization file could not be verified. It has been left intact."
        case .missing: "This suggestion is no longer available."
        }
    }
}

public struct LearningLedger: Codable, Sendable, Equatable {
    public static let capacity = 1024
    public static let version = 1
    public private(set) var schema = version
    public private(set) var rules = [ImprovementRule]()
    public private(set) var totals = LearningTotals()
    public private(set) var daily = [LearningDay]()
    public private(set) var recent = [LearningActivity]()
    public private(set) var revision = 0
    private var reviews = [UUID]()
    private var deliveries = [UUID]()
    private var edits = [UUID]()

    public init() {}

    private static func unique(_ take: UUID, in list: inout [UUID]) -> Bool {
        if list.contains(take) { return false }
        list.append(take)
        if list.count > 64 { list.removeFirst(list.count - 64) }
        return true
    }

    private mutating func count(_ date: Date, _ update: (inout LearningTotals) -> Void) {
        update(&totals)
        let day = Calendar.current.startOfDay(for: date)
        if let index = daily.lastIndex(where: { $0.id == day }) {
            update(&daily[index].counts)
        } else {
            var entry = LearningDay(id: day)
            update(&entry.counts)
            daily.append(entry)
            daily.sort { $0.id < $1.id }
            if daily.count > 90 { daily.removeFirst() }
        }
    }

    public mutating func delivered(_ id: UUID, considered: [UUID], applied: [UUID], observable: Bool,
                                  scored: UUID? = nil, score: SpellingScore? = nil, now: Date = Date()) {
        guard Self.unique(id, in: &deliveries) else { return }
        var uses = 0
        for key in Set(considered.prefix(CleanupContract.maxInstructions)) {
            guard let i = rules.firstIndex(where: { $0.id == key && [.active,.conditional].contains($0.status) }),
                  rules[i].lastCheck != id else { continue }
            let partial = rules[i].status == .active && key == scored
            if partial && rules[i].partialInitialisms.isEmpty { continue }
            if rules[i].status == .conditional || partial {
                guard let score, key == scored else { continue }
                rules[i].modelChecks += 1
                rules[i].lastModelTokens = score.tokens
                if score.prefersReplacement { rules[i].modelAccepted += 1 }
                count(now) {
                    $0.modelChecks += 1
                    if score.prefersReplacement { $0.modelAccepted += 1 }
                }
            }
            rules[i].lastCheck = id
            rules[i].checks += 1
            if applied.contains(key) {
                uses += 1
                rules[i].applications += 1
                rules[i].lastApplied = now
                if partial { rules[i].partialMisses = 0 }
                else { rules[i].noEffect = 0 }
            } else if partial {
                let misses = (rules[i].partialMisses ?? 0) + 1
                rules[i].partialMisses = misses
                if rules[i].partialVariantsRetired { revision += 1 }
            } else {
                rules[i].noEffect += 1
                if rules[i].noEffect >= 12 && !rules[i].explicit {
                    rules[i].status = .retired
                    revision += 1
                }
            }
        }
        count(now) {
            $0.deliveries += 1
            $0.uses += uses
            if observable { $0.observable += 1 }
        }
    }

    /// Called once, only when the span has been read back exactly and both
    /// accessibility notifications were successfully attached.
    public mutating func observationStarted(now: Date = Date()) { count(now) { $0.observable += 1 } }

    public mutating func reviewed(_ report: ReviewReport, milliseconds: Double = 0, now: Date = Date()) {
        guard Self.unique(report.id, in: &reviews) else { return }
        let started = uptime()
        let before = totals.proposed
        for key in report.regressions { contradict(key, reversed: true, now: now) }
        for proposal in report.proposals {
            observe(proposal, take: report.id, now: now)
        }
        count(now) { counters in
            counters.reviewed += 1
            counters.potential += report.findings.count
            counters.resolved += report.resolved.count
            for category in report.findings { counters.categories[category.rawValue, default: 0] += 1 }
        }
        recent.insert(LearningActivity(id: UUID(), date: now, categories: report.findings.sorted { $0.rawValue < $1.rawValue },
            findings: report.findings.count, proposals: totals.proposed - before, resolved: report.resolved.count,
            milliseconds: milliseconds.isFinite ? min(60_000, max(0, milliseconds + (uptime() - started) * 1000)) : 0), at: 0)
        recent = Array(recent.prefix(24))
    }

    /// Only call after the AX observer has verified a move back into the
    /// tracked span and revalidated focus, selection and both boundaries.
    public mutating func edited(_ id: UUID, inserted: String, edited: String, context: LearningContext,
                                applied: [UUID] = [], now: Date = Date()) {
        guard context.eligible, inserted != edited, LearningPrivacy.allows(inserted),
              LearningPrivacy.allows(edited), !LearningPrivacy.protected(inserted),
              !LearningPrivacy.protected(edited), Self.unique(id, in: &edits) else { return }
        var changes = EditLearning.proposals(inserted, edited, in: context)
        var reversals = 0
        if !applied.isEmpty {
            let pairs = EditLearning.deltas(inserted, edited)
            lazy var delivered = VocabularyMatcher.TokenSequence(inserted)
            for key in Set(applied) {
                guard let item = rules.first(where: { $0.id == key }), [.active,.conditional].contains(item.status) else { continue }
                let d = item.definition
                let reversed: Bool
                if d.kind.isTerm {
                    let endings = item.status == .active ? d.endings : []
                    let surfaces = Set(([""] + endings).map { VocabularyMatcher.key(d.replacement + $0) })
                    // Restore a single attributable name inside a joined
                    // product. A literal join is independently verifiable.
                    // Identical names elsewhere make attribution ambiguous.
                    for pair in pairs {
                        guard let product = EditLearning.joinedOriginal(pair, using: d) else { continue }
                        changes.removeAll { $0.definition.original.caseInsensitiveCompare(pair.before) == .orderedSame }
                        guard !item.explicit, item.status == .active,
                              surfaces.reduce(0, { $0 + delivered.occurrences(of: $1) }) == 1 else { continue }
                        changes.append(RuleProposal(definition: product, category: .vocabulary,
                                                    evidence: [.manual, .equivalent]))
                    }
                    let candidates = pairs.compactMap { pair -> EditLearning.Delta? in
                        var before = pair.before, after = pair.after
                        if !surfaces.contains(VocabularyMatcher.key(before)),
                           let changed = pair.changedBefore, let value = pair.changedAfter {
                            before = changed
                            after = value
                        }
                        guard surfaces.contains(VocabularyMatcher.key(before)) else { return nil }
                        // Suppress the expanded proposal as well as the base.
                        // Reversing a learned name before "Labs" must never
                        // leave a learned reverse phrase for that entire name.
                        changes.removeAll { $0.definition.original.caseInsensitiveCompare(pair.before) == .orderedSame }
                        // An S can be part of the acronym itself. Only strip a
                        // suffix when it accounts for the complete surface.
                        let surface = VocabularyMatcher.key(before)
                        if let ending = endings.first(where: { VocabularyMatcher.key(d.replacement + $0) == surface }) {
                            guard VocabularyMatcher.key(after).hasSuffix(VocabularyMatcher.key(ending)) else { return nil }
                            after.removeLast(ending.count)
                        }
                        return EditLearning.Delta(before: before, after: after)
                    }
                    // A diff cannot attribute an edit to a specific rule when
                    // the same spelling was also present elsewhere. Neither
                    // reverse it nor manufacture a competing reverse rule.
                    if !candidates.isEmpty && surfaces.reduce(0, { $0 + delivered.occurrences(of: $1) }) != 1 {
                        changes.removeAll { $0.definition.original.caseInsensitiveCompare(d.replacement) == .orderedSame }
                        continue
                    }
                    let heard = [d.original] + item.partialInitialisms.map(\.original)
                    reversed = candidates.contains { change in
                        heard.contains { change.after.caseInsensitiveCompare($0) == .orderedSame }
                    }
                    // A new preference C for the delivered B should replace
                    // A→B directly. Never create a B→C translation chain.
                    if !reversed, !item.explicit, candidates.count == 1, let change = candidates.first {
                        changes.removeAll { $0.definition.original.caseInsensitiveCompare(d.replacement) == .orderedSame }
                        let next = RuleDefinition(.vocabulary, original: d.original, replacement: change.after,
                                                  topic: d.topic, style: d.style, app: d.app)
                        if change.after != d.replacement, EditLearning.qualifies(next) {
                            changes.append(RuleProposal(definition: next, category: .vocabulary, evidence: [.manual]))
                        }
                    }
                } else {
                    reversed = AdaptiveFormatting.transform(edited, using: d) == inserted
                }
                if reversed {
                    changes.removeAll { $0.definition.overlaps(d) }
                    contradict(key, reversed: true, now: now)
                    reversals += 1
                }
            }
        }
        var observed = [RuleDefinition]()
        for proposal in changes {
            let candidate = proposal.definition
            guard !observed.contains(where: {
                $0.kind == candidate.kind && $0.original.caseInsensitiveCompare(candidate.original) == .orderedSame &&
                $0.topic == candidate.topic && $0.style == candidate.style && $0.app == candidate.app
            }) else { continue }
            observed.append(candidate)
            observe(proposal, take: id, now: now)
        }
        if !observed.isEmpty || reversals > 0 {
            count(now) {
                $0.submittedEdits += 1
                $0.confirmed += observed.count + reversals
            }
        }
    }

    private mutating func contradict(_ id: UUID, reversed: Bool, now: Date) {
        guard let i = rules.firstIndex(where: { $0.id == id }), !rules[i].explicit,
              [.active,.pending,.conditional].contains(rules[i].status) else { return }
        rules[i].contradictions += 1
        rules[i].agreementsSinceConflict = 0
        if reversed { rules[i].reversals += 1 }
        rules[i].confidence = max(0, rules[i].confidence - (reversed ? 0.55 : 0.28))
        if [.active,.conditional].contains(rules[i].status) && (reversed || rules[i].contradictions >= 2 || rules[i].status == .conditional) {
            rules[i].status = .reverted
            count(now) { $0.reverted += 1 }
        }
        revision += 1
    }

    private mutating func observe(_ proposal: RuleProposal, take: UUID, now: Date) {
        let d = proposal.definition
        guard d.safe, !proposal.manual || EditLearning.qualifies(d) else { return }
        guard !rules.contains(where: {
            [.disabled,.reverted,.retired].contains($0.status) && $0.definition.blocksVariant(d)
        }) else { return }
        let existing = rules.firstIndex {
            let e = $0.definition
            return d.kind == e.kind && d.original.caseInsensitiveCompare(e.original) == .orderedSame &&
                d.replacement == e.replacement && d.app == e.app && d.topic == e.topic && d.style == e.style
        }
        if let i = existing, ![.active,.conditional,.pending].contains(rules[i].status) { return }
        if let i = existing, rules[i].explicit || rules[i].source == .imported { return }
        var conflict = rules.filter { item in
            item.id != existing.map({ rules[$0].id }) && [.active,.pending,.conditional].contains(item.status) && d.overlaps(item.definition)
        }
        if proposal.manual {
            for item in conflict where item.definition.original.caseInsensitiveCompare(d.original) == .orderedSame {
                contradict(item.id, reversed: false, now: now)
            }
            conflict = conflict.compactMap { previous in
                rules.first { $0.id == previous.id && [.active,.conditional,.pending].contains($0.status) }
            }
        }
        var rule: ImprovementRule
        if let i = existing { rule = rules[i] }
        else {
            guard rules.count < Self.capacity else { return }
            rule = ImprovementRule(d, source: proposal.manual ? .edit : .review, category: proposal.category, now: now)
            // Invalid hypotheses never enter the knowledge base.
            guard RuleValidation.passes(d) else { return }
            rule.validated = true
            count(now) { $0.proposed += 1; $0.validated += 1 }
        }
        if !rule.recentTakes.contains(take) {
            rule.observations += 1
            rule.lowSignal += proposal.weakSignal ? 1 : 0
            rule.recentTakes.append(take)
            if rule.recentTakes.count > 16 { rule.recentTakes.removeFirst() }
        }
        if proposal.manual {
            rule.manual += 1
            rule.agreementsSinceConflict += 1
            rule.source = .edit
        }
        rule.evidence.formUnion(proposal.evidence)
        rule.observed = now
        let decision = Self.assess(rule)
        rule.confidence = decision.score
        let conditional = rule.manual == 2 && rule.contradictions == 0 && rule.reversals == 0 && d.eligibleForScoring
        if rule.status == .pending || rule.status == .conditional, decision.activate || conditional, rule.validated,
           !conflict.contains(where: { [.active,.conditional].contains($0.status) || $0.manual > 0 && $0.manual >= rule.manual }) {
            let next: RuleStatus = decision.activate ? .active : .conditional
            if rule.status != next {
                rule.status = next
                revision += 1
                if next == .active { count(now) { $0.activated += 1 } }
            }
        }
        if let i = existing {
            let prior = rules[i]
            if prior.status == rule.status, [.active,.conditional].contains(rule.status),
               prior.source != rule.source || prior.confidence != rule.confidence ||
               prior.partialInitialisms != rule.partialInitialisms { revision += 1 }
            rules[i] = rule
        } else {
            // Pending and disabled spellings also reserve the literal
            // against inferred variants. Publish the reservation immediately.
            if d.kind.isPair && rule.status == .pending { revision += 1 }
            rules.append(rule)
        }
    }

    /// The score estimates rule confidence, not transcription accuracy.
    /// Uncorrected uses never raise it. Semantic hypotheses need an edit or
    /// independent structural evidence, even after repeated model agreement.
    private static func assess(_ rule: ImprovementRule) -> (score: Double, activate: Bool) {
        let d = rule.definition
        let reliable = rule.observations - rule.lowSignal
        var score = min(0.71, 0.37 + 0.09 * Double(reliable))
        var ready = false
        if rule.manual > 0 {
            let compact = d.lettersEqual && (d.kind == .initialism ||
                d.original.contains(" ") && !d.replacement.contains(" ") && d.replacement.filter(\.isUppercase).count >= 2)
            let personal = (!d.compoundName && d.replacement.contains(where: \.isUppercase)) || d.kind == .punctuation
            let threshold = compact ? 1 : (personal ? 2 : 3)
            ready = rule.manual >= threshold + rule.contradictions
            score = compact ? 0.98 : min(0.99, 0.60 + Double(rule.manual) * (personal ? 0.18 : 0.12))
        } else {
            switch d.kind {
            case .initialism:
                let support = rule.evidence.contains(.expansion) || rule.evidence.contains(.compact)
                ready = reliable >= (support ? 1 : 2) && (support || d.topic == .computing)
                if ready { score = support ? 0.97 : 0.91 }
            case .timeRevision:
                // Two different structural signals, not two votes from a model.
                ready = reliable >= 3 && rule.evidence.isSuperset(of: [.clock,.meridiem,.numeric,.spoken])
                if ready { score = 0.94 }
            case .instructions, .paragraph, .tone:
                ready = reliable >= 2 && rule.evidence.contains(d.kind == .tone ? .grammar : .structure)
                if ready { score = 0.91 }
            case .echo:
                ready = reliable >= 3 && rule.evidence.contains(.structure)
                if ready { score = 0.90 }
            default: break
            }
        }
        // Pending alternatives may recover from an early disagreement.
        // Disabled or reversed entries cannot get here.
        let reaffirmed = rule.agreementsSinceConflict >= 3 && rule.reversals == 0
        let conflicts = reaffirmed ? 0 : rule.contradictions
        let penalty = min(0.7, 0.2 * Double(conflicts) + 0.35 * Double(rule.reversals))
        score = max(0, score - penalty)
        return (score, ready && score >= 0.88)
    }


    @discardableResult
    public mutating func approve(_ id: UUID, edit: RuleDefinition? = nil, now: Date = Date()) throws -> UUID {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { throw LearningError.missing }
        let d = edit ?? rules[i].definition
        guard RuleValidation.passes(d) else { throw LearningError.invalid }
        guard !rules.contains(where: { $0.id != id && [.active,.conditional].contains($0.status) && d.overlaps($0.definition) }) else {
            throw LearningError.conflict
        }
        let wasActive = rules[i].status == .active, tested = rules[i].validated
        if d != rules[i].definition {
            guard !rules.contains(where: { $0.id != id && $0.definition == d }) else { throw LearningError.conflict }
            let old = rules[i]
            rules[i] = ImprovementRule(d, source: .personal, category: old.category, now: now, id: id)
        }
        rules[i].status = .active
        rules[i].confidence = 1
        rules[i].explicit = true
        rules[i].markedIncorrect = nil
        rules[i].validated = true
        rules[i].noEffect = 0
        if !wasActive { count(now) { $0.activated += 1 } }
        if !tested { count(now) { $0.validated += 1 } }
        revision += 1
        return id
    }

    @discardableResult
    public mutating func add(_ definition: RuleDefinition, now: Date = Date()) throws -> UUID {
        if let existing = rules.first(where: { $0.definition == definition }) {
            return try approve(existing.id, now: now)
        }
        guard rules.count < Self.capacity else { throw LearningError.capacity }
        let rule = ImprovementRule(definition, source: .personal, category: .vocabulary, now: now)
        rules.append(rule)
        do { return try approve(rule.id, now: now) }
        catch { rules.removeLast(); throw error }
    }

    /// Explicit feedback is available even where AX cannot verify the
    /// reversal. Keep it distinct from an automatic rollback and from a
    /// confirmed text edit. Never fetch surrounding text or reopen an editor.
    public mutating func markIncorrect(_ observed: ImprovementRule) throws {
        guard let i = rules.firstIndex(where: { $0.id == observed.id }),
              rules[i].definition == observed.definition, rules[i].lastApplied == observed.lastApplied,
              rules[i].applications > 0, rules[i].lastApplied != nil,
              !rules[i].explicit, [.active,.conditional].contains(rules[i].status) else { throw LearningError.missing }
        rules[i].markedIncorrect = true
        rules[i].contradictions += 1
        rules[i].confidence = max(0, rules[i].confidence - 0.55)
        rules[i].agreementsSinceConflict = 0
        rules[i].status = .disabled
        revision += 1
    }

    public mutating func disable(_ id: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].status = .disabled
        revision += 1
    }

    public mutating func delete(_ id: UUID) {
        rules.removeAll { $0.id == id }
        revision += 1
    }

    /// Keep just the changed definitions and decisions. This one-step undo
    /// cannot silently roll back later use statistics or unrelated rules.
    public struct Decision: Sendable {
        fileprivate let before: [UUID: ImprovementRule]
        fileprivate let after: [UUID: ImprovementRule]
    }

    public func decision(since entries: [ImprovementRule]) -> Decision? {
        let old = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let changed = rules.filter { old[$0.id] != $0 }
        guard !changed.isEmpty else { return nil }
        return Decision(before: Dictionary(uniqueKeysWithValues: changed.compactMap { rule in
            old[rule.id].map { ($0.id, $0) }
        }), after: Dictionary(uniqueKeysWithValues: changed.map { ($0.id, $0) }))
    }

    public mutating func undo(_ decision: Decision) {
        guard decision.after.allSatisfy({ id, expected in
            guard let item = rules.first(where: { $0.id == id }) else { return false }
            return item.definition == expected.definition && item.status == expected.status &&
                item.explicit == expected.explicit && item.observations == expected.observations
        }) else { return }
        rules = rules.compactMap { current in
            guard decision.after[current.id] != nil else { return current }
            guard var prior = decision.before[current.id] else { return nil }
            if current.definition == prior.definition {
                prior.applications = current.applications
                prior.checks = current.checks
                prior.modelChecks = current.modelChecks
                prior.modelAccepted = current.modelAccepted
                prior.lastModelTokens = current.lastModelTokens
                prior.partialMisses = current.partialMisses
                prior.lastCheck = current.lastCheck
                prior.lastApplied = current.lastApplied
            }
            return prior
        }
        revision += 1
    }

    public mutating func resetReviews() {
        rules.removeAll { $0.source == .review && !$0.explicit }
        totals = LearningTotals()
        daily.removeAll()
        recent.removeAll()
        reviews.removeAll()
        edits.removeAll()
        deliveries.removeAll()
        revision += 1
    }

    public mutating func resetVocabulary() {
        rules.removeAll { !$0.explicit && $0.source != .review }
        revision += 1
    }

    public mutating func expire(now: Date = Date()) {
        let month = now.addingTimeInterval(-30 * 86_400)
        let prior = rules.count
        rules.removeAll { !$0.explicit && $0.status == .pending && $0.observed < month }
        if rules.count != prior { revision += 1 }
        for i in rules.indices where !rules[i].explicit && [.active,.conditional].contains(rules[i].status) {
            if max(rules[i].lastApplied ?? rules[i].created, rules[i].observed) < now.addingTimeInterval(-180 * 86_400) {
                rules[i].status = .retired
                revision += 1
            }
        }
        recent.removeAll { $0.date < month }
        daily.removeAll { $0.id < now.addingTimeInterval(-90 * 86_400) }
    }

    /// Only remove a legacy entry from preferences after the new store commits.
    /// An unsupported legacy item stays in its original decoder and UI.
    public mutating func migrate(_ items: [LearnedCorrection], now: Date = Date()) -> Set<UUID> {
        var migrated = Set<UUID>()
        for item in items {
            let d = RuleDefinition(original: item.original, replacement: item.replacement)
            if let existing = rules.first(where: { $0.id == item.id || $0.definition == d }) {
                // Only acknowledge an idempotent migration. A conflicting item
                // must remain in the original settings with its own approval.
                if existing.definition == d, existing.id == item.id, existing.source == .legacy {
                    migrated.insert(item.id)
                }
                continue
            }
            guard rules.count < Self.capacity, d.safe, RuleValidation.passes(d) else { continue }
            if item.active && rules.contains(where: { $0.status == .active && $0.definition.overlaps(d) }) { continue }
            var rule = ImprovementRule(d, source: .legacy, category: .vocabulary, now: item.observedAt, id: item.id)
            rule.observations = min(1_000_000, max(1, item.count))
            rule.status = item.active ? .active : (item.review == .rejected ? .disabled : .pending)
            rule.explicit = item.review == .approved
            rule.validated = true
            rule.confidence = item.active ? 1 : 0.45
            rules.append(rule)
            migrated.insert(item.id)
            revision += 1
        }
        expire(now: now)
        return migrated
    }

    private struct Transfer: Codable {
        let schema: Int
        let rules: [RuleDefinition]
    }

    /// Never export internal event IDs, activity or transcripts. Trust and
    /// activation decisions are deliberately local to the receiving device.
    public func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Transfer(schema: Self.version, rules: rules.map(\.definition)))
    }

    @discardableResult
    public mutating func importData(_ data: Data, now: Date = Date()) throws -> Int {
        guard data.count <= 1_048_576 else { throw LearningError.capacity }
        let transfer = try JSONDecoder().decode(Transfer.self, from: data)
        guard transfer.schema == Self.version else { throw LearningError.wrongVersion }
        var seen = Set(rules.map(\.definition))
        let added = transfer.rules.filter { seen.insert($0).inserted }
        guard rules.count + added.count <= Self.capacity else { throw LearningError.capacity }
        guard added.allSatisfy(RuleValidation.passes) else { throw LearningError.invalid }
        for definition in added {
            var item = ImprovementRule(definition, source: .imported, category: .vocabulary, now: now)
            item.validated = true
            rules.append(item)
        }
        if !added.isEmpty { revision += 1 }
        return added.count
    }

    func checkIntegrity() throws {
        guard schema == Self.version else { throw LearningError.wrongVersion }
        let bounded = 0..<1_000_000_000
        func valid(_ totals: LearningTotals) -> Bool {
            [totals.deliveries, totals.observable, totals.reviewed, totals.potential, totals.confirmed, totals.submittedEdits,
             totals.proposed, totals.validated, totals.activated, totals.reverted, totals.uses, totals.resolved, totals.modelChecks, totals.modelAccepted]
                .allSatisfy(bounded.contains) &&
                totals.categories.allSatisfy { ErrorCategory(rawValue: $0.key) != nil && bounded.contains($0.value) }
        }
        guard rules.count <= Self.capacity, recent.count <= 24, daily.count <= 90, valid(totals),
              daily.allSatisfy({ valid($0.counts) }), Set(daily.map(\.id)).count == daily.count,
              bounded.contains(revision), reviews.count <= 64, deliveries.count <= 64, edits.count <= 64,
              Set(rules.map(\.id)).count == rules.count,
              rules.allSatisfy({ item in
                  item.definition.safe && item.validated && (0...1).contains(item.confidence) &&
                  [item.observations, item.manual, item.lowSignal, item.reversals, item.contradictions,
                   item.applications, item.checks, item.noEffect, item.modelChecks, item.modelAccepted,
                   item.partialMisses ?? 0, item.agreementsSinceConflict].allSatisfy(bounded.contains) && item.recentTakes.count <= 16
              }) else { throw LearningError.unreadable }
    }
}

