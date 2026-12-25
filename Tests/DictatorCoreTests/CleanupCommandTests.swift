import XCTest
@testable import DictatorCore

final class CleanupCommandTests: XCTestCase {
    func testSpokenBreaksAtEdgesSurviveCleanup() async {
        let cases = [
            ("new paragraph I have a question", "\n\nI have a question."),
            ("please review new paragraph", "Please review.\n\n"),
            ("new line", "\n"),
            ("New paragraph. I have a question. New line.", "\n\nI have a question.\n"),
            ("line break hello paragraph break", "\nHello.\n\n"),
            ("please review comma new line", "Please review,\n"),
            ("new paragraph new line", "\n\n\n")
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(Cleanup.apply(raw), expected, raw)
            let timed = await Cleanup.applyTimed(raw)
            XCTAssertEqual(timed, expected, raw)
        }
        XCTAssertEqual(Cleanup.apply("new line x equals three new line", mode: .programming), "\nx = 3\n")
        XCTAssertEqual(Cleanup.apply("please review new paragraph", commands: false), "Please review new paragraph.")
        XCTAssertEqual(Cleanup.apply("I wrote a new paragraph"), "I wrote a new paragraph.")
    }

    func testEmailGreetingLeavesCursorOnBodyLine() async {
        for raw in ["Hi Alex,", "Hi Alex.", "hi alex comma", "Hi Alex, new paragraph"] {
            XCTAssertEqual(Cleanup.apply(raw, emailContext: true), "Hi Alex,\n\n", raw)
            let timed = await Cleanup.applyTimed(raw, emailContext: true)
            XCTAssertEqual(timed, "Hi Alex,\n\n", raw)
        }
        XCTAssertEqual(Cleanup.apply("Hi Alex, new line", emailContext: true), "Hi Alex,\n")
        XCTAssertEqual(Cleanup.apply("Hi Alex comma"), "Hi Alex,")
        XCTAssertEqual(Cleanup.apply("Hi Alex comma", emailContext: true, formatEmail: false), "Hi Alex,")
    }

    func testIsolatedCommandsAreStrict() {
        for (raw, mark) in [
            ("Comma.", ","), ("new paragraph!", "\n\n"), ("New   line", "\n"),
            ("Bullet point.", "• "), ("Question mark?", "?"), ("Exclamation point.", "!"),
            ("Full stop", "."), ("Period", "."), ("Semi colon.", ";"), ("colon", ":"),
            ("Line break.", "\n"), ("Open quote", "“"), ("close quote", "”")
        ] {
            XCTAssertEqual(Cleanup.standaloneCommand(raw), .literal(mark))
            XCTAssertEqual(Cleanup.apply(raw), mark)
        }
        for phrase in ["delete that", "Delete that.", "  DELETE  that!"] {
            XCTAssertEqual(Cleanup.standaloneCommand(phrase), .deleteThat)
        }
        for phrase in ["delete that?", "delete that file", "don't delete that", "“delete that”",
                       "please delete that.", "send email", "delete everything", "I said comma", "Use a comma."] {
            XCTAssertNil(Cleanup.standaloneCommand(phrase))
        }
        XCTAssertEqual(Cleanup.apply("comma", commands: false), "Comma.")
        XCTAssertEqual(Cleanup.apply("first line new paragraph next line", commands: false),
                       "First line new paragraph next line.")
        XCTAssertEqual(Cleanup.apply("Bullet point.", mode: .plain), "- ")
    }

    func testSpokenMarksAndInferredPunctuation() {
        let cases = [
            ("hello comma how are you question mark", "Hello, how are you?"),
            ("Hello, comma, are you there? Question mark.", "Hello, are you there?"),
            ("Hello, comma, world, exclamation mark.", "Hello, world!"),
            ("hi there period this is a test period", "Hi there. This is a test."),
            ("see you there full stop", "See you there."),
            ("How are you period.", "How are you."),
            ("We can study, new paragraph, if you want.", "We can study.\n\nIf you want."),
            ("these are my notes colon new paragraph bullet point milk bullet point eggs", "These are my notes:\n\n• Milk.\n• Eggs."),
            ("I finished the report. New paragraph. Please check it.", "I finished the report.\n\nPlease check it."),
            ("See you new line Will", "See you.\nWill."),
            ("check the graph semicolon read the notes", "Check the graph; read the notes."),
            ("hello comma", "Hello,"),
            ("say open quote thanks close quote", "Say “thanks”")
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(Cleanup.apply(raw), expected, raw)
        }
    }

    func testMentionsAndOrdinaryLanguage() {
        for raw in [
            "Please delete that file.", "Don't delete that.", "I wrote a new paragraph.",
            "Is a comma necessary?", "We need a period of rest.", "Our trial period ends tomorrow.",
            "Insert a comma after that phrase.", "We need a new line of products.", "It's a bullet train.",
            "The Oxford comma is optional.", "What's a question mark?", "There's a new paragraph in the article."
        ] { XCTAssertEqual(Cleanup.apply(raw), raw, raw) }
    }

    func testInlineRetractionOnlyDiscardsCompletedSentences() async {
        XCTAssertEqual(Cleanup.apply("Keep this. Wrong sentence. Delete that. And this."), "Keep this. And this.")
        XCTAssertEqual(Cleanup.apply("Keep this. Wrong sentence. Delete that."), "Keep this.")
        XCTAssertEqual(Cleanup.apply("Wrong sentence. Delete that. Corrected sentence."), "Corrected sentence.")
        XCTAssertEqual(Cleanup.apply("Keep this. Delete that file."), "Keep this. Delete that file.")
        XCTAssertEqual(Cleanup.apply("Keep this. Delete that?"), "Keep this. Delete that?")
        XCTAssertEqual(Cleanup.apply("Keep this. Delete that.", commands: false), "Keep this. Delete that.")
        let erased = await Cleanup.applyTimed("Discard me. Delete that.")
        XCTAssertEqual(erased, "")
    }

    func testEmailLayoutPreservesMessageAndNames() {
        let cases = [
            ("Hi, Professor Lee. I wanted to ask about the project. Thanks, Will.",
             "Hi Professor Lee,\n\nI wanted to ask about the project.\n\nThanks,\nWill"),
            ("dear professor smith I hope you're well thanks will",
             "Dear Professor Smith,\n\nI hope you're well.\n\nThanks,\nWill"),
            ("hi Alex comma new paragraph I attached the report period new paragraph best regards comma Will",
             "Hi Alex,\n\nI attached the report.\n\nBest regards,\nWill"),
            ("Hi team, could you review the new salt number? Best, Sam.",
             "Hi team,\n\nCould you review the Nusselt number?\n\nBest,\nSam"),
            ("Hey Maya, I'll be there at nine. Thanks, Will Hartwell.",
             "Hey Maya,\n\nI'll be there at nine.\n\nThanks,\nWill Hartwell"),
            ("Dear Dr. Müller, I hope your week is going well. Thank you for your time. Sincerely, André.",
             "Dear Dr. Müller,\n\nI hope your week is going well. Thank you for your time.\n\nSincerely,\nAndré"),
            ("Hi everyone, I hope you're well. Thanks in advance, Will.",
             "Hi everyone,\n\nI hope you're well.\n\nThanks in advance,\nWill"),
            ("Hi Jordan, I'm reaching out to check in.",
             "Hi Jordan,\n\nI'm reaching out to check in.")
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(Cleanup.apply(raw), expected, raw)
        }
    }

    func testEmailHintsAndOptOut() async {
        let casual = "Hi Alex, can you make it today?"
        XCTAssertEqual(Cleanup.apply(casual), casual)
        XCTAssertEqual(Cleanup.apply(casual, emailContext: true), "Hi Alex,\n\nCan you make it today?")
        XCTAssertEqual(Cleanup.apply("Hi Alex, can you make it today?", emailContext: true, formatEmail: false), casual)
        XCTAssertEqual(Cleanup.apply("Hi Alex, I wanted to ask about the assignment.", formatEmail: false),
                       "Hi Alex, I wanted to ask about the assignment.")
        XCTAssertEqual(Cleanup.apply("I've reviewed your report. Thanks, Will.", emailContext: true),
                       "I've reviewed your report.\n\nThanks,\nWill")
        let output = await Cleanup.applyTimed(casual, emailContext: true)
        XCTAssertEqual(output, "Hi Alex,\n\nCan you make it today?")
        XCTAssertEqual(Cleanup.apply("Thanks for your time.", emailContext: true), "Thanks for your time.")
        XCTAssertEqual(Cleanup.apply("I hope you have the best summer.", emailContext: true), "I hope you have the best summer.")
        XCTAssertEqual(Cleanup.apply("Hey, how are you?", emailContext: true), "Hey, how are you?")
    }
}
