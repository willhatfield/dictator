import AppKit
import XCTest
@testable import DictatorCore

final class InsertionTests: XCTestCase {
    @MainActor private func privateBoard() throws -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        board.clearContents()
        guard board.pasteboardItems != nil else {
            board.releaseGlobally()
            throw XCTSkip("The macOS pasteboard service isn't available in this sandbox.")
        }
        return board
    }

    func testSpacingBetweenWordsAndBeforePunctuation() {
        func render(_ text: String, _ left: Character?, _ right: Character?) -> String {
            InsertionPolicy.prepare(text, terminal: false, left: left, right: right)
        }
        XCTAssertEqual(render(" Hello. ", nil, nil), "Hello. ")
        XCTAssertEqual(render("World.", "o", nil), " World. ")
        XCTAssertEqual(render("World.", " ", "."), "World")
        XCTAssertEqual(render("World.", "(", ")"), "World.")
        XCTAssertEqual(render("together", ",", "a"), " together ")
        XCTAssertEqual(render(" Hello. ", "\n", " "), "Hello.")
        XCTAssertEqual(render("x²", nil, "!"), "x²")
        XCTAssertEqual(render("Hello.\n\nNext.", nil, nil), "Hello.\n\nNext. ")
    }

    @MainActor func testConsecutiveDictationsAndSuppressedSpacing() {
        func render(_ text: String, _ left: Character? = nil, _ right: Character? = nil, on: Bool = true) -> String {
            Insertion.prepareForEditor(text, left: left, right: right, sentenceSpacing: on)
        }
        let first = render("Hello.")
        XCTAssertEqual(first + render("How are you?", first.last), "Hello. How are you? ")
        XCTAssertEqual(render("I'm here!", "."," "), " I'm here!")
        XCTAssertEqual(render("He said “yes.”"), "He said “yes.” ")
        XCTAssertEqual(render("Already spaced.", nil, "\n"), "Already spaced.")
        XCTAssertEqual(render("Stop.", "a", "b", on: false), "Stop.")
        XCTAssertEqual(render("https://example.org"), "https://example.org")
        XCTAssertEqual(render("amy@example.org"), "amy@example.org")
        XCTAssertEqual(render("f(x).count"), "f(x).count")
        XCTAssertEqual(render("A value of 1.5."), "A value of 1.5. ")
        XCTAssertEqual(InsertionPolicy.prepare("Hello.", terminal: false, left: nil, right: nil, atEnd: false), "Hello.")
    }

    @MainActor func testSpokenParagraphAtEitherEdgeSurvivesInsertion() {
        func render(_ text: String, left: Character? = nil, right: Character? = nil, spacing: Bool = true) -> String {
            Insertion.prepareForEditor(text, left: left, right: right, sentenceSpacing: spacing)
        }
        XCTAssertEqual(render("\n\nPlease review.", left: "."), "\n\nPlease review. ")
        XCTAssertEqual(render("Please review.\n", right: "a"), "Please review.\n")
        XCTAssertEqual(render("  \nHello.\n\n  ", spacing: false), "\nHello.\n\n")
        XCTAssertEqual(render("\n\namy@example.org"), "\n\namy@example.org")
        XCTAssertEqual(render("Hi Alex,\n\n"), "Hi Alex,\n\n")
        XCTAssertEqual(InsertionPolicy.prepare("\n\nHello.\n", terminal: true, left: nil, right: nil), "Hello.")
    }

    @MainActor func testEndOfProseIncludesSpokenPunctuationWithoutAXContext() {
        for mark in [",", ":", ";", ".", "!", "?", "…"] {
            let sentence = "Hello" + mark
            XCTAssertEqual(Insertion.prepareForEditor(sentence, left: nil, right: nil, sentenceSpacing: true), sentence + " ")
            XCTAssertEqual(Insertion.prepareForEditor(sentence, left: nil, right: " ", sentenceSpacing: true), sentence)
            XCTAssertEqual(Insertion.prepareForEditor(sentence, left: nil, right: nil, sentenceSpacing: false), sentence)
        }
    }

    func testParagraphWithProseOwnsOnlyItsReplacementRange() throws {
        let oldText = "Sentence. "
        let paragraph = "\n\nNew one. "
        let suffix = InsertionPolicy.commandSuffix(paragraph, previous: oldText, automaticSpace: true)
        XCTAssertEqual(suffix, 1)
        XCTAssertEqual(InsertionPolicy.commandSuffix(paragraph, previous: oldText, automaticSpace: false), 0)
        let before = try XCTUnwrap(InsertionBounds(count: oldText.utf16.count,
            selection: NSRange(location: oldText.utf16.count - suffix, length: suffix)))
        let span = InsertionSpan(before: before, length: paragraph.utf16.count)
        let combined = String(oldText.dropLast(suffix)) + paragraph
        let after = try XCTUnwrap(InsertionBounds(count: combined.utf16.count,
            selection: NSRange(location: combined.utf16.count, length: 0)))
        XCTAssertTrue(span.confirmed(by: after))
        XCTAssertEqual((combined as NSString).replacingCharacters(in: span.original, with: ""), "Sentence.")
    }

    func testSpokenLiteralBoundaryRules() {
        func render(_ text: String, _ right: Character? = nil, terminal: Bool = false) -> String {
            InsertionPolicy.prepare(text, terminal: terminal, left: nil, right: right, commandLiteral: true)
        }
        XCTAssertEqual(render(","), ", ")
        XCTAssertEqual(render(".", " "), ".")
        XCTAssertEqual(render("• "), "• ")
        XCTAssertEqual(render("\n\n"), "\n\n")
        XCTAssertEqual(render("\n", terminal: true), "")
        XCTAssertEqual(InsertionPolicy.commandSuffix(",", previous: "Sentence. ", automaticSpace: true), 2)
        XCTAssertEqual(InsertionPolicy.commandSuffix("?", previous: "Sentence.", automaticSpace: false), 1)
        XCTAssertEqual(InsertionPolicy.commandSuffix("\n\n", previous: "Sentence. ", automaticSpace: true), 1)
        XCTAssertEqual(InsertionPolicy.commandSuffix(",", previous: "Sentence. ", automaticSpace: false), 0)
        XCTAssertEqual(InsertionPolicy.commandSuffix(".", previous: "Sentence... ", automaticSpace: true), 2)
        XCTAssertEqual(InsertionPolicy.commandSuffix(",", previous: "Sentence... ", automaticSpace: true), 1)
        XCTAssertEqual(InsertionPolicy.commandSuffix("• ", previous: "Sentence. ", automaticSpace: true), 0)
    }

    func testCodexAndElectronFallback() {
        for id in ["com.openai.codex", "com.openai.chat", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"] {
            XCTAssertTrue(InsertionPolicy.electron(bundle: id))
        }
        XCTAssertFalse(InsertionPolicy.electron(bundle: "com.apple.Notes"))
        XCTAssertTrue(InsertionPolicy.accepts(role: "", electron: true))
        XCTAssertFalse(InsertionPolicy.accepts(role: "", electron: false))
        XCTAssertTrue(InsertionPolicy.accepts(role: "AXWebArea", electron: true))
        XCTAssertFalse(InsertionPolicy.accepts(role: "AXMenuItem", electron: true))
        for role in ["AXButton", "AXLink", "AXImage"] {
            XCTAssertTrue(InsertionPolicy.accepts(role: role, electron: true, initialProbe: true))
            XCTAssertFalse(InsertionPolicy.accepts(role: role, electron: true))
            XCTAssertFalse(InsertionPolicy.accepts(role: role, electron: false, initialProbe: true))
        }
        XCTAssertTrue(InsertionPolicy.isSensitive(bundle: "com.openai.codex", metadata: ["AXSecureTextField"]))
    }

    func testLateElectronFieldReplacesWindowPolicyOnlyOnce() throws {
        let bundle = "com.openai.codex"
        let initial = InsertionPolicy.Editor(bundle: bundle, metadata: [], role: "AXGroup", electron: true)
        XCTAssertTrue(initial.windowOnly)
        XCTAssertFalse(initial.isText)
        XCTAssertTrue(initial.preferPaste)
        XCTAssertNil(try initial.resolving(bundle: bundle, metadata: [], role: "AXWebArea"))
        let field = try XCTUnwrap(initial.resolving(bundle: bundle, metadata: ["Message"], role: "AXTextArea"))
        XCTAssertFalse(field.windowOnly)
        XCTAssertTrue(field.isText)
        XCTAssertTrue(field.spacingAllowed)
        XCTAssertTrue(field.preferPaste)
        XCTAssertFalse(field.email)
        XCTAssertFalse(field.singleLine)
        XCTAssertNil(try field.resolving(bundle: bundle, metadata: ["Subject"], role: "AXTextField"))
        let subject = try XCTUnwrap(initial.resolving(bundle: bundle, metadata: ["Subject"], role: "AXTextField"))
        XCTAssertTrue(subject.singleLine)
        XCTAssertFalse(subject.spacingAllowed)
        XCTAssertTrue(try XCTUnwrap(initial.resolving(bundle: bundle, metadata: ["Message Body"], role: "AXTextArea")).email)
        XCTAssertThrowsError(try initial.resolving(bundle: bundle, metadata: ["AXSecureTextField"], role: "AXTextField")) {
            XCTAssertEqual($0 as? InsertionError, .unsafe)
        }
        XCTAssertThrowsError(try initial.resolving(bundle: bundle, metadata: ["xterm"], role: "AXTextArea")) {
            XCTAssertEqual($0 as? InsertionError, .focus)
        }
    }

    func testMailFieldsAndCodeContext() {
        XCTAssertTrue(InsertionPolicy.isMail(bundle: "com.apple.mail", metadata: ["AXTextArea"]))
        XCTAssertTrue(InsertionPolicy.isMail(bundle: "com.microsoft.Outlook", metadata: ["AXWebArea"]))
        XCTAssertTrue(InsertionPolicy.isMail(bundle: "com.apple.Safari", metadata: ["Message Body"]))
        XCTAssertFalse(InsertionPolicy.isMail(bundle: "com.apple.mail", metadata: ["Subject"]))
        XCTAssertFalse(InsertionPolicy.isMail(bundle: "com.openai.codex", metadata: ["Message"]))
        XCTAssertTrue(InsertionPolicy.isAddressOrCode(metadata: ["emailAddress"]))
        XCTAssertTrue(InsertionPolicy.isAddressOrCode(metadata: ["monaco-editor"]))
    }

    func testShellSafety() {
        XCTAssertTrue(InsertionPolicy.isTerminal(bundle: "com.apple.Terminal", metadata: []))
        XCTAssertTrue(InsertionPolicy.isTerminal(bundle: "com.microsoft.VSCode", metadata: ["Integrated Terminal"]))
        let prepared = InsertionPolicy.prepare("hello\r\nworld\tfoo\u{1B}bar\u{2028}next\r",
                                               terminal: true, left: "z", right: "a")
        XCTAssertEqual(prepared, "hello world foobar next")
    }

    func testSensitiveInputs() {
        for metadata in ["AXSecureTextField", "new-password", "API key", "Enter Passcode", "2fa",
                         "One-time Code", "verification_code", "Enter your security code"] {
            XCTAssertTrue(InsertionPolicy.isSensitive(bundle: "com.apple.Safari", metadata: [metadata]), metadata)
        }
        XCTAssertTrue(InsertionPolicy.isSensitive(bundle: "com.apple.Passwords", metadata: []))
        XCTAssertFalse(InsertionPolicy.isSensitive(bundle: "com.apple.Notes", metadata: ["AXTextArea", "Message"]))
    }

    func testChromiumPlaceholderAndDeferredParagraphNeverAuthorizeDeletion() throws {
        func bounds(_ count: Int, _ start: Int, _ length: Int = 0) throws -> InsertionBounds {
            try XCTUnwrap(InsertionBounds(count: count, selection: NSRange(location: start, length: length)))
        }
        let placeholder = try bounds(1, 0)
        XCTAssertEqual(placeholder.withoutEmptyPlaceholder(electron: true) { "\n" }.count, 0)
        XCTAssertEqual(placeholder.withoutEmptyPlaceholder(electron: true) { "x" }.count, 1)
        XCTAssertEqual(placeholder.withoutEmptyPlaceholder(electron: false) { XCTFail(); return nil }.count, 1)
        XCTAssertEqual(try bounds(1, 0, 1).withoutEmptyPlaceholder(electron: true) { XCTFail(); return nil }.count, 1)
        XCTAssertEqual(try bounds(10, 9).withoutEmptyPlaceholder(electron: true) { XCTFail(); return nil }.count, 10)
        let span = InsertionSpan(before: try bounds(18, 17, 1), length: 2)
        let incomplete = try bounds(19, 18)
        XCTAssertTrue(span.trailingBreak(by: incomplete, inserted: "\n\n"))
        XCTAssertFalse(span.confirmed(by: incomplete))
        XCTAssertFalse(span.selectedExactly(by: incomplete))
        XCTAssertFalse(span.trailingBreak(by: incomplete, inserted: ". "))
        XCTAssertFalse(span.trailingBreak(by: try bounds(19, 19), inserted: "\n\n"))
        XCTAssertFalse(span.trailingBreak(by: try bounds(20, 18), inserted: "\n\n"))
        XCTAssertFalse(span.trailingBreak(by: try bounds(19, 18, 1), inserted: "\n\n"))
    }

    func testRetractionRequiresAnExactNonemptySelectedTake() throws {
        let original = try XCTUnwrap(InsertionBounds(count: 6, selection: NSRange(location: 3, length: 0)))
        let take = InsertionSpan(before: original, length: 10)
        func selected(_ start: Int, _ length: Int, _ total: Int = 16) throws -> Bool {
            let current = try XCTUnwrap(InsertionBounds(count: total, selection: NSRange(location: start, length: length)))
            return take.selectedExactly(by: current)
        }
        XCTAssertTrue(try selected(3, 10))
        XCTAssertFalse(try selected(3, 9))
        XCTAssertFalse(try selected(4, 10))
        XCTAssertFalse(try selected(3, 10, 17))
        XCTAssertFalse(try selected(13, 0))
        XCTAssertFalse(InsertionSpan(before: original, length: 0).selectedExactly(by: original))
    }

    func testDeferredSelectionWaitsOnlyForTheOriginalCaret() throws {
        let cursor = NSRange(location: 18, length: 0)
        let suffix = NSRange(location: 16, length: 2)
        let prior = try XCTUnwrap(InsertionBounds(count: 21, selection: cursor))
        XCTAssertFalse(try prior.checkSelection(suffix, current: prior))
        XCTAssertTrue(try prior.checkSelection(suffix, current: InsertionBounds(count: 21, selection: suffix)))
        XCTAssertThrowsError(try prior.checkSelection(suffix, current: nil))
        XCTAssertThrowsError(try prior.checkSelection(suffix, current: InsertionBounds(count: 20, selection: suffix)))
        XCTAssertThrowsError(try prior.checkSelection(suffix, current: InsertionBounds(count: 21, selection: NSRange(location: 14, length: 0))))
        XCTAssertThrowsError(try prior.checkSelection(suffix, current: InsertionBounds(count: 21, selection: NSRange(location: 16, length: 1))))
    }

    func testMalformedAXRanges() {
        XCTAssertNil(InsertionBounds(count: -1, selection: NSRange(location: 0, length: 0)))
        XCTAssertNil(InsertionBounds(count: 3, selection: NSRange(location: NSNotFound, length: 0)))
        XCTAssertNil(InsertionBounds(count: 3, selection: NSRange(location: 2, length: 2)))
        XCTAssertNil(InsertionBounds(count: 3, selection: NSRange(location: 1, length: Int.max)))
    }

    func testCorrectionLimitsReplacedSelectionAndUTF16() throws {
        let original = try XCTUnwrap(InsertionBounds(count: 16, selection: NSRange(location: 6, length: 4)))
        let span = InsertionSpan(before: original, length: "🕰 hello.".utf16.count)
        XCTAssertEqual(span.original, NSRange(location: 6, length: 9))
        XCTAssertEqual(span.suffix, 6)
        func bounds(_ count: Int, _ caret: Int, _ length: Int = 0) -> InsertionBounds {
            InsertionBounds(count: count, selection: NSRange(location: caret, length: length))!
        }
        XCTAssertTrue(span.confirmed(by: bounds(21, 15)))
        XCTAssertFalse(span.confirmed(by: bounds(22, 15)))
        XCTAssertFalse(span.confirmed(by: bounds(21, 16)))
        XCTAssertEqual(span.editedRange(bounds(23, 14)), NSRange(location: 6, length: 11))
        XCTAssertEqual(span.editedRange(bounds(20, 12)), NSRange(location: 6, length: 8))
        XCTAssertNil(span.editedRange(bounds(22, 16)))  // text appended at end
        XCTAssertNil(span.editedRange(bounds(21, 4)))   // outside before
        XCTAssertNil(span.editedRange(bounds(21, 16)))  // outside after
        XCTAssertNil(span.editedRange(bounds(21, 14, 2)))
        XCTAssertNil(span.editedRange(bounds(12, 6)))   // deleted dictation
        XCTAssertNil(span.editedRange(bounds(110, 7)))  // unrelated large edit
    }

    @MainActor func testClipboardPreservesMultipleItemsAndRichFormats() async throws {
        let board = try privateBoard()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem()
        let second = NSPasteboardItem()
        let binary = Data([3, 0, 255, 14, 4])
        first.setString("first", forType: .string)
        first.setData(Data("{\\rtf1 first}".utf8), forType: .rtf)
        second.setData(binary, forType: .png)
        XCTAssertTrue(board.writeObjects([first, second]))
        let tx = InsertionClipboard(board: board)
        try tx.stage("hello")
        XCTAssertEqual(board.string(forType: .string), "hello")
        XCTAssertTrue(board.types?.contains(InsertionClipboard.transient) == true)
        tx.finish()
        let restored = try XCTUnwrap(board.pasteboardItems)
        XCTAssertEqual(restored.count, 2)
        guard restored.count == 2 else { return }
        XCTAssertEqual(restored[0].string(forType: .string), "first")
        XCTAssertEqual(restored[0].data(forType: .rtf), Data("{\\rtf1 first}".utf8))
        XCTAssertEqual(restored[1].data(forType: .png), binary)
    }

    @MainActor func testClipboardNeverOverwritesNewerCopy() async throws {
        let board = try privateBoard()
        defer { board.releaseGlobally() }
        board.setString("previous", forType: .string)
        let tx = InsertionClipboard(board: board)
        try tx.stage("temporary")
        board.clearContents()
        board.setString("new", forType: .string)
        tx.finish()
        XCTAssertEqual(board.string(forType: .string), "new")
    }

    @MainActor func testEmptyClipboardAndRapidRepeatedUse() async throws {
        let board = try privateBoard()
        defer { board.releaseGlobally() }
        board.clearContents()
        let tx = InsertionClipboard(board: board)
        for _ in 0..<3 {
            try tx.stage("hello")
            XCTAssertThrowsError(try tx.stage("duplicate"))
            tx.finish()
            XCTAssertTrue(board.pasteboardItems?.isEmpty ?? true)
        }
    }

    @MainActor func testProtectedClipboardIsLeftAlone() async throws {
        let board = try privateBoard()
        defer { board.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("protected", forType: .string)
        item.setData(Data(), forType: InsertionClipboard.concealed)
        XCTAssertTrue(board.writeObjects([item]))
        let original = board.changeCount
        let tx = InsertionClipboard(board: board)
        XCTAssertThrowsError(try tx.stage("test"))
        XCTAssertEqual(board.changeCount, original)
    }

    @MainActor func testFocusLossJustBeforeDispatchRestoresClipboard() async throws {
        let board = try privateBoard()
        defer { board.releaseGlobally() }
        board.setString("before", forType: .string)
        let tx = InsertionClipboard(board: board)
        XCTAssertThrowsError(try tx.paste("temporary", pid: getpid()) { throw InsertionError.focus }) {
            XCTAssertEqual($0 as? InsertionError, .focus)
        }
        XCTAssertEqual(board.string(forType: .string), "before")
    }
}
