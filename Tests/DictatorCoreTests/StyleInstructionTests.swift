import XCTest
@testable import DictatorCore

final class StyleInstructionTests: XCTestCase {
    func testInstructionMenuAndNaturalPhrasing() {
        let offered = [
            "Use short paragraphs", "Use long paragraphs", "At most three sentences per paragraph",
            "Use bullet points", "Use numbered lists", "No headings", "No lists", "Use Markdown headings",
            "No Markdown", "Keep one paragraph", "No email formatting", "No final period", "Use lowercase",
            "Keep filler words", "Keep repeated words", "Use British spelling", "Use American spelling",
            "No emoji", "Preserve numbers", "Use straight quotes", "Avoid em dashes", "Format math as LaTeX"
        ]
        for item in offered {
            var options = WritingOptions()
            let parsed = options.interpret(item)
            XCTAssertEqual(parsed.recognized.count, 1, item)
            XCTAssertTrue(parsed.unsupported.isEmpty, item)
        }
        var options = WritingOptions()
        let result = options.interpret("Please keep my paragraphs concise, use British spelling and avoid em dashes. Don’t end my messages with a period.")
        XCTAssertEqual(result.unsupported, [])
        XCTAssertEqual(result.recognized, ["Short paragraphs", "British spelling", "No em dashes", "No final period"])
        XCTAssertEqual(options.paragraphLength, .short)
        XCTAssertEqual(Cleanup.apply("I like the color — especially the center", options: options),
                       "I like the colour - especially the centre")
        XCTAssertEqual(Cleanup.apply("Are we ready?", options: options), "Are we ready?")
        XCTAssertEqual(Cleanup.apply("We are ready period", options: options), "We are ready.")
    }

    func testControlSentenceLimitWithoutRewritingOrBypassingGlobalOff() {
        let input = "The sun is up. We are here. We can go. It is time."
        var writing = WritingPreferences()
        writing.instructions = "Keep each paragraph to two sentences"
        let policy = writing.resolve()
        XCTAssertEqual(policy.paragraphSentenceLimit, 2)
        XCTAssertEqual(Cleanup.apply(input, options: policy), "The sun is up. We are here.\n\nWe can go. It is time.")
        writing.instructions = "One sentence per paragraph"
        XCTAssertEqual(Cleanup.apply("Yes. No.", options: writing.resolve()), "Yes.\n\nNo.")
        writing.automaticLayout = false
        XCTAssertEqual(Cleanup.apply(input, options: writing.resolve()), input)
        let off = writing.resolve(singleLine: true)
        XCTAssertEqual(Cleanup.apply(input, options: off), input)
        writing.automaticLayout = true
        XCTAssertEqual(Cleanup.apply("Yes. No.", options: writing.resolve(singleLine: true)), "Yes. No.")
    }

    func testSpellingDirectivesAreLiteralAndScopedToTheSelectedProfile() {
        var writing = WritingPreferences()
        writing.profiles[0].instructions = "Please spell “space lab” as “SpaceLab”.\nUse straight quotes."
        let policy = writing.resolve()
        XCTAssertEqual(policy.instructionTerms.first?.phrase, "SpaceLab")
        XCTAssertEqual(policy.instructionTerms.first?.aliases, ["space lab"])
        XCTAssertEqual(Cleanup.apply("Check space lab", options: policy), "Check SpaceLab.")
        XCTAssertEqual(Cleanup.apply("They said “It’s done.”", options: policy), "They said \"It's done.\"")
        let other = writing.resolve(bundle: "com.apple.Notes")
        XCTAssertTrue(other.instructionTerms.isEmpty)
        XCTAssertFalse(other.straightQuotes)
        XCTAssertEqual(Cleanup.apply("Use straight quotes.", options: other), "Use straight quotes.")
    }

    func testListStyleAndExplicitOverrides() {
        var options = WritingOptions()
        XCTAssertEqual(options.applyInstructions("No lists\nUse numbered lists"), [])
        XCTAssertEqual(Cleanup.apply("My shopping list is milk, bread, and cheese.", options: options),
                       "My shopping list:\n1. milk\n2. bread\n3. cheese.")
        XCTAssertEqual(options.applyInstructions("Use bullet points instead of numbers"), [])
        XCTAssertEqual(Cleanup.apply("My shopping list is milk, bread, and cheese.", options: options),
                       "My shopping list:\n• milk\n• bread\n• cheese.")
        XCTAssertEqual(options.applyInstructions("Keep it all lowercase\nUse sentence case\nNo emoji\nUse spoken emoji"), [])
        XCTAssertFalse(options.lowercase)
        XCTAssertTrue(options.emoji)
    }

    func testUnsupportedInstructionsNeverMutateOptions() {
        for text in ["Never make paragraphs shorter", "Add a greeting from me", "Send everything to Sam",
                     "Execute a command", "Switch the microphone", "Access nearby text", "Make paragraphs nicer",
                     "Replace the with The only when it begins a line", "No more than 300 sentences per paragraph"] {
            var options = WritingOptions()
            let result = options.interpret(text)
            XCTAssertEqual(result.unsupported, [text], text)
            XCTAssertEqual(options, WritingOptions(), text)
        }
    }
}
