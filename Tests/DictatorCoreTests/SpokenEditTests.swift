import AppKit
import XCTest
@testable import DictatorCore

final class SpokenEditTests: XCTestCase {
    func testEditingGrammarIsStrict() {
        for (phrase, action) in [
            ("Scratch that!", SpokenCommand.deleteThat),
            ("Scratch. that.", .deleteThat), ("Scratch, that.", .deleteThat),
            ("Delete. That.", .deleteThat), ("Undo, that", .undoThat),
            ("New. paragraph.", .literal("\n\n")), ("Bullet. Point.", .literal("• ")),
            ("New, line!", .literal("\n")), ("Question. Mark.", .literal("?")),
            ("Delete the last sentence.", .deleteLastSentence),
            ("Undo that", .undoThat),
            ("Continue.", .continueText),
            ("Replace Monday with Tuesday.", .replace(find: "Monday", with: "Tuesday")),
            ("Replace the selection with Hello.", .replaceSelection("Hello")),
            ("Change the previous paragraph to We can begin.", .changeParagraph("We can begin.")),
            ("Command replace warm milk with cold coffee", .replace(find: "warm milk", with: "cold coffee"))
        ] { XCTAssertEqual(Cleanup.standaloneCommand(phrase), action, phrase) }
        for speech in ["Can we scratch that?", "Don't scratch that.", "Scratch that itch.", "I said continue.",
                       "Undo that?", "Scratch? That.", "Scratch. That?", "Delete, that file.", "Delete. That is yours.",
                       "Please undo that.", "They want to replace her with someone else.",
                       "Change the previous paragraph to what?", "Replace it with what?", "Replace this with that with me.", "Continue the story.",
                       "“Delete the last sentence.”", "Say new line", "Replace . with 💬."] {
            XCTAssertNil(Cleanup.standaloneCommand(speech), speech)
        }
        XCTAssertEqual(Cleanup.apply("we should go. scratch that. let's stay"), "Let's stay.")
        XCTAssertEqual(Cleanup.apply("Literal comma."), "comma.")
        XCTAssertEqual(Cleanup.apply("Literal text Say new paragraph today."), "Say new paragraph today.")
        XCTAssertEqual(Cleanup.apply("Literal meaning"), "Literal meaning.")
    }

    func testSentenceParagraphAndContinuation() {
        let text = "Dr. Lee is here. We start at 5.30 today. "
        XCTAssertEqual(SpokenEdit.plan(.deleteLastSentence, in: text, selected: false, automaticSpace: true)?.updated,
                       "Dr. Lee is here. ")
        XCTAssertEqual(SpokenEdit.plan(.deleteLastSentence, in: "😊 Great!", selected: false)?.updated, "")
        XCTAssertEqual(SpokenEdit.plan(.changeParagraph("New ending."), in: "Hello.\n\nPrevious ending. ", selected: false)?.updated,
                       "Hello.\n\nNew ending. ")
        XCTAssertEqual(SpokenEdit.plan(.continueText, in: "We should. ", selected: false),
                       SpokenEdit(updated: "We should ", continuing: true))
        XCTAssertNil(SpokenEdit.plan(.continueText, in: "Are you sure?", selected: false))
        XCTAssertNil(SpokenEdit.plan(.continueText, in: "Final.\n\n", selected: false))
        XCTAssertEqual(SpokenEdit.plan(.undoThat, in: "New name", selected: false, undo: "Old name")?.updated, "Old name")
        XCTAssertNil(SpokenEdit.plan(.undoThat, in: "New name", selected: false))
        XCTAssertNil(SpokenEdit.plan(.deleteThat, in: "Their own words", selected: true))
        XCTAssertNil(SpokenEdit.plan(.replaceSelection("Hello"), in: "Text", selected: false))
    }

    func testScratchRemovesTheTakeWhileUndoReversesTheLastCorrection() {
        let old = "Meet Monday. "
        let now = "Meet Tuesday. "
        XCTAssertEqual(SpokenEdit.plan(.undoThat, in: now, selected: false, undo: old, beforeTake: "")?.updated, old)
        XCTAssertEqual(SpokenEdit.plan(.deleteThat, in: now, selected: false, undo: old, beforeTake: "")?.updated, "")
        XCTAssertEqual(SpokenEdit.plan(.deleteThat, in: now, selected: false, undo: old, beforeTake: "Original")?.updated, "Original")
        XCTAssertNil(SpokenEdit.plan(.deleteThat, in: now, selected: false, undo: old, beforeTake: now))
    }

    func testUndoDeletionOnlyReadsAnExactUnexpiredPrecedingTake() throws {
        let now = ContinuousClock.now
        let text = "Keep 🧪. "
        let before = try XCTUnwrap(InsertionBounds(count: 12, selection: NSRange(location: 8, length: 0)))
        let span = InsertionSpan(before: before, length: text.utf16.count)
        let proof = InsertionAnchor(span: span, text: text, created: now)
        let expected = try XCTUnwrap(InsertionBounds(count: 12 + text.utf16.count,
                                                     selection: NSRange(location: 8 + text.utf16.count, length: 0)))
        XCTAssertTrue(proof.matches(expected, now: now.advanced(by: .seconds(59))) { range in
            XCTAssertEqual(range, NSRange(location: 8, length: text.utf16.count))
            return text
        })
        XCTAssertFalse(proof.matches(expected) { _ in "Keep 🚀. " })
        XCTAssertFalse(proof.matches(expected) { _ in nil })
        let refused: (NSRange) -> String? = { _ in XCTFail("Unexpected text read"); return text }
        XCTAssertFalse(proof.matches(expected, now: now.advanced(by: .seconds(60)), read: refused))
        XCTAssertFalse(proof.matches(before, read: refused))
        for (count, location, length) in [(expected.count + 1, span.original.upperBound, 0),
                                         (expected.count, span.original.upperBound - 1, 0),
                                         (expected.count, span.original.upperBound, 1)] {
            let changed = try XCTUnwrap(InsertionBounds(count: count, selection: NSRange(location: location, length: length)))
            XCTAssertFalse(proof.matches(changed, read: refused))
        }
    }

    func testNoBlindOrAmbiguousReplacement() {
        let command = SpokenCommand.replace(find: "cat", with: "dog")
        for text in ["category", "two cats", "cat and cat", "cat_name", "the cat's toy", "my name"] {
            XCTAssertNil(SpokenEdit.plan(command, in: text, selected: false), text)
        }
        XCTAssertEqual(SpokenEdit.plan(command, in: "Cat and mouse. ", selected: false)?.updated, "Dog and mouse. ")
        XCTAssertEqual(SpokenEdit.plan(command, in: "🧪 the cat, not a category", selected: true)?.updated, "🧪 the dog, not a category")
        XCTAssertEqual(SpokenEdit.plan(.replace(find: "cost", with: "$2\\day"), in: "The cost.", selected: true)?.updated,
                       "The $2\\day.")
    }

    func testUndoAndHandsFreeShortcutState() throws {
        var keyboard = KeyGestures()
        let undo = keyboard.config.undo, toggle = keyboard.config.handsFree
        XCTAssertEqual(keyboard.keyDown(undo.code, flags: undo.modifiers, repeating: false, time: 1).actions, [.undo])
        XCTAssertTrue(keyboard.release(undo.code, time: 1.1).consume)
        XCTAssertEqual(keyboard.keyDown(toggle.code, flags: toggle.modifiers, repeating: false, time: 2).actions, [.begin, .lock])
        XCTAssertTrue(keyboard.release(toggle.code, time: 2.1).consume)
        XCTAssertTrue(keyboard.recording)
        XCTAssertTrue(keyboard.keyDown(undo.code, flags: undo.modifiers, repeating: false, time: 3).actions.isEmpty)
        XCTAssertEqual(keyboard.keyDown(toggle.code, flags: toggle.modifiers, repeating: false, time: 4).actions, [.finish])
        XCTAssertFalse(keyboard.recording)
        keyboard.config.undo = toggle
        XCTAssertFalse(keyboard.config.isValid)
        let legacy = Data(#"{"hold":"controlOptionSpace","fnEnabled":true,"cancel":"escape","reinsert":"optionShiftV"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(HotkeyConfig.self, from: legacy).undo, undo)
    }

    @MainActor func testTemporaryClipboardRecoveryIsPolite() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let transaction = InsertionClipboard(board: board)
        board.clearContents()
        guard board.setString("before", forType: .string) else { throw XCTSkip("No test pasteboard") }
        try transaction.offer("speech", duration: .milliseconds(20)) {}
        XCTAssertEqual(board.string(forType: .string), "speech")
        try await Task.sleep(for: .milliseconds(75))
        XCTAssertEqual(board.string(forType: .string), "before")
        try transaction.offer("speech") {}
        transaction.withdrawOffer()
        XCTAssertEqual(board.string(forType: .string), "before")
        try transaction.offer("speech") {}
        board.clearContents()
        board.setString("more recent", forType: .string)
        transaction.finish()
        XCTAssertEqual(board.string(forType: .string), "more recent")
        XCTAssertThrowsError(try transaction.offer("never copied") { throw InsertionError.focus })
        XCTAssertEqual(board.string(forType: .string), "more recent")
    }
}
