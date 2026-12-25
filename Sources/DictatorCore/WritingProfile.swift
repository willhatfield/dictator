import Foundation

public enum ProcessingMode: String, Codable, CaseIterable, Sendable {
    case verbatim, clean, intelligent
    public var title: String { rawValue.capitalized }
}

public enum CleanupStrength: String, Codable, CaseIterable, Sendable {
    case gentle, balanced, thorough
    public var title: String { rawValue.capitalized }
}

public enum WritingStyle: String, Codable, CaseIterable, Sendable {
    case general, messaging, email, prompt, code, terminal, document

    public var title: String {
        switch self {
        case .general: "General"
        case .messaging: "Messaging"
        case .email: "Email"
        case .prompt: "AI chat"
        case .code: "Code"
        case .terminal: "Terminal"
        case .document: "Documents"
        }
    }

    public static func detect(bundle: String, email: Bool, terminal: Bool) -> Self? {
        if terminal { return .terminal }
        if email { return .email }
        let id = bundle.lowercased()
        let groups: [(Self, [String])] = [
            (.prompt, ["com.openai.chat", "com.openai.codex", "com.anthropic.claude", "ai.perplexity.mac"]),
            (.messaging, ["com.apple.ichat", "com.apple.messages", "com.tinyspeck.slackmacgap",
                          "com.hnc.discord", "ru.keepcoder.telegram", "org.telegram.desktop", "net.whatsapp.whatsapp",
                          "org.whispersystems.signal-desktop", "com.microsoft.teams", "com.microsoft.teams2"]),
            (.code, ["com.apple.dt.xcode", "com.microsoft.vscode", "com.microsoft.vscodeinsiders",
                     "com.sublimetext.4", "com.sublimetext.3", "com.todesktop.230313mzl4w4u92",
                     "com.panic.nova", "dev.zed.zed", "com.cursor.cursor"]),
            (.document, ["com.apple.iwork.pages", "com.apple.textedit", "com.microsoft.word", "com.apple.notes",
                         "com.apple.freeform", "com.ulyssesapp.mac", "md.obsidian", "notion.id", "net.shinyfrog.bear"])
        ]
        if id.hasPrefix("com.jetbrains.") { return .code }
        return groups.first { $0.1.contains(id) }?.0
    }
}

public enum ParagraphLength: String, Codable, CaseIterable, Sendable {
    case automatic, short, medium, long
    public var title: String { rawValue.capitalized }
}

public struct WritingProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var style: WritingStyle
    public var mode: ProcessingMode?
    public var strength: CleanupStrength?
    public var output: OutputMode?
    public var layout: Bool?
    public var commands: Bool?
    public var spacing: Bool?
    public var email: Bool?
    public var useContext: Bool?
    public var instructions: String
    public var isBuiltIn: Bool { id.hasPrefix("builtin.") }

    public init(id: String = UUID().uuidString, name: String, style: WritingStyle = .general) {
        self.id = id
        self.name = name
        self.style = style
        instructions = ""
    }

    public static func preset(_ style: WritingStyle) -> Self {
        var profile = Self(id: "builtin." + style.rawValue, name: style.title, style: style)
        if style == .terminal {
            profile.mode = .verbatim
            profile.commands = false
            profile.spacing = false
        } else if style == .code {
            profile.mode = .clean
            profile.output = .programming
            profile.spacing = false
        }
        return profile
    }
}

/// New settings live under an optional key in legacy preferences, so decoding
/// a previous version cannot silently lose its microphone or dictionary.
public struct WritingPreferences: Codable, Equatable, Sendable {
    public var mode: ProcessingMode = .intelligent
    public var strength: CleanupStrength = .balanced
    public var automaticLayout = true
    public var useContext = false
    public var automaticProfiles = true
    public var instructions = ""
    public var profiles = WritingStyle.allCases.map(WritingProfile.preset)
    public var assignments = [String: String]()
    public var fallback = WritingProfile.preset(.general).id

    public init() {}

    public mutating func remove(_ id: String) {
        guard profiles.contains(where: { $0.id == id && !$0.isBuiltIn }) else { return }
        profiles.removeAll { $0.id == id }
        assignments = assignments.filter { $0.value != id }
        if fallback == id { fallback = WritingProfile.preset(.general).id }
    }

    public func profile(bundle: String = "", email: Bool = false, terminal: Bool = false, field: FieldKind = .unknown) -> WritingProfile {
        let key = bundle.lowercased()
        if let explicit = assignments[key], let selected = profiles.first(where: { $0.id == explicit }) {
            return selected
        }
        if automaticProfiles, let style = (terminal ? .terminal : field.style) ?? WritingStyle.detect(bundle: bundle, email: email, terminal: terminal) {
            let preset = WritingProfile.preset(style)
            return profiles.first(where: { $0.id == preset.id }) ?? preset
        }
        return profiles.first(where: { $0.id == fallback }) ?? .preset(.general)
    }

    public func resolve(bundle: String = "", email: Bool = false, terminal: Bool = false,
                        singleLine: Bool = false, field: FieldKind = .unknown, output: OutputMode = .automatic,
                        commands: Bool = true, formatEmail: Bool = true, spaces: Bool = true) -> WritingOptions {
        let profile = profile(bundle: bundle, email: email, terminal: terminal, field: field)
        let auto = automaticProfiles && assignments[bundle.lowercased()] == nil
        let singleLine = singleLine || field.restrictsLayout
        var result = WritingOptions()
        result.style = profile.style
        result.mode = profile.mode ?? mode
        result.strength = profile.strength ?? strength
        result.output = profile.output ?? output
        result.commands = commands && (profile.commands ?? true)
        result.emailContext = !singleLine && (profile.style == .email || auto && email && profile.style == .general)
        result.formatEmail = formatEmail && !singleLine && (profile.email ?? (profile.style != .messaging))
        result.autoLayout = automaticLayout && !singleLine && (profile.layout ?? true)
        result.useContext = useContext && (profile.useContext ?? true)
        result.sentenceSpacing = profile.spacing ?? spaces
        result.markdown = profile.style == .prompt
        result.field = field
        if auto && field.restrictsLayout { result.dropFinalPeriod = true }
        result.applyInstructions(instructions)
        result.applyInstructions(profile.instructions)
        // These constraints are independent of user instructions and guesses
        // about the destination app. No profile can bypass a privacy setting.
        if result.mode != .intelligent || result.output == .programming || result.style == .code {
            result.autoLayout = false
            result.formatEmail = false
        }
        if result.output == .programming || field.restrictsLayout { result.sentenceSpacing = false }
        if !field.allowsLearning { result.useContext = false }
        if singleLine { result.autoLayout = false; result.formatEmail = false }
        if result.output == .plain { result.markdown = false }
        if result.mode == .verbatim { result.useContext = false }
        if terminal || profile.style == .terminal {
            result.useContext = false
            result.autoLayout = false
            result.formatEmail = false
            result.sentenceSpacing = false
            result.terminal = true
        }
        // Single-line chat fields still receive sentence spacing. Insertion
        // separately excludes identifiers, address bars and search fields.
        return result
    }
}

/// A value snapshot made once for each take. Never mutates saved preferences.
public struct WritingOptions: Sendable, Equatable {
    public var mode: ProcessingMode = .intelligent
    public var strength: CleanupStrength = .balanced
    public var style: WritingStyle = .general
    public var output: OutputMode = .automatic
    public var commands = true
    public var formatEmail = true
    public var emailContext = false
    public var useContext = false
    public var sentenceSpacing = true
    public var autoLayout = true
    public var field: FieldKind = .unknown
    public var terminal = false
    public var paragraphLength: ParagraphLength = .automatic
    public var headings = true
    public var lists = true
    public var markdown = false
    public var bullets = false
    public var keepFillers = false
    public var dropFinalPeriod = false
    public var keepFinalPeriod = false
    public var lowercase = false
    public var emoji = true
    public var smartQuantities = true
    public var keepRepetitions = false
    public var preserveNumbers = false
    public var britishEnglish: Bool?
    public var paragraphSentenceLimit: Int?
    public var straightQuotes = false
    public var avoidEmDashes = false
    public var numberedLists = false
    public var instructionTerms: [VocabularyEntry] = []

    public init() {}
}
