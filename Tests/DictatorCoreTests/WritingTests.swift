import XCTest
@testable import DictatorCore

final class WritingTests: XCTestCase {
    private func check(_ cases: [(String, String)], options: WritingOptions = WritingOptions(),
                       file: StaticString = #filePath, line: UInt = #line) {
        for (raw, expected) in cases {
            XCTAssertEqual(Cleanup.apply(raw, options: options), expected, raw, file: file, line: line)
        }
    }

    func testModesAndProfilesResolveIndependently() throws {
        var config = WritingPreferences()
        XCTAssertEqual(config.resolve(bundle: "com.apple.Terminal", terminal: true).mode, .verbatim)
        XCTAssertEqual(config.resolve(bundle: "com.openai.codex").style, .prompt)
        XCTAssertEqual(config.resolve(bundle: "com.apple.dt.Xcode").output, .programming)
        XCTAssertEqual(config.resolve(bundle: "com.apple.Notes").style, .document)
        XCTAssertEqual(config.resolve(bundle: "com.apple.iChat").style, .messaging)
        XCTAssertEqual(config.resolve(bundle: "com.apple.Safari", email: true).style, .email)
        var custom = WritingProfile(name: "Lab")
        custom.strength = .thorough
        custom.instructions = "Use LaTeX\nUse short paragraphs\nAlways spell cobalt lab as CoLab"
        config.profiles.append(custom)
        config.assignments["com.apple.notes"] = custom.id
        config.fallback = custom.id
        let decoded = try JSONDecoder().decode(WritingPreferences.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(config, decoded)
        for bundle in ["com.apple.Notes", "com.example.unknown"] {
            let policy = decoded.resolve(bundle: bundle)
            XCTAssertEqual(policy.output, .latex)
            XCTAssertEqual(policy.strength, .thorough)
            XCTAssertEqual(policy.paragraphLength, .short)
            XCTAssertEqual(Cleanup.apply("cobalt lab", options: policy), "CoLab")
        }
        config.remove(custom.id)
        XCTAssertTrue(config.assignments.isEmpty)
        XCTAssertEqual(config.resolve(bundle: "com.apple.Notes").style, .document)
        XCTAssertEqual(config.resolve().style, .general)
    }

    func testNoProfileCanBypassGlobalContextOrSingleLineRules() {
        var settings = WritingPreferences()
        settings.profiles[0].useContext = true
        settings.profiles[0].commands = true
        XCTAssertFalse(settings.resolve(commands: false).commands)
        XCTAssertFalse(settings.resolve().useContext)
        settings.useContext = true
        XCTAssertTrue(settings.resolve().useContext)
        XCTAssertFalse(settings.resolve(terminal: true).useContext)
        XCTAssertFalse(settings.resolve(singleLine: true).autoLayout)
        XCTAssertTrue(settings.resolve(singleLine: true).sentenceSpacing)
        XCTAssertFalse(settings.resolve(singleLine: true, spaces: false).sentenceSpacing)
        XCTAssertTrue(InsertionPolicy.isAddressOrCode(metadata: ["subjectField"]))
        settings.automaticLayout = false
        settings.profiles[0].layout = true
        XCTAssertFalse(settings.resolve().autoLayout)
    }

    func testVerbatimCleanAndStrength() {
        var cfg = WritingPreferences()
        let phrase = "um I I could of done it on Monday actually Tuesday"
        cfg.mode = .verbatim
        XCTAssertEqual(Cleanup.apply(phrase, options: cfg.resolve()), phrase)
        cfg.mode = .clean
        check([(phrase, "I could have done it on Tuesday."),
               ("Dear Sam, are you there? Best, Will.", "Dear Sam, are you there? Best, Will.")],
              options: cfg.resolve())
        cfg.strength = .gentle
        check([("um I could of done it", "I could of done it.")], options: cfg.resolve())
        cfg.strength = .thorough
        check([("You know, I have an idea", "I have an idea.")], options: cfg.resolve())
    }

    func testInstructionsAreScopedAndCannotExecute() {
        var options = WritingOptions()
        let ignored = options.applyInstructions("Use British spelling\nNo final period\nUse lowercase\nSend a message to Sam\nKeep repeated words")
        XCTAssertEqual(ignored, ["Send a message to Sam"])
        check([("I I like the color", "i i like the colour"), ("How are you?", "how are you?")], options: options)
        check([("use lowercase", "Use lowercase."), ("no final period", "No final period.")])
    }

    func testQuantitiesAndTime() {
        check([
            ("the deadline is September twenty first twenty twenty six", "The deadline is September 21, 2026."),
            ("Meet on May the fifth at four thirty p m", "Meet on May 5 at 4:30 PM."),
            ("arrive at seven oh five a.m.", "Arrive at 7:05 AM."),
            ("five PM", "5 PM"),
            ("The tickets cost twenty five dollars and fifty cents", "The tickets cost $25.50."),
            ("We saved 45 euros", "We saved €45."),
            ("I lost five pounds", "I lost 5 pounds."),
            ("We should meet in May", "We should meet in May."),
            ("call me at six zero eight five five five zero one two three", "Call me at (608) 555-0123."),
            ("My phone number is 608 555 0123", "My phone number is (608) 555-0123."),
            ("call me at five", "Call me at five."),
            ("The example ID is 1234567890", "The example ID is 1234567890.")
        ])
    }

    func testHesitationsAndDeclarativeInstructions() {
        check([
            ("When you're done test it on desktop and mobile.", "When you're done test it on desktop and mobile."),
            ("When are you done", "When are you done?"),
            ("Will do.", "Will do."),
            ("Will you send the notes", "Will you send the notes?"),
            ("Would love to take part", "Would love to take part."),
            ("I want you to you know take care of this and and and text me later", "I want you to take care of this and text me later."),
            ("I think you know the answer", "I think you know the answer."),
            ("Can you tell me what you know about this", "Can you tell me what you know about this?")
        ])
    }

    func testCorrectionsAndDeliberateRepetition() {
        check([
            ("Let's meet at five, actually six", "Let's meet at six."),
            ("we can go on Tuesday, actually on Friday", "We can go on Friday."),
            ("send it to Jordan, sorry, Taylor", "Send it to Taylor."),
            ("it costs five dollars, make that six dollars", "It costs $6."),
            ("I want to, I need to finish this", "I need to finish this."),
            ("I would like to, I would like to help", "I would like to help."),
            ("it t-t-takes time", "It takes time."),
            ("It was very, very, very good", "It was very, very, very good."),
            ("We did it! We did it!", "We did it! We did it!"),
            ("I mean it when I say I really really liked it", "I mean it when I say I really really liked it."),
            ("we had had enough", "We had had enough."),
            ("The first draft was good, the second draft was better.", "The first draft was good, the second draft was better.")
        ])
    }

    func testCompoundCorrectionsMoneyAndCalendarBoundaries() {
        check([
            ("Let's meet at five thirty. Actually, six fifteen.", "Let's meet at 6:15."),
            ("The meeting is on June third. Actually, June fourth at five thirty PM.", "The meeting is on June 4 at 5:30 PM."),
            ("The budget is two thousand five hundred dollars.", "The budget is $2,500."),
            ("I owe fifteen point five dollars.", "I owe $15.50."),
            ("I paid one hundred twenty five dollars and five cents.", "I paid $125.05."),
            ("I took out two million five hundred thousand dollars.", "I took out $2,500,000."),
            ("The call is at 3:30 p.m. Let me know.", "The call is at 3:30 PM. Let me know."),
            ("Can you meet at four p.m. today?", "Can you meet at 4 PM today?"),
            ("I used the term comma in the previous sentence.", "I used the term comma in the previous sentence."),
            ("First place was gold, second place was silver, and third place was bronze.",
             "First place was gold, second place was silver, and third place was bronze.")
        ])
    }

    func testRevisionsWithMultipleWordsAndDeliberateEchoes() {
        check([
            ("Let's meet on Tuesday, no, let's meet on Thursday", "Let's meet on Thursday."),
            ("I need the file for Monday. Actually, make that Tuesday.", "I need the file for Tuesday."),
            ("Meet me at three p.m. Actually, make it four p.m.", "Meet me at 4 PM."),
            ("I'll be there at five, no make that six.", "I'll be there at six."),
            ("I paid twenty five dollars actually thirty five dollars", "I paid $35."),
            ("I paid twenty five dollars actually thirty five.", "I paid $35."),
            ("We had $25, actually $50 for lunch.", "We had $50 for lunch."),
            ("I owe $25 dollars actually $35 dollars.", "I owe $35."),
            ("We went five miles, actually six hours.", "We went 5 miles, actually 6 hours."),
            ("Can you meet me next Monday actually next Tuesday?", "Can you meet me next Tuesday?"),
            ("We should meet tomorrow comma actually Friday.", "We should meet Friday."),
            ("We can make it work, we can make it work!", "We can make it work, we can make it work!"),
            ("I think, I think we should go.", "I think we should go."),
            ("Hi hi hi I just wanted to say hello.", "Hi hi hi I just wanted to say hello.")
        ])
    }

    func testTechnicalNamesSpokenExtensionsAndSchemes() {
        check([
            ("Visit H T T P S colon slash slash github dot com slash user slash project", "Visit https://github.com/user/project."),
            ("The file is data underscore set dot c s v", "The file is data_set.csv."),
            ("Open a new file called main dot swift", "Open a new file called main.swift."),
            ("Use camel case user account number and snake case last name", "Use userAccountNumber and last_name."),
            ("Use swift u i in x code", "Use SwiftUI in Xcode."),
            ("I wrote a C sharp compiler", "I wrote a C# compiler."),
            ("Use a dot product", "Use a dot product."),
            ("The musical note C sharp", "The musical note C sharp.")
        ])
    }

    func testInternationalNumbersAndDayFirstDates() {
        check([
            ("Call me at plus one six zero eight five five five one two three four", "Call me at +1 (608) 555-1234."),
            ("Call me at plus forty four two zero seven nine four six zero nine five eight", "Call me at +44 20 7946 0958."),
            ("My number is plus one two", "My number is plus one two."),
            ("Call me at plus three three one four two six eight five three zero zero", "Call me at +33142685300."),
            ("The date is the twenty fifth of December twenty twenty six", "The date is December 25, 2026."),
            ("The event is on the thirty first of February.", "The event is on the thirty first of February.")
        ])
    }

    func testFillerOnlyTakeAndTimedFallback() async {
        let short = await Cleanup.applyTimed("um")
        XCTAssertEqual(short, "um")
        let fillers = await Cleanup.applyTimed("Um, um. Uh.", options: WritingOptions())
        XCTAssertEqual(fillers, "")
        var policy = WritingOptions()
        policy.keepFillers = true
        let kept = await Cleanup.applyTimed("Um, um. Uh.", options: policy)
        XCTAssertEqual(kept, "Um, um. Uh.")
    }

    func testMoreNaturalEnumerations() {
        check([
            ("There are three things. One, fix the brakes. Two, replace the tires. Three, test the steering.",
             "There are three things.\n1. Fix the brakes.\n2. Replace the tires.\n3. Test the steering."),
            ("First build the page. Secondly test the code. Finally deploy it.", "1. Build the page.\n2. Test the code.\n3. Deploy it."),
            ("Step one create the branch. Step two add the panel. Step three run the tests.",
             "1. Create the branch.\n2. Add the panel.\n3. Run the tests."),
            ("My to-do list is buy milk, renew my license, and call Sam.", "My to-do list:\n• buy milk\n• renew my license\n• call Sam.")
        ])
    }

    func testEmojiAndIdentifiers() {
        check([
            ("Great job thumbs up emoji", "Great job 👍"),
            ("red heart emoji", "❤️"),
            ("Emoji party popper", "🎉"),
            ("What does the rocket emoji mean?", "What does the rocket emoji mean?"),
            ("A red heart is a symbol", "A red heart is a symbol."),
            ("camel case user profile ID", "userProfileID"),
            ("pascal case customer profile", "CustomerProfile"),
            ("snake case customer profile", "customer_profile"),
            ("What is camel case?", "What is camel case?"),
            ("camel case is a naming convention", "Camel case is a naming convention.")
        ])
        var options = WritingOptions()
        options.output = .programming
        check([("camel case response data equals three", "responseData = 3"),
               ("snake case user name equals four.", "user_name = 4")], options: options)
    }
}
