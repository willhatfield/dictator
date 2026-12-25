import XCTest
@testable import DictatorCore

final class EverydayTests: XCTestCase {
    let mail = WritingPreferences().resolve(email: true)

    func testDoNotPromoteAdverbialPhrasesOrTimeOfDaySubjectsToGreetings() {
        for phrase in ["Yesterday", "This morning", "Tomorrow", "On Monday", "Last week", "In particular",
                       "In fact", "For example", "As discussed", "As promised", "Most importantly",
                       "In short", "At present", "Earlier", "Fortunately", "Instead", "Personally", "Meanwhile", "Apparently"] {
            let sentence = "\(phrase), I spoke with Morgan."
            XCTAssertEqual(Cleanup.apply(sentence, options: mail), sentence, phrase)
        }
        for text in ["Morning meetings are easiest for me.", "Evening classes are difficult to schedule.",
                     "Afternoon sessions have been useful.", "Morning is a good time to meet.",
                     "Good morning is how we greet each other.", "Morning traffic makes the drive longer.",
                     "Morning light is ideal for photos.", "Afternoon tea would be lovely."] {
            XCTAssertEqual(Cleanup.apply(text, options: mail), text, text)
        }
    }

    func testSentenceRestartsWithNamesOrNounSubjectsNeedIndependentPredicates() {
        let options = WritingPreferences().resolve()
        for alternative in ["Alicia starts on Monday.", "Mr. Wang is available after lunch.",
                            "Professor Smith will join us.", "Nadia García said she will be there.",
                            "The afternoon session has been cancelled.", "Our train leaves in an hour.",
                            "My research group is ready."] {
            for cue in ["scratch that", "Scratch that.", "let me rephrase that"] {
                let spoken = "Keep the first sentence. Cancel the appointment, \(cue) \(alternative)"
                XCTAssertEqual(Cleanup.apply(spoken, options: options), "Keep the first sentence. " + alternative, spoken)
            }
        }
        for spoken in ["If you scratch that I will be upset.", "You could scratch that when you move it.",
                       "I found a scratch that Daniel said was new.", "Never scratch that chair with a knife.",
                       "If I say scratch that Maya will start again.", "I saw him scratch that door.",
                       "I told her not to scratch that car.", "Can you scratch that for me?",
                       "The phrase scratch that means start over.", "She said “scratch that” in the office.",
                       "He might scratch that while moving the couch."] {
            XCTAssertEqual(Cleanup.apply(spoken, options: options), spoken, spoken)
        }
    }

    func testAddressAndBodyBoundaries() {
        for (address, rendered) in [("Good morning to everyone in the office","Good morning to everyone in the office"),
                                    ("Hello to all on our team","Hello to all on our team"),
                                    ("Morning Chris","Morning Chris"),
                                    ("Good afternoon Dr. Ramos","Good afternoon Dr. Ramos"),
                                    ("Hey everyone","Hey everyone")] {
            let speech = "\(address) here is the agenda. With my sincere thanks, Iris."
            XCTAssertEqual(Cleanup.apply(speech, options: mail),
                "\(rendered),\n\nHere is the agenda.\n\nWith my sincere thanks,\nIris", speech)
        }
        for name in ["Alex", "Marie", "Will", "Jordan Lee", "Team"] {
            XCTAssertEqual(Cleanup.apply("\(name), I have attached the budget.", options: mail),
                           "\(name),\n\nI have attached the budget.")
        }
    }

    func testCourtesyRequiresACompleteClause() {
        for fragment in ["sending this over", "sending that through", "sending the details",
                         "letting me know", "sharing the update", "taking the time to reply", "getting in touch"] {
            let speech = "Hi Chris thanks for \(fragment) I will review it tomorrow. Best Jamie."
            XCTAssertEqual(Cleanup.apply(speech, options: mail),
                "Hi Chris,\n\nThanks for \(fragment). I will review it tomorrow.\n\nBest,\nJamie", speech)
        }
        for text in ["Thanks for sending this over to my team.", "Thanks for sharing the update I sent you.",
                     "Thanks for confirming the times I can book.", "Thanks for your help with the details."] {
            XCTAssertEqual(Cleanup.apply(text, options: mail), text)
        }
    }

    func testAlternativesMustShareAClause() {
        for sentence in ["The cover was blue. Actually, green is my favorite color.",
                         "The cat was black. Actually, white was the color of its paws.",
                         "I ordered two. Actually, three are still on the way.",
                         "I chose the first. Actually, second is a good result."] {
            XCTAssertEqual(Cleanup.apply(sentence), sentence, sentence)
        }
        for (input, expected) in [
            ("Make the color blue no green no purple for the chart.", "Make the color purple for the chart."),
            ("Pack the red no blue no actually yellow folder.", "Pack the yellow folder."),
            ("The border is orange, no pink, sorry brown.", "The border is brown."),
            ("Make it black, no white, no silver.", "Make it silver.")
        ] { XCTAssertEqual(Cleanup.apply(input), expected, input) }
    }

    func testSensitivePhrasesNeverBecomeLearningEvidence() {
        let original = "Ask Jonathon."
        for words in ["PIN is", "pass word", "two factor code", "bank PIN", "unlock code", "access phrase",
                      "authenticator code", "my security answer", "recovery words", "backup codes", "client secret",
                      "verification number", "my username is", "one-time passcode", "my social security number"] {
            let sentence = "\(words) \(original)"
            XCTAssertFalse(LearningPrivacy.allows(sentence), words)
            XCTAssertFalse(ReviewInput(raw: sentence, final: sentence, options: .init()).eligible, words)
            XCTAssertTrue(EditLearning.proposals(sentence, sentence.replacingOccurrences(of: "Jonathon", with: "Jonathan"), in: .init()).isEmpty, words)
        }
        for phrase in ["Pin the message.", "I like that pin.", "A pencil case went missing.", "Please log the issue."] {
            XCTAssertTrue(LearningPrivacy.allows(phrase), phrase)
        }
    }
}

extension EverydayTests {
    func testNarrativeFrequencyAndMathematicalTimes() {
        for value in ["He said no three times before leaving.", "I walk there four times a week.",
                      "All three times I called, the line was busy.", "We agreed to try two times.",
                      "The last two times I went there, it was closed.", "The two times I’ve seen him, he was busy."] {
            XCTAssertEqual(Cleanup.apply(value), value)
        }
        for (words, expression) in [("three times four", "3 × 4"), ("two times x", "2 × x"),
                                    ("five times six equals thirty", "5 × 6 = 30"),
                                    ("three times i squared", "3 × i²")] {
            XCTAssertEqual(Cleanup.formatExpressions(Cleanup.formatNumbers(words), mode: .automatic, commands: true), expression)
        }
    }
}
