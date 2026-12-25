import XCTest
@testable import DictatorCore

final class FieldContextTests: XCTestCase {
    func testMatchingTermsAreRelevantAndBounded() throws {
        let context = try XCTUnwrap(FieldContext(before: "Review with Madeline in ProjectNotes.swift. We use ABCD in our module. ",
                                                  after: "Check userSessionID and hello_world during development."))
        let terms = context.matchingTerms(in: "ask Madaline to review project notes dot swift and user session ID")
        XCTAssertEqual(Set(terms.map(\.phrase)), ["Madeline", "ProjectNotes.swift", "userSessionID"])
        let matcher = VocabularyMatcher(terms, [])
        XCTAssertEqual(matcher.applying(to: "ask Madaline to review project notes dot swift and user session ID"),
                       "ask Madeline to review ProjectNotes.swift and userSessionID")
        XCTAssertTrue(context.matchingTerms(in: "Just another sentence.").isEmpty)
        XCTAssertNil(FieldContext(before: String(repeating: "a ", count: 195), after: ""))
        XCTAssertNil(FieldContext(before: "hello", after: "", selection: String(repeating: "j", count: 300)))
    }

    func testRejectSensitiveContextAndAmbiguousTerms() throws {
        for unsafe in ["my password here", "apiKey =", "OTP 0102", "Bearer token", "4111 0000 0000 0000"] {
            XCTAssertNil(FieldContext(before: unsafe, after: ""))
        }
        let context = try XCTUnwrap(FieldContext(before: "I met Madeline and Madaline before lunch. The card uses makeJSON and makeJson.", after: ""))
        XCTAssertTrue(context.matchingTerms(in: "ask Madiline to make json").isEmpty)
    }

    func testContinuationAndReplacementFormatting() throws {
        let middle = try XCTUnwrap(FieldContext(before: "I would like ", after: " as soon as possible."))
        XCTAssertEqual(middle.adjust("The report.", raw: "The report."), "the report")
        XCTAssertEqual(middle.adjust("Someone here.", raw: "someone here"), "someone here")
        XCTAssertEqual(middle.adjust("May.", raw: "May."), "May")
        XCTAssertEqual(middle.adjust("OpenAI.", raw: "OpenAI."), "OpenAI")
        XCTAssertEqual(middle.adjust("The report.", raw: "the report period"), "the report.")
        let selection = try XCTUnwrap(FieldContext(before: "Fill in ", after: "", selection: "this"))
        XCTAssertEqual(selection.adjust("The blank.", raw: "The blank."), "the blank")
        let newSentence = try XCTUnwrap(FieldContext(before: "She finished. ", after: ""))
        XCTAssertEqual(newSentence.adjust("The report.", raw: "The report"), "The report.")
    }
}
