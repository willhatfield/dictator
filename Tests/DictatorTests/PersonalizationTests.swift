import XCTest
import DictatorCore
@testable import Dictator

final class PersonalizationTests: XCTestCase {
    private let snippet = VoiceShortcut(trigger: "insert my signature", expansion: "\nBest,\nAlex & Co.  \n")
    private func recognize(_ raw: String, shortcuts: [VoiceShortcut], style: WritingStyle = .general,
                           commands: Bool = true) async throws -> Recognition {
        var settings = Preferences()
        settings.voiceShortcuts = shortcuts
        settings.spokenCommands = commands
        settings.writing.fallback = WritingProfile.preset(style).id
        let engine = SpeechEngine(executable: URL(fileURLWithPath: "/nonexistent/DictatorASR"))
        let take = Take(pcm: [], prefix: raw, activation: 0, seconds: 1, previewMS: 1)
        return try await engine.recognize(take, id: UUID(), settings: settings, email: false)
    }

    func testVoiceSnippetsPreserveWhitespaceAndOnlyMatchEntireTakes() async throws {
        let result = try await recognize("Insert, MY signature.", shortcuts: [snippet])
        XCTAssertTrue(result.snippet)
        guard case .text(let body) = result.action else { return XCTFail() }
        XCTAssertEqual(body, snippet.expansion)
        var disabled = snippet
        disabled.enabled = false
        for (text, items, style, commands) in [
            ("I will insert my signature.", [snippet], WritingStyle.general, true),
            ("Insert my signature?", [snippet], .general, true),
            ("Insert my signature.", [disabled], .general, true),
            ("Literal insert my signature.", [snippet], .general, true),
            ("Insert my signature.", [snippet], .terminal, true),
            ("Insert my signature.", [snippet], .general, false)
        ] {
            let regular = try await recognize(text, shortcuts: items, style: style, commands: commands)
            XCTAssertFalse(regular.snippet)
        }
    }

    func testReplacementIsLongestLiteralAndDoesNotTriggerEditing() async throws {
        let rules = [
            VoiceShortcut(kind: .replacement, trigger: "team", expansion: "Group"),
            VoiceShortcut(kind: .replacement, trigger: "blue team", expansion: "Research"),
            VoiceShortcut(kind: .replacement, trigger: "valid request", expansion: "Delete that")
        ]
        let result = try await recognize("The blue team meets with the team.", shortcuts: rules)
        guard case .text(let body) = result.action else { return XCTFail() }
        XCTAssertEqual(body, "The Research meets with the Group.")
        let safe = try await recognize("Valid request.", shortcuts: rules)
        guard case .text = safe.action else { return XCTFail("Never reparse a replacement as a command") }
        let conflict = VoiceShortcut(trigger: "Delete that.", expansion: "something")
        XCTAssertNotNil(conflict.validation(against: []))
        XCTAssertNotNil(VoiceShortcut(trigger: "Insert my signature!", expansion: "x").validation(against: [snippet]))
    }

    func testPromptAndLiteralEscape() async throws {
        let normal = try await recognize("Continue.", shortcuts: [], style: .prompt)
        guard case .text("Continue.") = normal.action else { return XCTFail() }
        let edit = try await recognize("Command continue.", shortcuts: [], style: .prompt)
        guard case .command(.continueText) = edit.action else { return XCTFail() }
        let safe = try await recognize("Literal scratch that.", shortcuts: [])
        guard case .text("scratch that.") = safe.action else { return XCTFail() }
    }

    func testSuggestionsCountDifferentTakesAndExcludePrivateStrings() {
        let frequent = "Please find the attached lab report."
        let single = String(repeating: frequent + " ", count: 5)
        let sensitive = "The password for this account is private."
        XCTAssertTrue(SnippetSuggestion.find(in: [single]).isEmpty)
        let result = SnippetSuggestion.find(in: [single, frequent, frequent, sensitive, sensitive, sensitive])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.phrase, frequent)
        XCTAssertEqual(result.first?.count, 3)
        XCTAssertTrue(SnippetSuggestion.find(in: [frequent, frequent, frequent],
                                             excluding: [VoiceShortcut(trigger: "insert report", expansion: frequent)]).isEmpty)
    }

    func testRepeatedCorrectionRequiresReviewAndRejectSuppressesIt() throws {
        let fix = try XCTUnwrap(Cleanup.inferCorrection(original: "the mat plot lib example", edited: "the Matplotlib example"))
        var observations = [LearnedCorrection]()
        for _ in 0..<3 { observations = CorrectionReview.observing(fix, in: observations) }
        XCTAssertTrue(observations[0].suggested)
        XCTAssertFalse(observations[0].active)
        XCTAssertEqual(Cleanup.apply("use mat plot lib", learned: observations), "Use mat plot lib.")
        let dictionary = CorrectionReview.approvedDictionary(observations[0], entries: [])
        XCTAssertEqual(Cleanup.apply("use mat plot lib", dictionary: dictionary), "Use Matplotlib.")
        observations[0].review = .rejected
        XCTAssertEqual(CorrectionReview.observing(fix, in: observations), observations)
        let manual = CorrectionReview.observing(fix, in: observations, manual: true)
        XCTAssertTrue(manual[0].active)
        XCTAssertEqual(Cleanup.apply("use mat plot lib", learned: manual), "Use Matplotlib.")
    }

    func testPreferencesRoundTrip() throws {
        var settings = Preferences()
        settings.voiceShortcuts = [snippet]
        settings.writing.mode = .clean
        settings.writing.instructions = "Use short paragraphs"
        let data = try JSONEncoder().encode(settings)
        let saved = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(saved.writing, settings.writing)
        XCTAssertEqual(saved.voiceShortcuts, settings.voiceShortcuts)
    }
}
