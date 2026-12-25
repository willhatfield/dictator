import Foundation
import DictatorCore

enum RecoveryMode: String, Codable, CaseIterable {
    case off, interrupted, latest
    var title: String {
        switch self {
        case .off: "Off"
        case .interrupted: "Interrupted recordings"
        case .latest: "Most recent recording"
        }
    }
}

enum FeedbackSound: String, Codable, CaseIterable {
    case off = "Off", pop = "Pop", tink = "Tink", glass = "Glass", basso = "Basso", ping = "Ping", funk = "Funk"
}

struct RecordingPreferences: Codable, Equatable {
    var sensitivity: InputSensitivity = .standard
    var livePreview = false
    private var noiseFilter: Bool?
    var filterNoise: Bool {
        get { noiseFilter ?? true }
        set { noiseFilter = newValue }
    }
    var fallbackInput = false
    var lowerVolume = false
    var start: FeedbackSound = .off
    var stop: FeedbackSound = .off
    var cancel: FeedbackSound = .off
    var recovery: RecoveryMode = .interrupted
}

struct Preferences: Codable {
    var typingSpeed = 60
    var output = OutputMode.automatic
    var device = ""
    var model = DictatorCore.Encoder.int8
    var accelerator = Accelerator.ane
    var learn = true
    var improvementConfiguration: ImprovementSettings?
    var improvement: ImprovementSettings {
        // Respect an existing opt-out when migrating from older versions.
        get { improvementConfiguration ?? ImprovementSettings(background: learn) }
        set { improvementConfiguration = newValue }
    }
    var keys = HotkeyConfig()
    var dictionary = VocabularyEntry.defaults
    var learned: [LearnedCorrection] = []
    // Missing keys in existing preferences default to enabled.
    var shortcuts: [VoiceShortcut]?
    var voiceShortcuts: [VoiceShortcut] {
        get { shortcuts ?? [] }
        set { shortcuts = newValue }
    }
    var writingConfiguration: WritingPreferences?
    var writing: WritingPreferences {
        get { writingConfiguration ?? WritingPreferences() }
        set { writingConfiguration = newValue }
    }
    func options(bundle: String = "", email: Bool = false, terminal: Bool = false, singleLine: Bool = false,
                 field: FieldKind = .unknown) -> WritingOptions {
        var policy = writing.resolve(bundle: bundle, email: email, terminal: terminal, singleLine: singleLine, field: field,
                        output: output, commands: spokenCommands ?? true, formatEmail: formatEmail ?? true,
                        spaces: sentenceSpacing ?? true)
        policy.instructionTerms += VoiceShortcut.replacements(voiceShortcuts)
        return policy
    }
    var spokenCommands: Bool?
    var recordingConfiguration: RecordingPreferences?
    var capture: RecordingPreferences {
        get { recordingConfiguration ?? RecordingPreferences() }
        set { recordingConfiguration = newValue }
    }
    var historyRetention: HistoryRetention?
    var retention: HistoryRetention { historyRetention ?? .month }
    var keepRawText: Bool?
    var markUncertain: Bool?
    var collectApplicationUsage: Bool?
    var retainsRaw: Bool { (keepRawText ?? false) && retention != .off }
    var tracksApplications: Bool { collectApplicationUsage ?? true }
    var copyIfUnavailable: Bool?
    var formatEmail: Bool?
    var sentenceSpacing: Bool?
    var spaces: Bool { (sentenceSpacing ?? true) && output != .programming }
    var login = true
    var paused = false
    static let file = supportFolder.appendingPathComponent("Preferences.json")
}
