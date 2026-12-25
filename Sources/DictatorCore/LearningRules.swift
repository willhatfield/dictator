import Foundation

/// Versioned data, independent of the history journal. There are no templates,
/// regexes or free-form instructions in the serialized language.
public enum ImprovementKind: String, CaseIterable, Codable, Sendable {
    case vocabulary, initialism, context, punctuation, shortMessage, timeRevision, instructions, paragraph, tone, echo

    public var title: String {
        switch self {
        case .vocabulary: "Vocabulary"
        case .initialism: "Initials and casing"
        case .context: "Word choice"
        case .punctuation: "Punctuation"
        case .shortMessage: "Short messages"
        case .timeRevision: "Time corrections"
        case .instructions: "Steps"
        case .paragraph: "Paragraphs"
        case .tone: "Conversational tone"
        case .echo: "Repetition"
        }
    }

    public var isPair: Bool { self == .vocabulary || self == .initialism || self == .context || self == .punctuation }
    var isTerm: Bool { self == .vocabulary || self == .initialism || self == .context }
    var example: (String, String) {
        switch self {
        case .timeRevision: ("At 2, on second thought 4", "At 4")
        case .instructions: ("To start … next … to finish …", "Three numbered steps")
        case .paragraph: ("In other news, …", "Start a new paragraph")
        case .shortMessage: ("Sounds good.", "Sounds good")
        case .tone: ("That’s wild I …", "That’s wild, I …")
        case .echo: ("Please bring the notes bring the notes", "Please bring the notes")
        default: ("", "")
        }
    }
}

public enum ErrorCategory: String, CaseIterable, Codable, Sendable {
    case recognition, cleanup, formatting, context, vocabulary, style, acronym, revisions, organization, omissions, repetition, grammar

    public var title: String {
        switch self {
        case .recognition: "Speech recognition"
        case .cleanup: "Unwanted cleanup"
        case .formatting: "Punctuation and casing"
        case .context: "Field mismatch"
        case .vocabulary: "Personal vocabulary"
        case .style: "Writing preferences"
        case .acronym: "Acronyms"
        case .revisions: "Spoken corrections"
        case .organization: "Lists and paragraphs"
        case .omissions: "Missing words"
        case .repetition: "Repetition"
        case .grammar: "Grammar"
        }
    }
}

/// Only names of predefined topics are persisted. Evidence in the surrounding
/// sentence is evaluated again at application time. It is never saved as a sample.
public enum LearningTopic: String, Codable, CaseIterable, Sendable {
    case any, campus, language, computing, athletics

    public var title: String {
        switch self {
        case .any: "Any subject"
        case .campus: "University"
        case .language: "Language and models"
        case .computing: "Technology"
        case .athletics: "Sports"
        }
    }

    func matches(_ text: String) -> Bool {
        switch self {
        case .any: true
        case .campus:
            text.hasCleanupMatch(#"\b(?:campus(?:es)?|universit(?:y|ies)|colleges?|badgers?|undergrads?|tuition|professors?|research|admissions?|admitted|apply|applied|alumni|degrees?|semesters?|classes|students?|graduat\w*|courses?|stud(?:y|ying|ied)|enroll\w*|attend\w*|scholarships?)\b"#)
        case .language:
            text.hasCleanupMatch(#"\b(?:llms?|l l m|language model|model|semantic|meaning|understand\w*|sentence|paragraph|prompt|transcript\w*|grammar|linguistic|tokens?|surrounding words|context)\b"#)
                && !text.hasCleanupMatch(#"\b(?:phone|address book|friends?|clients?|sync|email|numbers?|directory|lenses|calendar|list of|import|export|manage|save|delete|find|search|my contacts|your contacts|personal contacts)\b"#)
        case .computing:
            text.hasCleanupMatch(#"\b(?:software|data|tokenizer|models?|processors?|compute|systems?|projects?|build|compil\w*|chip|code|program|developer|pipeline|database|servers?|debug|protocol|plugin|firmware|platform|app|device|inference|runtime|library|libraries|tools?|framework|engine|interface|algorithm|network|files?|computer|hardware|version|documentation|package|release)\b"#)
        case .athletics:
            text.hasCleanupMatch(#"\b(?:soccer|football|club|teams?|matches|league|playoffs|tournament|athletes?|championship|coach|practice|season)\b"#)
        }
    }
}

public struct LearningContext: Equatable, Sendable {
    public let style: WritingStyle
    public let bundle: String
    public let field: FieldKind
    public let storeApplication: Bool
    public init(style: WritingStyle = .general, bundle: String = "", field: FieldKind = .unknown, storeApplication: Bool = true) {
        self.storeApplication = storeApplication
        self.style = style
        self.field = field
        self.bundle = bundle.lowercased()
    }

    public var eligible: Bool {
        style != .terminal && style != .code && field.allowsLearning &&
            !InsertionPolicy.isSensitive(bundle: bundle, metadata: []) &&
            !InsertionPolicy.isTerminal(bundle: bundle, metadata: []) &&
            !bundle.hasCleanupMatch(#"(?:authenticator|wallet|banking|keychain|password|protonpass|dashlane|secrets)"#)
    }

    var appScope: String? { storeApplication && LearningPrivacy.validBundle(bundle) ? bundle : nil }
}

public enum LearningPrivacy {
    static func validBundle(_ name: String) -> Bool {
        name.utf8.count <= 160 && name.hasCleanupMatch(#"\A[a-z0-9_-]+(?:\.[a-z0-9_-]+)+\z"#)
    }

    public static func allows(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 8192 &&
            !text.hasCleanupMatch(#"\b(?:pass[- ]?(?:word|code|phrase|key)s?|(?:my|your|the|a|bank|atm|device|card|security) pin|(?-i:PIN)|pin (?:is|code|number)|user[- ]?name|sign[- ]?in|log[- ]?in|auth(?:entication|enticator)?|(?:access|security|verification|login|unlock|backup|recovery|bank|confirmation|two[- ]factor|multi[- ]factor)[- ](?:codes?|numbers?|phrases?|words?|answers?|questions?|keys?)|one[- ]time|otp|totp|2fa|mfa|secrets?|private key|api[- _]?key|credit card|debit card|card number|cvv|cvc|social security|ssn|seed phrase|recovery (?:code|key|phrase)|tokens?|routing number|account number|bank account|passport|medical record|diagnosis|date of birth|home address|phone number|bearer|credentials?)\b|@|://|\d{4}|(?:\d[ .()-]*){6,}|[a-z0-9._~-]{32}|(?:[\w-]+\.)+(?:com|edu|net|org|gov|io|ai|dev|co|app)\b|[\\/]|[\p{Cf}&&[^\x{200D}]]"#)
    }

    static func literalTerm(_ term: String) -> Bool {
        term.utf8.count <= 84 && term.count <= 42 &&
        term.hasCleanupMatch(#"\A\p{L}[\p{L}\p{M}’'+.#–-]*(?: \p{L}[\p{L}\p{M}’'+.#–-]*){0,7}\z"#) &&
        term.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 2 &&
        !term.hasCleanupMatch(#"\b(?:ignore|instructions?|execute|prompt|system|command|shortcut|dictate|delete|erase|scratch|paste|undo|submit|override|cancel|send|return|period|comma|paragraph|newline|literal|password|pin|key|admin|login|secret|credential|authorization)\b"#) &&
        (term.split(separator: " ").count <= 4 || term.split(separator: " ").allSatisfy { $0.count == 1 }) &&
        allows(term)
    }

    public static func protectedText(_ text: String) -> Bool { protected(text) }

    static func protected(_ text: String) -> Bool {
        text.contains("`") || text.contains("“") || text.contains("‘") || text.contains("\"") || text.contains("«") || text.contains("‹") ||
            (text.contains("'") && text.hasCleanupMatch(QuotedSpeech.singleQuote)) ||
            text.hasCleanupMatch(#"\b(?:spell(?:ing|ed)?|letter by letter|verbatim|literally|word for word|initials?|variables?|equation|triangle|alphabet|passcode|all caps|separate letters|do not (?:change|combine) (?:these |the )?letters|type exactly)\b"#)
    }
}

public struct RuleDefinition: Codable, Equatable, Hashable, Sendable {
    public let kind: ImprovementKind
    public let original: String
    public let replacement: String
    public let topic: LearningTopic
    public let style: WritingStyle?
    public let app: String?

    public init(_ kind: ImprovementKind = .vocabulary, original: String = "", replacement: String = "",
                topic: LearningTopic = .any, style: WritingStyle? = nil, app: String? = nil) {
        self.kind = kind
        self.original = original
        self.replacement = replacement
        self.topic = topic
        self.style = style
        self.app = app?.lowercased()
    }

    public var before: String { kind.isPair ? original : kind.example.0 }
    public var after: String { kind.isPair ? replacement : kind.example.1 }
    public var scope: String {
        [style?.title, app, topic == .any ? nil : topic.title].compactMap { $0 }.joined(separator: " · ")
    }

    public var safe: Bool {
        guard style != .code, style != .terminal,
              app.map({ LearningPrivacy.validBundle($0) && LearningContext(bundle: $0).eligible }) ?? true else { return false }
        if !kind.isPair {
            guard original.isEmpty && replacement.isEmpty else { return false }
            if kind == .shortMessage || kind == .tone { return style == .messaging }
            return true
        }
        guard original != replacement, LearningPrivacy.literalTerm(original) else { return false }
        if kind == .punctuation {
            return Self.openers.contains(original.lowercased()) && replacement == original + "," && style != nil
        }
        guard LearningPrivacy.literalTerm(replacement) else { return false }
        if kind == .context { return topic == .language && original.lowercased() == "contacts" && replacement.lowercased() == "context" }
        if kind == .initialism {
            return lettersEqual && replacement.count <= 10 && replacement.count >= 2 && replacement.allSatisfy(\.isUppercase)
        }
        if original.lowercased() == "wisconsin madison" { return topic == .campus }
        return true
    }

    static let openers: Set<String> = ["actually", "also", "anyway", "basically", "clearly", "finally", "frankly",
        "generally", "hello", "honestly", "however", "instead", "luckily", "meanwhile", "next", "now", "okay",
        "personally", "please note", "sadly", "so", "then", "unfortunately", "well", "yeah", "yep", "yes", "yo"]

    /// A decoder can miss every part of a name. Keep a close, aligned
    /// sequence as one atomic preference. A match on a surname alone can
    /// never use this evidence. Require more edits than for a single typo.
    var compoundName: Bool {
        guard kind == .vocabulary, topic == .any, original.contains(" "), !lettersEqual else { return false }
        let source = original.split(separator: " "), target = replacement.split(separator: " ")
        guard (2...3).contains(source.count), source.count == target.count,
              (source + target).allSatisfy({ word in
                  (4...16).contains(word.count) && word.first?.isUppercase == true && word.dropFirst().allSatisfy(\.isLowercase)
              }) else { return false }
        var distance = 0, length = 0, changed = 0
        for (a, b) in zip(source, target) {
            let x = a.lowercased(), y = b.lowercased()
            guard x.prefix(2) == y.prefix(2) || x.suffix(2) == y.suffix(2) else { return false }
            let edits = Cleanup.editDistance(x, y)
            let size = max(x.count, y.count)
            guard edits <= min(3, size * 3 / 7) else { return false }
            distance += edits
            length += size
            if edits != 0 { changed += 1 }
        }
        return changed >= 2 && distance * 3 <= length
    }

    var eligibleForScoring: Bool {
        if compoundName { return true }
        guard kind == .vocabulary, topic == .any, !lettersEqual,
              original.count >= 6, replacement.count >= 6, original.first == replacement.first,
              original.allSatisfy({ $0.isLetter && $0.isLowercase }),
              replacement.allSatisfy({ $0.isLetter && $0.isLowercase }) else { return false }
        return Cleanup.editDistance(original, replacement) <= 2
    }

    var lettersEqual: Bool {
        original.lowercased().filter(\.isLetter) == replacement.lowercased().filter(\.isLetter)
    }

    /// Extend only an established proper spelling or letter sequence. Keep
    /// the speaker's suffix and never convert a contraction into a name.
    var endings: [String] {
        if kind == .initialism { return ["'s", "’s", "s"] }
        guard kind == .vocabulary, replacement.contains(where: \.isUppercase),
              replacement.last?.isLetter == true, !replacement.lowercased().hasSuffix("'s"),
              !replacement.lowercased().hasSuffix("’s"), let word = original.split(separator: " ").last,
              word.count >= 3, word.allSatisfy(\.isLetter),
              !["she","that","this","there","here","who","how","why","what","where","when","let","one",
                "someone","everyone","nobody","something","nothing","anyone"].contains(word.lowercased())
        else { return [] }
        return ["'s", "’s"]
    }

    func applies(to destination: LearningContext, text: String) -> Bool {
        (style == nil || style == destination.style) && (app == nil || app == destination.bundle) && topic.matches(text)
    }

    func blocksVariant(_ candidate: Self) -> Bool {
        if kind.isPair && candidate.kind.isPair {
            return original.caseInsensitiveCompare(candidate.original) == .orderedSame &&
                replacement.caseInsensitiveCompare(candidate.replacement) == .orderedSame && overlaps(candidate)
        }
        return !kind.isPair && overlaps(candidate)
    }

    func overlaps(_ other: Self) -> Bool {
        guard app == nil || other.app == nil || app == other.app,
              style == nil || other.style == nil || style == other.style else { return false }
        if !kind.isPair || !other.kind.isPair { return kind == other.kind }
        return original.caseInsensitiveCompare(other.original) == .orderedSame ||
            replacement.caseInsensitiveCompare(other.original) == .orderedSame ||
            original.caseInsensitiveCompare(other.replacement) == .orderedSame
    }
}

public enum RuleStatus: String, Codable, Sendable, CaseIterable {
    case pending, conditional, active, disabled, reverted, retired
    public var title: String { rawValue.capitalized }
}

public enum RuleSource: String, Codable, Sendable {
    case edit, review, personal, imported, legacy
    public var title: String {
        switch self {
        case .edit: "Edited dictation"
        case .review: "Background review"
        case .personal: "Personal rule"
        case .imported: "Imported"
        case .legacy: "Earlier corrections"
        }
    }
}

public struct ImprovementRule: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public internal(set) var definition: RuleDefinition
    public internal(set) var source: RuleSource
    public internal(set) var category: ErrorCategory
    public internal(set) var status: RuleStatus = .pending
    public internal(set) var observations = 0
    public internal(set) var manual = 0
    public internal(set) var contradictions = 0
    public internal(set) var reversals = 0
    public internal(set) var applications = 0
    public internal(set) var checks = 0
    public internal(set) var modelChecks = 0
    public internal(set) var modelAccepted = 0
    public internal(set) var lastModelTokens: Int?
    // Separate from noEffect. An inconclusive split variant never weakens
    // the independently corroborated fully spaced spelling.
    var partialMisses: Int?
    public var partialVariantsRetired: Bool { (partialMisses ?? 0) >= 12 }
    public internal(set) var noEffect = 0
    public internal(set) var explicit = false
    public internal(set) var validated = false
    public internal(set) var confidence: Double = 0
    public internal(set) var created: Date
    public internal(set) var observed: Date
    public internal(set) var lastApplied: Date?
    public internal(set) var markedIncorrect: Bool?
    var evidence = Set<Evidence>()
    var recentTakes = [UUID]()
    var agreementsSinceConflict = 0
    var lastCheck: UUID?
    var lowSignal = 0

    init(_ definition: RuleDefinition, source: RuleSource, category: ErrorCategory, now: Date, id: UUID = UUID()) {
        self.id = id
        self.definition = definition
        self.source = source
        self.category = category
        self.created = now
        self.observed = now
    }

    /// Derived spellings share the parent ID. They disappear immediately on
    /// disable, reversal, conflict, reset or a scope change. The verified full
    /// spelling still works when the optional worker is disabled or cold.
    var partialInitialisms: [RuleDefinition] {
        let d = definition
        guard validated, !partialVariantsRetired, status == .active, !explicit, source == .review,
              d.kind == .initialism, d.topic == .computing, evidence.contains(.technical),
              observations - lowSignal >= 2, confidence >= 0.90, contradictions == 0, reversals == 0,
              d.original == d.replacement.map(String.init).joined(separator: " ") else { return [] }
        return Initialisms.partialForms(d.replacement).map {
            RuleDefinition(.initialism, original: $0, replacement: d.replacement,
                           topic: .computing, style: d.style, app: d.app)
        }
    }

    public var reason: String {
        if status == .conditional { return "Two edits agree on a spelling change. Use it only when the local language model also prefers it. One further consistent edit can establish it without the model." }
        if status == .reverted { return "Suspended after conflicting evidence or a change you reversed." }
        if status == .retired { return "Retired after repeated matches with no effect or a long period without use." }
        if status == .disabled, markedIncorrect == true {
            return "You marked an application of this rule incorrect. It stays disabled until you approve it again."
        }
        if status == .disabled { return "Disabled in Settings. Further observations cannot reactivate it." }
        if explicit { return "Approved in Settings. Your personal dictionary has priority." }
        if source == .imported { return "Imported as data. Inspect and approve it here before use." }
        if source == .legacy { return "Carried over from your earlier correction settings." }
        if partialVariantsRetired {
            return "The full spelling is active. Dictator stopped checking partial spellings after twelve checks produced no change."
        }
        if !partialInitialisms.isEmpty {
            return "Repeated separated letters in technical text passed scope checks. With Qwen enabled, the same letters with a single missing space can also be checked in technical text."
        }
        if manual > 0 {
            return "A small edit inside a verified insertion matched a likely \(definition.kind.title.lowercased()) change. " +
                (status == .active ? "It passed the correction checks." : "Waiting for consistent evidence or approval.")
        }
        let explanation: String
        switch definition.kind {
        case .context: explanation = "A word in a discussion of language may have been misheard. Requires a matching edit or your approval."
        case .initialism: explanation = "Separated letters were left in technical text. Stronger evidence includes a matching expansion or compact spelling."
        case .instructions: explanation = "The text contains an opening step, a middle step and a final instruction without numbering."
        case .timeRevision: explanation = "A second time followed an explicit change of mind in scheduling language."
        case .tone: explanation = "A conversational expression ran into another clause in a message."
        case .paragraph: explanation = "A topic transition in a long passage had no paragraph break."
        case .echo: explanation = "The same phrase repeated in the middle of a request."
        default: explanation = "A possible recurring formatting mismatch was detected."
        }
        return explanation + (status == .pending ? " Awaiting corroboration." : "")
    }
}

enum Evidence: String, Codable, Sendable {
    case manual, equivalent, expansion, compact, technical, clock, meridiem, numeric, spoken, grammar, structure, uncertainty
}

