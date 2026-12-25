import Foundation

/// Transient input owned only by the bounded work queue. This type deliberately
/// has no Codable conformance, and neither text field is present in ReviewReport.
public struct ReviewInput: Sendable {
    public let id: UUID
    let raw: String
    let final: String
    let options: WritingOptions
    let cues: [SpeechCue]
    public let context: LearningContext
    public let applied: [UUID]
    public let considered: [UUID]
    public let supplementalBytes: Int

    public init(id: UUID = UUID(), raw: String, final: String, options: WritingOptions, bundle: String = "",
                cues: [SpeechCue] = [], applied: [UUID] = [], considered: [UUID] = [], supplementalBytes: Int = 0,
                storeApplication: Bool = true) {
        self.id = id
        self.raw = raw
        self.final = final
        var policy = options
        policy.instructionTerms = [] // Other vocabulary never belongs in a review job.
        self.options = policy
        self.cues = Array(cues.prefix(450))
        self.context = LearningContext(style: options.style, bundle: bundle, field: options.field, storeApplication: storeApplication)
        self.applied = applied
        self.considered = considered
        self.supplementalBytes = supplementalBytes
    }

    public var eligible: Bool {
        options.mode == .intelligent && !options.terminal && options.output != .programming && context.eligible &&
        LearningPrivacy.allows(raw) && LearningPrivacy.allows(final) &&
        !LearningPrivacy.protected(raw) && !LearningPrivacy.protected(final) &&
        !raw.hasCleanupMatch(#"^\s*(?:literal|verbatim|scratch that|delete that|undo that|new paragraph|new line)\b"#)
    }
}

/// A finding is not a label. Even a term that disappears can be an intentional
/// correction. Only constrained proposals can make it to the validation gate.
public struct ReviewReport: Sendable {
    public let id: UUID
    public internal(set) var findings = Set<ErrorCategory>()
    public internal(set) var resolved = Set<ErrorCategory>()
    var proposals = [RuleProposal]()
    var regressions = Set<UUID>()
    public var proposed: [RuleDefinition] { proposals.map(\.definition) }
}

public enum AutonomousReview {
    private static let letters = #"(?<![\p{L}\d.])(?-i:[A-Z](?:[ ]+[A-Z]){2,7})(?![\p{L}\d])"#
    private static let revision = #"\b(?:scratch that|wait no|actually make that|sorry i (?:meant|mean)|on second thought|no actually|let me start over)\b"#
    private static let arrangement = #"\b(?:first|step one|number one)\b.*\b(?:second|step two|number two)\b.*\b(?:third|step three|number three)\b"#
    private static let grammar = #"\b(?:we is|you was|should of|i are|we needs|he don['’]t|i need you send|the files is|it are|they was|please let me know if have)\b"#
    private static let echo = #"\b(the|an|i|and|to|for|we|they|of|in|with) +\1\b"#
    private static let severe = #"\b(?:never|not|mustn['’]t|cannot|won['’]t|do(?:es)?n['’]t|can['’]t|without|except|unless)\b"#
    private static let meaning = #"\b(?:(?:understand(?:ing)?|interpret(?:ation)?|meaning|aware(?:ness)?) (?:of |the |of the )?contacts|contacts (?:of (?:the |this |my |your )?(?:sentence|paragraph|passage|prompt|conversation|text|statement|question|discussion|word)|window)|(?:linguistic|semantic|conversational|surrounding) contacts)\b"#

    static func contextIssue(_ text: String) -> Bool {
        LearningTopic.language.matches(text) && text.hasCleanupMatch(meaning)
    }

    public static func evaluate(_ input: ReviewInput, rules: [ImprovementRule] = []) -> ReviewReport? {
        guard !Task.isCancelled, input.eligible else { return nil }
        let raw = input.raw, final = input.final, options = input.options
        let lower = final.lowercased()
        var report = ReviewReport(id: input.id)
        func diagnose(_ category: ErrorCategory, _ test: (String) -> Bool) {
            if test(final) { report.findings.insert(category) }
            else if test(raw) { report.resolved.insert(category) }
        }
        func propose(_ definition: RuleDefinition, _ category: ErrorCategory, _ evidence: Set<Evidence>,
                     weak: Bool = false) {
            report.findings.insert(category)
            guard report.proposals.count < 5, definition.safe,
                  !report.proposals.contains(where: { $0.definition == definition }),
                  !rules.contains(where: { [.disabled,.reverted,.retired].contains($0.status) && $0.definition.blocksVariant(definition) })
            else { return }
            report.proposals.append(RuleProposal(definition: definition, category: category, evidence: evidence, weakSignal: weak))
        }
        func lowConfidence(at token: String) -> Bool {
            let range = (raw as NSString).range(of: token, options: .caseInsensitive)
            guard range.location != NSNotFound else { return false }
            return input.cues.contains { $0.offset >= 0 && $0.length > 0 && $0.offset <= raw.utf16.count &&
                $0.length <= raw.utf16.count && $0.offset < range.upperBound && $0.offset+$0.length > range.location &&
                $0.confidence.isFinite && $0.confidence < 0.62 }
        }

        if options.strength != .gentle {
            diagnose(.revisions) { $0.hasCleanupMatch(revision) }
            diagnose(.grammar) { $0.hasCleanupMatch(grammar) }
            if !options.keepRepetitions { diagnose(.repetition) { $0.hasCleanupMatch(echo) } }
        }
        if options.autoLayout && options.lists {
            diagnose(.organization) { !$0.contains("\n") && $0.hasCleanupMatch(arrangement) }
        }
        if options.field.restrictsLayout && final.contains("\n") ||
            (options.style == .messaging && !raw.contains("\n") && final.contains("\n\n") && raw.count < 120) ||
            (options.style == .email && options.formatEmail && !final.contains("\n") && final.hasCleanupMatch(#"^(?:dear|hello|good morning) \w+[,!].{35,}(?:regards|sincerely|best wishes), \w+"#)) {
            report.findings.insert(.context)
        }
        if options.style == .messaging && !raw.hasCleanupMatch(#"\b(?:regards|sincerely|dear|appreciate)\b"#) &&
            final.hasCleanupMatch(#"\b(?:regards|sincerely|dear|appreciate)\b"#) { report.findings.insert(.style) }
        if !options.lowercase {
            diagnose(.formatting) { $0.hasCleanupMatch(#"[a-z]{2}[.!?] (?-i:[a-z]{2})|[!?]{4,}|[,;][,;]"#) }
        }
        if raw != final {
            let missingNegation = raw.cleanupMatches(severe).count != final.cleanupMatches(severe).count
            if !raw.hasCleanupMatch(revision), (missingNegation || raw.split(whereSeparator: \.isWhitespace).count > 10 &&
                final.utf8.count * 2 < raw.utf8.count) { report.findings.insert(.omissions) }
            if missingNegation || (!raw.hasCleanupMatch(grammar) && final.hasCleanupMatch(grammar)) ||
                (!raw.hasCleanupMatch(echo) && final.hasCleanupMatch(echo)) { report.findings.insert(.cleanup) }
            // Only attribute a regression if the operand actually caused it.
            // Do not punish an unrelated rule used in the same take.
            lazy var spokenWords = VocabularyMatcher.TokenSequence(raw)
            lazy var deliveredWords = VocabularyMatcher.TokenSequence(final)
            for rule in rules where input.applied.contains(rule.id) && !rule.explicit {
                let d = rule.definition
                let doubled = d.replacement + " " + d.replacement
                let newDuplicate = d.kind.isTerm && !d.lettersEqual && !d.replacement.contains(" ") &&
                    deliveredWords.contains(doubled) && !spokenWords.contains(doubled) &&
                    (spokenWords.contains(d.original + " " + d.replacement) ||
                     spokenWords.contains(d.replacement + " " + d.original))
                if d.kind.isTerm && (d.original.hasCleanupMatch(severe) != d.replacement.hasCleanupMatch(severe) || newDuplicate ||
                    !d.topic.matches(raw) || !d.applies(to: input.context, text: raw)) {
                    report.regressions.insert(rule.id)
                    report.findings.insert(.vocabulary)
                }
            }
        }
        guard !Task.isCancelled else { return nil }
        if !options.lowercase && Initialisms.permitsLearning(raw) {
            diagnose(.acronym) { $0.hasCleanupMatch(letters) }
            // Independent orthographic corroboration may come from a matching
            // expansion or a compact token already present in the ASR input.
            // Require support at a unique, complete occurrence in the
            // recognizer output. A clean-up edit cannot provide its own
            // corroboration or borrow it from a previous sentence.
            let source = raw as NSString
            let delivered = final as NSString
            let original = raw.cleanupMatches(letters)
            let remaining = raw == final ? original : final.cleanupMatches(letters)
            for match in remaining.prefix(4) {
                let term = delivered.substring(with: match.range)
                let spoken = original.filter { source.substring(with: $0.range) == term }
                guard spoken.count == 1, let hit = spoken.first else { continue }
                let compact = term.replacingOccurrences(of: " ", with: "")
                let before = source.substring(to: hit.range.location)
                let after = source.substring(from: hit.range.upperBound)
                if before.hasCleanupMatch(#"(?-i:(?:^| )[A-Z] +$)"#) ||
                    after.hasCleanupMatch(#"(?-i:^ +[A-Z]\b)"#) { continue }
                let boundary: (Character) -> Bool = { $0.isNewline || ".!?;".contains($0) }
                let left = before.reversed().prefix(while: { !boundary($0) }).reversed()
                let prefix = String(left).split { !$0.isLetter }.suffix(12)
                let suffix = after.prefix(while: { !boundary($0) }).split { !$0.isLetter }.prefix(12)
                var evidence = Set<Evidence>()
                if prefix.contains(Substring(compact)) || suffix.contains(Substring(compact)) {
                    evidence.insert(.compact)
                }
                let preceding = prefix.last.map { ["or","aka","abbreviated"].contains($0.lowercased()) } == true
                    ? prefix.dropLast() : prefix[...]
                let initials = preceding.suffix(compact.count).compactMap(\.first)
                if String(initials).uppercased() == compact && preceding.suffix(compact.count).allSatisfy({ $0.count > 1 }) {
                    evidence.insert(.expansion)
                }
                let tech = LearningTopic.computing.matches((Array(prefix) + Array(suffix)).joined(separator: " "))
                if tech { evidence.insert(.technical) }
                guard !evidence.isEmpty else { continue }
                let d = RuleDefinition(.initialism, original: term, replacement: compact,
                                       topic: tech && evidence == [.technical] ? .computing : .any)
                propose(d, .acronym, evidence, weak: lowConfidence(at: term))
            }
        }
        if options.strength != .gentle {
            diagnose(.recognition) { contextIssue($0) }
            if contextIssue(final) && raw.hasCleanupMatch(#"\bcontacts\b"#) {
                let weak = lowConfidence(at: "contacts")
                propose(RuleDefinition(.context, original: "contacts", replacement: "context", topic: .language),
                        .recognition, weak ? [.grammar,.uncertainty] : [.grammar], weak: weak)
            }
            if !options.preserveNumbers && AdaptiveFormatting.trigger(.timeRevision, lower: lower) {
                let original = AdaptiveFormatting.reviseTimes(raw)
                let remaining = raw == final ? original : AdaptiveFormatting.reviseTimes(final)
                let evidence = original.evidence.intersection(remaining.evidence)
                if evidence.contains(.clock) {
                    let weak = input.cues.contains { cue in
                        guard cue.confidence.isFinite, cue.confidence < 0.55,
                              cue.offset >= 0, cue.offset < raw.utf16.count,
                              cue.length > 0, cue.length <= raw.utf16.count - cue.offset else { return false }
                        return original.ranges.contains { cue.offset < $0.upperBound && cue.offset + cue.length > $0.location }
                    }
                    propose(.init(.timeRevision, style: options.style), .revisions, evidence, weak: weak)
                }
            }
            if !options.keepRepetitions && AdaptiveFormatting.trigger(.echo, lower: lower),
               AdaptiveFormatting.transform(final, using: .init(.echo)) != final {
                propose(.init(.echo, style: options.style), .repetition, [.structure])
            }
            if input.context.storeApplication, options.style == .messaging, final.hasCleanupMatch(AdaptiveFormatting.conversation) {
                propose(.init(.tone, style: .messaging, app: input.context.appScope), .style, [.grammar])
            }
        }
        if options.autoLayout {
            for kind: ImprovementKind in [.paragraph, .instructions] {
                if kind == .instructions && (!options.lists || options.bullets) { continue }
                if kind == .paragraph && options.paragraphLength == .long { continue }
                let d = RuleDefinition(kind, style: options.style)
                if AdaptiveFormatting.trigger(kind, lower: lower), AdaptiveFormatting.transform(final, using: d) != final {
                    propose(d, .organization, [.structure])
                }
            }
        }
        return Task.isCancelled ? nil : report
    }
}

