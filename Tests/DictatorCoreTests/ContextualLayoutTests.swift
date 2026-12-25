import XCTest
@testable import DictatorCore

final class ContextualLayoutTests: XCTestCase {
    private func render(_ text: String, _ style: WritingStyle = .general,
                        instructions: String = "", cues: [SpeechCue] = []) -> String {
        var options = WritingOptions()
        options.style = style
        options.markdown = style == .prompt
        options.applyInstructions(instructions)
        return Cleanup.apply(text, options: options, cues: cues)
    }

    func testTopicTransitionsAndThinkingPauses() {
        let input = "The reactor is still warming up. It should reach the target temperature in an hour. On a separate note, our goalkeeper needs a ride to practice."
        let result = render(input)
        XCTAssertEqual(result, input.replacingOccurrences(of: " On a separate", with: "\n\nOn a separate"))
        let same = "We should measure the temperature at the outlet. This temperature will help us calculate the heat loss."
        let pause = SpeechCue(offset: (same as NSString).range(of: "This").location, length: 4, pauseMS: 5200)
        XCTAssertEqual(render(same, cues: [pause]), same)
        let another = "The park will reopen in about an hour. I need the hiring committee to confirm their decisions by next week."
        let change = SpeechCue(offset: (another as NSString).range(of: "I need").location, length: 1, pauseMS: 2700)
        XCTAssertEqual(render(another), another)
        XCTAssertTrue(render(another, cues: [change]).contains("hour.\n\nI need"))
        let mid = "I am trying to remember where we left the samples in the lab."
        XCTAssertEqual(render(mid, cues: [SpeechCue(offset: 20, length: 8, pauseMS: 9000)]), mid)
    }

    func testMissingStopsNeedAClauseAndEvidence() {
        let raw = "The control valve stayed open for the entire test run we need to reschedule the hiring interviews next week."
        let pause = SpeechCue(offset: (raw as NSString).range(of: "we need").location, length: 2, pauseMS: 2400)
        XCTAssertEqual(render(raw, .document, cues: [pause]), raw.replacingOccurrences(of: "run we", with: "run.\n\nWe"))
        XCTAssertEqual(render(raw, .document), raw)
        for link in ["because", "that", "thinking", "while", "if", "until"] {
            let sentence = "I wanted to review the latest results with you \(link) we need to make sure the analysis is reliable."
            let hesitation = SpeechCue(offset: (sentence as NSString).range(of: "we need").location, length: 2, pauseMS: 5300)
            XCTAssertEqual(render(sentence, .document, cues: [hesitation]), sentence)
        }
    }

    func testLongRunOnPreservesEveryWord() {
        let input = "The current application is working well with the built in microphone and it starts recording almost immediately I also want you to review the settings for people who prefer to type their own notes please make sure the original text is preserved when switching between the editor and the chat window could you check that this works using the default options"
        let result = render(input, .prompt)
        let words: (String) -> [Substring] = { $0.lowercased().split { !$0.isLetter } }
        XCTAssertEqual(words(result), words(input))
        XCTAssertTrue(result.contains("immediately."), result)
        XCTAssertTrue(result.contains("notes."), result)
        XCTAssertTrue(result.contains("\n\n"), result)
        XCTAssertTrue(result.hasSuffix("options?"), result)
        let quote = "He said “" + input + ".”"
        XCTAssertEqual(ClauseBoundaries.split(quote, pauses: PauseIndex()), [quote])
    }

    func testLexicalTopicChangeWithoutTransitionWords() {
        let raw = "Our garden needs more water every day. The garden gets full sun in July. The release branch is ready for review. I tested the release on two devices."
        XCTAssertEqual(render(raw), raw.replacingOccurrences(of: ". The release", with: ".\n\nThe release"))
    }

    func testTopicChangeWithNoSharedNounsOrTransitionWords() throws {
        guard TopicVectors.available else { throw XCTSkip("macOS word vectors are unavailable") }
        let first = "The garden has carrots and vegetables growing in neat rows. Plant potatoes in moist soil with good drainage for the roots."
        let second = "The compiler checks the source code during every build. Software tools help the programmer test scripts and debug errors."
        let result = render(first + " " + second, .document)
        XCTAssertEqual(result, first + "\n\n" + second)
        XCTAssertTrue(TopicVectors.similarities([["bike","car"],["pet","dogs"],["milk","bread"]], budgetMS: 0).allSatisfy { $0 == nil })
    }

    func testHeadingsRequireEvidence() {
        let raw = "Background. Our current build loses the first word. Requirements: preserve the original audio. Subsection two: handle disconnected devices. Acceptance criteria: all tests must pass."
        let value = render(raw, .prompt)
        XCTAssertEqual(value, "## Background\n\nOur current build loses the first word.\n\n## Requirements\n\nPreserve the original audio.\n\n### Subsection two\n\nHandle disconnected devices.\n\n## Acceptance criteria\n\nAll tests must pass.")
        let natural = render(raw, .document)
        XCTAssertFalse(natural.contains("#"))
        XCTAssertTrue(natural.contains("Requirements\n\nPreserve"))
        XCTAssertFalse(render(raw, .prompt, instructions: "No headings").contains("##"))
        let casual = "My plan: go to the gym. Then I will see you at noon."
        XCTAssertEqual(render(casual), casual)
        let regular = "First of all we need to take a second look at the budget. Please do that today."
        XCTAssertEqual(render(regular), regular)
    }

    func testEmailBodyAndShortMessage() {
        let speech = "Hi Dr. Patel, I finished the design last week and attached the plots. The samples are ready. Separately, could we discuss my summer placement? Best wishes, Will."
        let result = render(speech, .email)
        XCTAssertTrue(result.hasPrefix("Hi Dr. Patel,\n\nI finished"), result)
        XCTAssertTrue(result.contains("ready.\n\nSeparately,"), result)
        XCTAssertTrue(result.hasSuffix("\n\nBest wishes,\nWill"), result)
        let casual = "Just landed. By the way, are you free?"
        XCTAssertEqual(render(casual, .messaging), casual)
    }

    func testListsAndFalsePositives() {
        XCTAssertEqual(render("We need three things: pencils, paper, and erasers."),
                       "We need three things:\n• pencils\n• paper\n• erasers.")
        XCTAssertEqual(render("Our priorities are faster capture, reliable input and safe editing.", .prompt),
                       "Our priorities:\n1. faster capture\n2. reliable input\n3. safe editing.")
        XCTAssertEqual(render("Here is the shopping list: milk, eggs, bread.", .prompt),
                       "Here is the shopping list:\n- milk\n- eggs\n- bread.")
        for input in ["Today I bought coffee, a bagel, and a book.", "We need three things: time, patience.",
                      "I paid $1,200, $3,000, and $4,000.", "I can meet at 2:30, 3:45, or 5:10."] {
            XCTAssertEqual(render(input), input)
        }
    }

    func testAnnouncedListsOfSentencesRequireAnExactCountAndParallelStructure() {
        let lab = "The experimental procedure follows four steps. Heat the sample. Measure the temperature. Record the pressure. Repeat the procedure."
        XCTAssertEqual(render(lab, .document),
                       "The experimental procedure follows four steps:\n1. Heat the sample.\n2. Measure the temperature.\n3. Record the pressure.\n4. Repeat the procedure.")
        XCTAssertEqual(render("Here are three steps: Heat the sample. Stir the solution. Let it cool.", .document),
                       "Here are three steps:\n1. Heat the sample.\n2. Stir the solution.\n3. Let it cool.")
        XCTAssertEqual(render("I have three questions. Where is my file? What changed? When did that happen?", .prompt),
                       "I have three questions:\n1. Where is my file?\n2. What changed?\n3. When did that happen?")
        XCTAssertEqual(render("I need three things. Review the code. Run tests. Document the changes. On a separate note, my appointment was moved.", .prompt),
                       "I need three things:\n1. Review the code.\n2. Run tests.\n3. Document the changes.\n\nOn a separate note, my appointment was moved.")
        for plain in ["There are three steps. I walked up slowly. Then it began to rain. We went back home.",
                      "Here are three tasks. Run the tests. Check the results.",
                      "Here are three tasks. Run the tests. Check the results. Save the file. Send the report."] {
            XCTAssertEqual(render(plain, .document), plain)
        }
        XCTAssertFalse(render(lab, .document, instructions: "No lists").contains("\n1."))
    }

    func testOrderedInstructionsNeedBothMarkersAndDirectives() {
        let speech = "First I want you to review all the files and then I want you to make a plan after that go ahead and implement the changes and finally make sure to run all the tests"
        XCTAssertEqual(render(speech, .prompt),
                       "1. I want you to review all the files.\n2. I want you to make a plan.\n3. Go ahead and implement the changes.\n4. Make sure to run all the tests.")
        XCTAssertEqual(render("First, weigh the sample. Then, calculate the mass. Finally, record it."),
                       "1. Weigh the sample.\n2. Calculate the mass.\n3. Record it.")
        XCTAssertEqual(render("First, wash the dishes. Next, dry them. Finally, put them away. On a different note, I'm free on Friday."),
                       "1. Wash the dishes.\n2. Dry them.\n3. Put them away.\n\nOn a different note, I'm free on Friday.")
        for casual in ["First I arrived home then I took a shower and finally I went to bed.",
                       "First check the date and then send it.",
                       "First open the menu then check if this field is set and finally save the file.",
                       "First I need to make some calls and then I can finally take a break."] {
            XCTAssertEqual(render(casual), casual)
        }
        XCTAssertEqual(render("First, check the app. Second, test the shortcuts. Third, review the settings. On a different note, the lab opens tomorrow."),
                       "1. Check the app.\n2. Test the shortcuts.\n3. Review the settings.\n\nOn a different note, the lab opens tomorrow.")
    }

    func testNaturalSectionsAndListsWithoutExplicitPunctuation() {
        let speech = "Background the app is working. Requirements preserve the first word. Test plan check the microphone."
        XCTAssertEqual(render(speech, .prompt), "## Background\n\nThe app is working.\n\n## Requirements\n\nPreserve the first word.\n\n## Test plan\n\nCheck the microphone.")
        XCTAssertEqual(render("The results are in. The requirements have changed.", .prompt),
                       "The results are in. The requirements have changed.")
        XCTAssertEqual(render("I want three things speed reliability and accuracy"),
                       "I want three things:\n• speed\n• reliability\n• accuracy.")
        XCTAssertEqual(render("Here are four items bread milk eggs and cheese", .prompt),
                       "Here are four items:\n- bread\n- milk\n- eggs\n- cheese.")
        XCTAssertEqual(render("I want three things to take into account."),
                       "I want three things to take into account.")
        XCTAssertEqual(render("First, wash the dishes. Second, dry them. Third, put them away. Once that's done, let me know."),
                       "1. Wash the dishes.\n2. Dry them.\n3. Put them away.\n\nOnce that's done, let me know.")
    }

    func testPreservesTechnicalBoundariesQuotesAndBreaks() {
        let raw = "Dr. Lee measured 3.14 kg. See https://example.org/a. Read file.swift and use v2.1.3."
        XCTAssertEqual(SentenceUnits.parts(raw).count, 3)
        XCTAssertEqual(render(raw), raw)
        let quote = "He said, “Wait here. Let's talk about the details when she arrives.” Then we left."
        XCTAssertEqual(render(quote), quote)
        XCTAssertEqual(render("One thought new paragraph another thought"), "One thought.\n\nAnother thought.")
    }

    func testLongPassageMaintainsWordingWithVariableLength() {
        let parts = [
            "The initial design needs a second review before we move to the pilot stage.",
            "We tested each of the components independently and recorded every result in the notebook.",
            "We calculated the temperature difference and compared it with the original estimate.",
            "Those values are within the expected range for a system operating at this pressure."
        ]
        let speech = Array(repeating: parts, count: 13).flatMap { $0 }.joined(separator: " ")
        let compact = render(speech, .prompt, instructions: "Use short paragraphs")
        let extended = render(speech, .document, instructions: "Use long paragraphs")
        XCTAssertGreaterThan(compact.components(separatedBy: "\n\n").count, extended.components(separatedBy: "\n\n").count)
        XCTAssertGreaterThan(extended.components(separatedBy: "\n\n").count, 4)
        for value in [compact, extended] {
            XCTAssertEqual(value.replacingOccurrences(of: "\n\n", with: " "), speech)
            XCTAssertFalse(value.contains("\n\n\n"))
        }
        var disabled = WritingOptions()
        disabled.autoLayout = false
        XCTAssertEqual(Cleanup.apply(speech, options: disabled), speech)
    }

    func testLanguageSwitchDoesNotEatForeignWords() {
        for raw in ["Ich komme um fünf Uhr.", "Um dia você vai entender.", "¡Hola! ¿Dónde está el aeropuerto?",
                    "Встреча начнётся в пять.", "Ciao, come stai?", "Je suis là."] {
            XCTAssertEqual(render(raw), raw)
        }
        XCTAssertEqual(render("Um I should go now. Ich komme um fünf Uhr. Um I will text later."),
                       "I should go now. Ich komme um fünf Uhr. I will text later.")
    }
}
