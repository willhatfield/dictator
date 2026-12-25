import Foundation
import DictatorCore
import XCTest
@testable import Dictator

final class PipelineTests: XCTestCase {
    // Feed a committed live-recognition prefix through the exact command and
    // insertion routing boundary without launching a worker or opening a mic.
    private func action(_ input: String, preferences: Preferences = Preferences(), email: Bool = false) async throws -> Recognition.Action {
        let engine = SpeechEngine(executable: URL(fileURLWithPath: "/nonexistent/DictatorASR"))
        let take = Take(pcm: [], prefix: input, activation: 0, seconds: 1, previewMS: 20)
        let result = try await engine.recognize(take, id: UUID(), settings: preferences, email: email)
        XCTAssertEqual(result.inferenceMS, 20)
        return result.action
    }

    func testLegacyPreferencesKeepVocabularyAndSettings() throws {
        var old = Preferences()
        old.paused = true
        old.learn = false
        old.dictionary = [VocabularyEntry(phrase: "ECNL", aliases: ["e c n l"])]
        let data = try JSONEncoder().encode(old)
        let upgraded = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertTrue(upgraded.paused)
        XCTAssertFalse(upgraded.learn)
        XCTAssertTrue(upgraded.spaces)
        XCTAssertEqual(old.dictionary, upgraded.dictionary)
    }

    func testStandaloneEditCannotBeTriggeredByConversation() async throws {
        guard case .command(.deleteThat) = try await action("Delete that.") else { return XCTFail() }
        guard case .text(let sentence) = try await action("Don't delete that.") else { return XCTFail() }
        XCTAssertEqual(sentence, "Don't delete that.")
        var settings = Preferences()
        settings.spokenCommands = false
        guard case .text(let literal) = try await action("Delete that.", preferences: settings) else { return XCTFail() }
        XCTAssertEqual(literal, "Delete that.")
    }

    func testPromptEditPrefixToleratesRecognizerPunctuation() async throws {
        let prefs = Preferences()
        let prompt = prefs.options(bundle: "com.openai.codex")
        for prefix in ["Command ", "Command, ", "Dictation command: "] {
            let result = try await Recognition.process(prefix + "replace Monday with Tuesday.", settings: prefs, policy: prompt)
            guard case .command(.replace(find: "Monday", with: "Tuesday")) = result.action else { return XCTFail(prefix) }
        }
        let request = try await Recognition.process("Replace Monday with Tuesday.", settings: prefs, policy: prompt)
        guard case .text("Replace Monday with Tuesday.") = request.action else { return XCTFail() }
    }

    func testInlineDeletionDoesNotDeleteAnotherTake() async throws {
        guard case .text(let text) = try await action("This is wrong. Delete that.") else { return XCTFail() }
        XCTAssertTrue(text.isEmpty)
    }

    func testEmailContextFlowsIntoFormatting() async throws {
        let greeting = "Hi Alex, can you make it today?"
        guard case .text(let mail) = try await action(greeting, email: true) else { return XCTFail() }
        XCTAssertEqual(mail, "Hi Alex,\n\nCan you make it today?")
        var settings = Preferences()
        settings.formatEmail = false
        guard case .text(let plain) = try await action(greeting, preferences: settings, email: true) else { return XCTFail() }
        XCTAssertEqual(plain, greeting)
    }

    func testFormattingCommandsAreLiteralAndRespectPlainMode() async throws {
        guard case .command(.literal("\n\n")) = try await action("New paragraph.") else { return XCTFail() }
        guard case .command(.literal(",")) = try await action("Comma.") else { return XCTFail() }
        var settings = Preferences()
        settings.output = .plain
        guard case .command(.literal("- ")) = try await action("Bullet point.", preferences: settings) else { return XCTFail() }
        settings.output = .programming
        XCTAssertFalse(settings.spaces)
    }
}
