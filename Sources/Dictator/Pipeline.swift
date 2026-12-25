import Foundation
import DictatorCore

struct Recognition {
    enum Action {
        case text(String)
        case command(SpokenCommand)
        case empty
    }
    let action: Action
    let snippet: Bool
    let raw: String
    let cues: [SpeechCue]
    let options: WritingOptions
    let inferenceMS: Double
    let cleanupMS: Double
    let learnable: Bool
    let applied: [UUID]
    let considered: [UUID]
    let supplementalBytes: Int
    let scored: UUID?
    let score: SpellingScore?
}

extension SpeechEngine {
    /// Shared by keyboard dictation and the in-app timing test. Only isolated,
    /// explicitly supported speech tokens can leave this method as commands.
    func recognize(_ take: Take, id: UUID, settings: Preferences, email: Bool,
                   options: WritingOptions? = nil, context: FieldContext? = nil,
                   personalization: PersonalizationIndex? = nil, bundle: String = "", scorer: SpellingEngine? = nil,
                   canPersonalize: Bool = true) async throws -> Recognition {
        let policy = options ?? settings.options(email: email)
        var cues = take.cues
        var raw = take.prefix
        var inference = take.previewMS
        if !take.pcm.isEmpty {
            let reply = try await decode(take.pcm, session: id, speechThreshold: take.speechThreshold)
            let shift = raw.isEmpty ? 0 : raw.utf16.count + 1
            cues += reply.cues.map { $0.shifted(by: shift) }
            inference += reply.milliseconds
            raw = [raw, reply.text].filter { !$0.isEmpty }.joined(separator: " ")
        } else { forget(id) }
        return try await Recognition.process(raw, cues: cues, settings: settings, policy: policy,
                                             context: context, inference: inference, personalization: personalization,
                                             bundle: bundle, scorer: scorer, canPersonalize: canPersonalize && take.canPersonalize)
    }
}

extension Recognition {
    /// Previewing typed input and recognition use the same classification
    /// path. This function has no microphone, editor or history side effects.
    static func process(_ raw: String, cues: [SpeechCue] = [], settings: Preferences,
                        policy: WritingOptions, context: FieldContext? = nil, inference: Double = 0,
                        personalization: PersonalizationIndex? = nil, bundle: String = "", scorer: SpellingEngine? = nil,
                        canPersonalize: Bool = true) async throws -> Self {
        try Task.checkCancellation()
        let start = uptime()
        let action: Recognition.Action
        var snippet = false, learnable = false
        var guidance: CleanupGuidance?
        var scored: UUID?, score: SpellingScore?
        let commands = policy.commands
        if raw.isEmpty {
            action = .empty
        } else if commands, let literal = Cleanup.literalSpeech(raw) {
            action = .text(literal)
        } else if commands, !policy.terminal,
                  let expansion = VoiceShortcut.expansion(for: raw, in: settings.voiceShortcuts) {
            snippet = true
            action = .text(expansion)
        } else if commands, let command = Cleanup.standaloneCommand(raw),
                  !(command.ambiguousInPrompts && [.code, .prompt].contains(policy.style) &&
                    context?.selection == nil && !Cleanup.explicitlyRequestedCommand(raw)) {
            if case .literal(let value) = command {
                let mark = policy.output == .plain && value == "• " ? "- " : policy.typography(value)
                action = .command(.literal(mark))
            } else { action = .command(command) }
        } else {
            let field = policy.useContext && !policy.terminal && policy.mode != .verbatim ? context : nil
            let terms = field?.matchingTerms(in: raw) ?? []
            let destination = LearningContext(style: policy.style, bundle: bundle, field: policy.field)
            learnable = canPersonalize && destination.eligible && !settings.improvement.excluded.contains(destination.bundle) &&
                policy.mode == .intelligent && !policy.terminal && policy.output != .programming &&
                LearningPrivacy.allows(raw) && !LearningPrivacy.protectedText(raw)
            if learnable {
                guidance = personalization?.select(raw, context: destination, options: policy)
            }
            if let scorer, let plan = guidance, let query = plan.spellingQuery(in: raw),
               let judgment = await scorer.evaluate(query) {
                scored = query.id
                score = judgment
                guidance = plan.evaluating(query, score: judgment)
            }
            try Task.checkCancellation()
            let text = await Cleanup.applyTimed(raw, mode: settings.output, dictionary: settings.dictionary + terms,
                                                learned: settings.learn && learnable ? settings.learned : [],
                                                emailContext: policy.emailContext, commands: commands,
                                                formatEmail: settings.formatEmail ?? true, options: policy, cues: cues, guidance: guidance)
            if guidance?.completed == false { learnable = false; guidance = nil }
            if let field, policy.output != .programming {
                action = .text(field.adjust(text, raw: raw, protected: terms + settings.dictionary))
            } else { action = .text(text) }
        }
        try Task.checkCancellation()
        var applied = [UUID]()
        if let guidance, case .text(let value) = action { applied = guidance.applied(in: value, raw: raw) }
        return Recognition(action: action, snippet: snippet, raw: raw, cues: cues, options: policy,
                           inferenceMS: inference, cleanupMS: (uptime() - start) * 1000, learnable: learnable,
                           applied: applied, considered: guidance?.evaluatedInstructions(scored: scored) ?? [], supplementalBytes: guidance?.bytes ?? 0, scored: scored, score: score)
    }
}
