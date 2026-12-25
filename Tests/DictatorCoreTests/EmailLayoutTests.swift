import XCTest
@testable import DictatorCore

final class EmailLayoutTests: XCTestCase {
    /// A greeting or a sign-off may work separately yet interact with
    /// another expression when ASR omits both commas. Check all pairings
    /// with and without an explicit mail destination.
    func testCompleteEmailCombinationsWithAndWithoutCommas() {
        let greetings = [
            "Hi Alex", "Hello Morgan", "Hey Mia and Alex", "Good morning Dr. García",
            "Good afternoon everyone", "Good evening Professor Chen", "Dear Professor Lee",
            "Dear Sir or Madam", "Greetings team", "Hello everyone", "Hi all", "To whom it may concern",
            "Dear members of the hiring committee", "Hello Dr. Rivera and Dr. Singh",
            "Hi Olivia, James, and Priya", "Dear Admissions Office", "Hi there", "Good morning",
            "Dear Hiring Manager", "Dear colleagues"
        ]
        let closings = [
            "Best", "Best regards", "Kind regards", "All the best", "Thanks", "Sincerely",
            "Sincerely yours", "Warmly", "Thank you", "Thank you so much", "Warm regards", "With gratitude",
            "Cheers", "Thanks again for your help", "Looking forward to hearing from you",
            "Have a good rest of your week", "Respectfully", "Thanks in advance", "Best wishes", "Yours faithfully"
        ]
        let message = "I am writing to confirm our appointment."
        for style in [WritingStyle.general, .email, .prompt] {
            var options = WritingOptions()
            options.style = style
            options.markdown = style == .prompt
            options.emailContext = style == .email
            for greeting in greetings {
                for closing in closings {
                    let expected = "\(greeting),\n\n\(message)\n\n\(closing),\nJordan"
                    for gap in [", ", " "] {
                        let speech = "\(greeting)\(gap)\(message) \(closing)\(gap)Jordan."
                        let actual = Cleanup.apply(speech, options: options)
                        // Role and committee title casing has dedicated tests.
                        XCTAssertEqual(actual.lowercased(), expected.lowercased(), "\(style) · \(speech)")
                    }
                }
            }
        }
    }

    func testClosingAfterCourtesyDoesNotBecomePartOfTheName() {
        for (speech, expected) in [
            ("Dear team, your documents look great. Thank you for all your help. Sincerely Will",
             "Dear team,\n\nYour documents look great. Thank you for all your help.\n\nSincerely,\nWill"),
            ("Hi Alex, I am writing to follow up about the interview. I look forward to hearing from you. Best regards Will",
             "Hi Alex,\n\nI am writing to follow up about the interview. I look forward to hearing from you.\n\nBest regards,\nWill"),
            ("Hello Jane, the report is done. Thanks again. Kind regards Will",
             "Hello Jane,\n\nThe report is done. Thanks again.\n\nKind regards,\nWill"),
            ("Hi Chris I appreciate your help best Will", "Hi Chris,\n\nI appreciate your help.\n\nBest,\nWill"),
            ("Hi Will, thanks for your email that I was planning to answer next week. Thanks, James Best.",
             "Hi Will,\n\nThanks for your email that I was planning to answer next week.\n\nThanks,\nJames Best"),
            ("Dear Sir or Madam I would like to ask about the scholarship I am currently a student at the university thank you for your time and consideration sincerely Will",
             "Dear Sir or Madam,\n\nI would like to ask about the scholarship. I am currently a student at the university. Thank you for your time and consideration.\n\nSincerely,\nWill")
        ] {
            XCTAssertEqual(Cleanup.apply(speech, emailContext: true), expected, speech)
        }
    }

    func testCourtesyOpenersDoNotSwallowTheNextSentence() {
        for (speech, expected) in [
            ("Hi Fiona thanks for your email I will be there tomorrow. Best Will",
             "Hi Fiona,\n\nThanks for your email. I will be there tomorrow.\n\nBest,\nWill"),
            ("Hi team sorry for the delay I'm sending an update. Thanks, Will",
             "Hi team,\n\nSorry for the delay. I'm sending an update.\n\nThanks,\nWill"),
            ("Thanks for getting back to me I can come by Friday.", "Thanks for getting back to me. I can come by Friday."),
            ("Thanks for your email about the delay.", "Thanks for your email about the delay."),
            ("Hello Rachel thanks for getting back to me I hope we can schedule an interview. Yours sincerely Will",
             "Hello Rachel,\n\nThanks for getting back to me. I hope we can schedule an interview.\n\nYours sincerely,\nWill")
        ] {
            XCTAssertEqual(Cleanup.apply(speech, emailContext: true), expected, speech)
        }
    }

    func testUnpunctuatedAndAcademicEmail() {
        for (speech, expected) in [
            ("dear hiring manager I have attached my resume yours faithfully will hartwell",
             "Dear Hiring Manager,\n\nI have attached my resume.\n\nYours faithfully,\nWill Hartwell"),
            ("Professor Singh, could we reschedule? Thanks a ton, Will.",
             "Professor Singh,\n\nCould we reschedule?\n\nThanks a ton,\nWill"),
            ("Good morning Professor. I wanted to follow up. With thanks, Will.",
             "Good morning Professor,\n\nI wanted to follow up.\n\nWith thanks,\nWill"),
            ("dear sir or madam I am writing about the posting with appreciation maya",
             "Dear Sir or Madam,\n\nI am writing about the posting.\n\nWith appreciation,\nMaya"),
            ("good morning I hope you are well best will",
             "Good morning,\n\nI hope you are well.\n\nBest,\nWill"),
            ("Hi Alex, Sam, and Priya, the notes are attached. Thank you again, Will.",
             "Hi Alex, Sam, and Priya,\n\nThe notes are attached.\n\nThank you again,\nWill"),
            ("Hello Will, could you review this? Kindest regards, Maya J. Chen.",
             "Hello Will,\n\nCould you review this?\n\nKindest regards,\nMaya J. Chen"),
            ("Happy Friday team, I finished the slides. Enjoy your weekend, Maya.",
             "Happy Friday team,\n\nI finished the slides.\n\nEnjoy your weekend,\nMaya"),
            ("Hi all, please review this. Thank you for your time and consideration, Will.",
             "Hi all,\n\nPlease review this.\n\nThank you for your time and consideration,\nWill"),
            ("The notes are attached. Warmest regards, Maya Chen.",
             "The notes are attached.\n\nWarmest regards,\nMaya Chen"),
            ("I attached my resume kind regards Will",
             "I attached my resume.\n\nKind regards,\nWill")
        ] { XCTAssertEqual(Cleanup.apply(speech), expected, speech) }
    }

    func testOrganizationalGreetingsAndLongerClosings() {
        let cases = [
            ("Dear members of the hiring committee, I am writing to apply. Thanks again for your time, Will Hartwell.",
             "Dear Members of the Hiring Committee,\n\nI am writing to apply.\n\nThanks again for your time,\nWill Hartwell"),
            ("To the admissions committee, I wanted to follow up. With sincere appreciation, Will.",
             "To the Admissions Committee,\n\nI wanted to follow up.\n\nWith sincere appreciation,\nWill"),
            ("Hello to everyone on the team, the update is ready. Kind regards, The Operations Team.",
             "Hello to everyone on the team,\n\nThe update is ready.\n\nKind regards,\nThe Operations Team"),
            ("Hey there, Alex! Just wanted to check in. Best wishes, Maya.",
             "Hey there Alex,\n\nJust wanted to check in.\n\nBest wishes,\nMaya"),
            ("Hi again Sarah, I made those changes. Thanks and have a great day, Will.",
             "Hi again Sarah,\n\nI made those changes.\n\nThanks and have a great day,\nWill"),
            ("Respected Professor Brown, please find attached the solution. Warm regards, Will.",
             "Respected Professor Brown,\n\nPlease find attached the solution.\n\nWarm regards,\nWill"),
            ("Dear Dr. O'Neill I hope you are doing well I just wanted to check in about the assignment sincerely William Hartwell",
             "Dear Dr. O'Neill,\n\nI hope you are doing well. I just wanted to check in about the assignment.\n\nSincerely,\nWilliam Hartwell"),
            ("Hi Patrick, your application is approved. Kind regards, The Admissions Office.",
             "Hi Patrick,\n\nYour application is approved.\n\nKind regards,\nThe Admissions Office")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(Cleanup.apply(input, options: WritingPreferences().resolve(email: true)), expected, input)
        }
        for closing in ["Looking forward to meeting you", "Have a great rest of your day", "Thank you in advance for your help",
                        "Take care and stay safe", "Thanks again for your help", "Have a wonderful weekend", "Peace"] {
            let input = "Hi Julie, the notes are attached. \(closing), Maya."
            XCTAssertEqual(Cleanup.apply(input), "Hi Julie,\n\nThe notes are attached.\n\n\(closing),\nMaya", input)
        }
    }

    func testDepartmentsTitlesAccentedNamesAndCollectiveGreetings() {
        let mail = WritingPreferences().resolve(email: true)
        for (speech, expected) in [
            ("To the department of chemical engineering, I am writing about the program. Thanks in advance, Sam.",
             "To the Department of Chemical Engineering,\n\nI am writing about the program.\n\nThanks in advance,\nSam"),
            ("To the Office of Admissions, please confirm my enrollment. Best, Sam.",
             "To the Office of Admissions,\n\nPlease confirm my enrollment.\n\nBest,\nSam"),
            ("Dear Members of the Board of Directors. I am reaching out to discuss the agenda. Respectfully, Alex Chen.",
             "Dear Members of the Board of Directors,\n\nI am reaching out to discuss the agenda.\n\nRespectfully,\nAlex Chen"),
            ("Dear friends and family, I hope you're all well. Love, Jess.",
             "Dear friends and family,\n\nI hope you're all well.\n\nLove,\nJess"),
            ("Dear students and colleagues, I hope the workshop went well. Yours in service, Dr. Jamie Reid.",
             "Dear students and colleagues,\n\nI hope the workshop went well.\n\nYours in service,\nDr. Jamie Reid"),
            ("Greetings, Dr. Mary Smith, I have attached the notes. Regards, Ana María López.",
             "Greetings Dr. Mary Smith,\n\nI have attached the notes.\n\nRegards,\nAna María López"),
            ("With best wishes, Prof. Ana López.", "With best wishes,\nProf. Ana López"),
            ("Thanks, Sam S.", "Thanks,\nSam S."),
            ("Hi there, I hope your week is going well I'm reaching out about the project. Sincerely, Sam.",
             "Hi there,\n\nI hope your week is going well. I'm reaching out about the project.\n\nSincerely,\nSam"),
            ("Hi Doctor Smith, I hope you had a good weekend I was just wondering about the assignment. Thank you for your help, Sam.",
             "Hi Doctor Smith,\n\nI hope you had a good weekend. I was just wondering about the assignment.\n\nThank you for your help,\nSam")
        ] { XCTAssertEqual(Cleanup.apply(speech, options: mail), expected, speech) }
        for sentence in ["Cheers mate.", "Thanks buddy.", "Thanks everyone.", "Please send my regards to Ana María López."] {
            XCTAssertEqual(Cleanup.apply(sentence, options: mail), sentence, sentence)
        }
    }

    func testSharedTitlesFamilyNamesAndSignatureCredentials() {
        let mail = WritingPreferences().resolve(email: true)
        for (speech, expected) in [
            ("Dear Sir/Madam, I'm writing to confirm my availability. Yours faithfully, Will Hartwell.",
             "Dear Sir/Madam,\n\nI'm writing to confirm my availability.\n\nYours faithfully,\nWill Hartwell"),
            ("Hi Will this is Adam from the conference I just wanted to check in thanks so much for your help Adam",
             "Hi Will,\n\nThis is Adam from the conference. I just wanted to check in.\n\nThanks so much for your help,\nAdam"),
            ("Dear Mr. and Mrs. Lee, please see the attached report. Yours truly, George.",
             "Dear Mr. and Mrs. Lee,\n\nPlease see the attached report.\n\nYours truly,\nGeorge"),
            ("Hello Dr. von der Leyen. I have attached the notes. Best, John Smith, PhD.",
             "Hello Dr. von der Leyen,\n\nI have attached the notes.\n\nBest,\nJohn Smith, PhD"),
            ("Dear Ms. Taylor. Are you free this morning? With best regards, Jane Lee, Ph.D.",
             "Dear Ms. Taylor,\n\nAre you free this morning?\n\nWith best regards,\nJane Lee, Ph.D."),
            ("To whom this may concern. I would like an update. Sincerely Will",
             "To whom this may concern,\n\nI would like an update.\n\nSincerely,\nWill"),
            ("Hi Will this is Adam. I sent the application yesterday. Sincerely, Adam.",
             "Hi Will,\n\nThis is Adam. I sent the application yesterday.\n\nSincerely,\nAdam"),
            ("Hi Will, will this work for you? Best, Sam.", "Hi Will,\n\nWill this work for you?\n\nBest,\nSam"),
            ("Hi Richard, I will be there. Respectfully yours, John Q. Public Jr.",
             "Hi Richard,\n\nI will be there.\n\nRespectfully yours,\nJohn Q. Public Jr.")
        ] { XCTAssertEqual(Cleanup.apply(speech, options: mail), expected, speech) }
    }

    func testRequestsWithoutPausesAndComposedWishes() {
        let mail = WritingPreferences().resolve(email: true)
        for wish in ["Have a good rest of your week", "Have a pleasant afternoon", "Enjoy the rest of your summer",
                     "Thanks and have a safe trip", "Thank you and have an excellent weekend"] {
            let input = "Hi team. Practice starts at 4. \(wish). Will."
            XCTAssertEqual(Cleanup.apply(input, options: mail), "Hi team,\n\nPractice starts at 4.\n\n\(wish),\nWill")
        }
        let request = "Hey Emily I just wanted to see if you got my email from last week please let me know thanks again Will Hartwell"
        let result = Cleanup.apply(request, options: mail)
        XCTAssertTrue(result.hasPrefix("Hey Emily,\n\nI just wanted"), result)
        XCTAssertTrue(result.hasSuffix("last week.\n\nPlease let me know.\n\nThanks again,\nWill Hartwell"), result)
        let meeting = "Dear Professor Carter I am reaching out because I wanted to ask about my grade in the class would it be possible to meet next week thanks so much Will"
        let body = Cleanup.apply(meeting, options: mail)
        XCTAssertTrue(body.contains("class.\n\nWould it be possible to meet next week?"), body)
        for input in ["I hope you have a good rest of your week.", "I was wondering if you could meet us today.",
                      "I want to avoid hearing the words please let me know in every sentence."] {
            XCTAssertEqual(Cleanup.apply(input, options: mail), input)
        }
    }

    func testPoliteClosingsNeedAName() {
        let mail = WritingPreferences().resolve(email: true)
        for phrase in ["Thank you very much for your time", "Thanks in advance for your consideration",
                       "Thank you both", "Thank you so much for your time and help", "Thanks again for your feedback",
                       "Many thanks for your time", "Thanks for the help", "Thanks for reading",
                       "I really appreciate your guidance", "Thank you for all of your hard work", "Thanks both",
                       "You have my sincerest thanks", "Thanks for your patience and understanding"] {
            let input = "Hi Alex. The report is ready. \(phrase), Will."
            XCTAssertEqual(Cleanup.apply(input, options: mail), "Hi Alex,\n\nThe report is ready.\n\n\(phrase),\nWill", input)
            XCTAssertEqual(Cleanup.apply(phrase + ".", options: mail), phrase + ".")
            XCTAssertTrue(Cleanup.isEmailSignature(phrase + ",\nWill"))
        }
        for sentence in ["Thanks so much Professor.", "Thanks everyone.", "Thanks, will do.",
                         "Thank you all for coming.", "The teacher deserves special thanks.",
                         "Please send my sincerest thanks to Robert.", "I appreciate your time."] {
            XCTAssertEqual(Cleanup.apply(sentence, options: mail), sentence, sentence)
        }
    }

    func testPostscriptAndUnrelatedUsesOfSignaturePhrases() {
        for marker in ["P.S.", "PS:", "P. S.", "postscript"] {
            let input = "Dear Jane, I sent the files. Thanks, Will. \(marker) I'll be out next week."
            XCTAssertEqual(Cleanup.apply(input),
                           "Dear Jane,\n\nI sent the files.\n\nThanks,\nWill\n\nP.S. I'll be out next week.", input)
        }
        for input in ["I appreciate your help.", "I went to the team meeting on Friday.", "I got a PS5 today.",
                      "The team should stay safe.", "Please send a reply to the committee when you can.",
                      "I said have a nice weekend.", "Do you think we will see you tomorrow?", "Thanks, Will do.",
                      "Thank you for your patience.", "We are looking forward to meeting you."] {
            XCTAssertEqual(Cleanup.apply(input, emailContext: true), input, input)
        }
    }

    func testMultipleTakesAndExplicitBreaks() {
        XCTAssertEqual(Cleanup.apply("Dear Professor Lee,"), "Dear Professor Lee,\n\n")
        XCTAssertEqual(Cleanup.apply("Hi folks.", emailContext: true), "Hi folks,\n\n")
        XCTAssertEqual(Cleanup.apply("Best regards.", emailContext: true), "Best regards,\n")
        XCTAssertEqual(Cleanup.apply("Kind regards, new paragraph", emailContext: true), "Kind regards,\n\n")
        XCTAssertEqual(Cleanup.apply("Alex, I attached the report.", emailContext: true),
                       "Alex,\n\nI attached the report.")
        let signature = Cleanup.apply("With gratitude, Will.", emailContext: true)
        XCTAssertEqual(signature, "With gratitude,\nWill")
        func render(_ text: String, left: Character?, mail: Bool = true, end: Bool = true) -> String {
            InsertionPolicy.prepare(text, terminal: false, left: left, right: nil, atEnd: end, appendMailSignature: mail)
        }
        XCTAssertEqual(render(signature, left: " "), "\n\nWith gratitude,\nWill")
        XCTAssertEqual(render(signature, left: nil), signature)
        XCTAssertEqual(render(signature, left: "\n"), signature)
        XCTAssertEqual(render(signature, left: " ", mail: false), signature)
        XCTAssertEqual(render(signature, left: " ", end: false), signature)
        XCTAssertEqual(render("\n" + signature, left: " "), "\n" + signature)
        XCTAssertEqual(render("First,\nSecond.", left: " "), "First,\nSecond. ")
    }

    func testNoUnintendedSignatures() {
        for speech in ["Thanks, will do.", "We owe you many thanks.", "Please give my best regards.",
                       "I mean that sincerely.", "We should talk soon.", "I love this idea.",
                       "I think this is the best option.", "Thanks for all of your help.",
                       "Yes, I attached the report.", "I can help with that. Thanks for your time."] {
            XCTAssertEqual(Cleanup.apply(speech, emailContext: true), speech, speech)
        }
        for speech in ["Professor Lee is on leave.", "Professor Singh said the slides are ready.",
                       "I love Sam.", "The meeting is on Friday."] {
            XCTAssertEqual(Cleanup.apply(speech), speech, speech)
        }
    }

    func testFullEmailsOutsideMailApps() async {
        let cases = [
            ("good morning everyone I attached the slides best wishes will",
             "Good morning everyone,\n\nI attached the slides.\n\nBest wishes,\nWill"),
            ("Hello Alex and Priya, could you check the report? With thanks, Will Hartwell.",
             "Hello Alex and Priya,\n\nCould you check the report?\n\nWith thanks,\nWill Hartwell"),
            ("Good afternoon, Dr. O’Neill. I wanted to ask about office hours. Respectfully, Will.",
             "Good afternoon Dr. O’Neill,\n\nI wanted to ask about office hours.\n\nRespectfully,\nWill"),
            ("To whom it may concern, I am writing about my application. Yours sincerely, Maya.",
             "To whom it may concern,\n\nI am writing about my application.\n\nYours sincerely,\nMaya"),
            ("Greetings team, please check the schedule. All the best, Sam.",
             "Greetings team,\n\nPlease check the schedule.\n\nAll the best,\nSam")
        ]
        for (speech, expected) in cases {
            XCTAssertEqual(Cleanup.apply(speech), expected, speech)
            let timed = await Cleanup.applyTimed(speech)
            XCTAssertEqual(timed, expected, speech)
        }
    }

    func testGreetingsWithoutNamedRecipientsInMail() {
        for greeting in ["Hello", "Good morning", "Good evening", "Greetings"] {
            let speech = "\(greeting), I attached the notes."
            XCTAssertEqual(Cleanup.apply(speech, emailContext: true),
                           "\(greeting),\n\nI attached the notes.", speech)
            XCTAssertEqual(Cleanup.apply(greeting + ",", emailContext: true),
                           "\(greeting),\n\n", greeting)
        }
    }

    func testSignedClosingsWithoutGreetingInMail() {
        for phrase in ["Best wishes", "Warmest regards", "With gratitude", "With appreciation",
                       "Respectfully", "Thanks a lot", "Talk soon"] {
            let speech = "The notes are attached. \(phrase), Maya Chen."
            XCTAssertEqual(Cleanup.apply(speech, emailContext: true),
                           "The notes are attached.\n\n\(phrase),\nMaya Chen", speech)
        }
    }

    func testBodyParagraphsAndLiteralSignoffMentionsSurvive() {
        let speech = "Hi team comma new paragraph Thanks for helping me test this. New paragraph The report is ready. Best wishes comma Sam."
        XCTAssertEqual(Cleanup.apply(speech),
                       "Hi team,\n\nThanks for helping me test this.\n\nThe report is ready.\n\nBest wishes,\nSam")
        for sentence in ["I have the best team.", "Please give my best wishes to Maya.",
                         "Thanks for getting back to me.", "We should talk soon.",
                         "I mean that sincerely.", "I appreciate your help."] {
            XCTAssertEqual(Cleanup.apply(sentence, emailContext: true), sentence, sentence)
        }
    }

    func testCasualChatAndFormattingOptOut() {
        for chat in ["Morning Alex, are you awake?", "Hello there!", "Good morning, how are you?",
                     "Hey team, can we meet today?", "I told her to say hello."] {
            XCTAssertEqual(Cleanup.apply(chat), chat, chat)
        }
        let email = "Greetings team, please review the draft. Best wishes, Will."
        XCTAssertEqual(Cleanup.apply(email, emailContext: true, formatEmail: false), email)
    }
}
