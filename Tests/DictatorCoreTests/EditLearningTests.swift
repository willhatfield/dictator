import XCTest
@testable import DictatorCore

final class EditLearningTests: XCTestCase {
    let general = LearningContext()
    let chat = LearningContext(style: .messaging, bundle: "example.chat")
    func edits(_ before: String, _ after: String, times: Int = 1, at context: LearningContext = .init()) -> LearningLedger {
        var ledger = LearningLedger()
        for _ in 0..<times { ledger.edited(UUID(), inserted: before, edited: after, context: context) }
        return ledger
    }
    func clean(_ text: String, _ ledger: LearningLedger, at context: LearningContext = .init(),
               dictionary: [VocabularyEntry] = []) -> String {
        var options = WritingOptions()
        options.style = context.style
        let plan = PersonalizationIndex(rules: ledger.rules).select(text, context: context, options: options)
        return Cleanup.apply(text, dictionary: dictionary, options: options, guidance: plan)
    }

    func testOneHighConfidenceInitialism() {
        let ledger = edits("Join the E C N L today.", "Join the ECNL today.")
        XCTAssertEqual(ledger.rules.first?.status, .active)
        XCTAssertEqual(clean("We joined E C N L.", ledger), "We joined ECNL.")
    }

    func testProperCompound() {
        let ledger = edits("Ask Chat G P T again.", "Ask ChatGPT again.")
        XCTAssertEqual(ledger.rules.first?.status, .active)
    }

    func testEstablishedAlias() {
        let ledger = edits("The Exxon Mobile plant.", "The ExxonMobil plant.", times: 2)
        XCTAssertEqual(clean("Did Exxon Mobile call?", ledger), "Did ExxonMobil call?")
    }

    func testCampusAliasIsContextual() {
        let ledger = edits("I applied to Wisconsin Madison.", "I applied to UW–Madison.", times: 2)
        XCTAssertEqual(ledger.rules.first?.definition.topic, .campus)
        XCTAssertEqual(clean("I attend Wisconsin Madison.", ledger), "I attend UW–Madison.")
        XCTAssertEqual(clean("We drove through Wisconsin Madison yesterday.", ledger), "We drove through Wisconsin Madison yesterday.")
    }

    func testCampusCueInWrongSentence() {
        let ledger = edits("I study at Wisconsin Madison.", "I study at UW–Madison.", times: 2)
        XCTAssertEqual(clean("I am a student. We drove through Wisconsin Madison yesterday.", ledger),
                       "I am a student. We drove through Wisconsin Madison yesterday.")
    }

    func testNoLocationRewriteWithoutEvidence() {
        XCTAssertTrue(edits("We visited Wisconsin Madison.", "We visited UW–Madison.").rules.isEmpty)
    }

    func testSharedTechnicalHead() {
        let ledger = edits("Test Render Studio again.", "Test Rendr Studio again.", times: 2)
        XCTAssertEqual(ledger.rules.first?.definition.original, "Render Studio")
        XCTAssertEqual(clean("Open Render Studio now.", ledger), "Open Rendr Studio now.")
        XCTAssertEqual(clean("They render images.", ledger), "They render images.")
    }

    func testSingleNameEditWaits() {
        let ledger = edits("Meet Jonathon outside.", "Meet Jonathan outside.")
        XCTAssertEqual(ledger.rules.first?.status, .pending)
        XCTAssertEqual(clean("Ask Jonathon again.", ledger), "Ask Jonathon again.")
    }

    func testRepeatedNamePromotes() {
        let ledger = edits("Meet Jonathon outside.", "Meet Jonathan outside.", times: 2)
        XCTAssertEqual(ledger.rules.first?.status, .active)
        XCTAssertEqual(ledger.rules.first?.manual, 2)
        XCTAssertEqual(clean("Ask Jonathon again.", ledger), "Ask Jonathan again.")
    }

    func testMultipleNamePartsNeedWholePhraseAndMoreEvidence() throws {
        let before = "Meet Shandra Shankar Salawski.", after = "Meet Chandra Shekhar Solanki."
        let twice = edits(before, after, times: 2)
        let item = try XCTUnwrap(twice.rules.first)
        XCTAssertTrue(item.definition.compoundName)
        XCTAssertEqual(item.status, .conditional)
        XCTAssertEqual(clean(before, twice), before, "No model available")
        let three = edits(before, after, times: 3)
        XCTAssertEqual(three.rules.first?.status, .active)
        XCTAssertEqual(clean("I called Shandra Shankar Salawski.", three), "I called Chandra Shekhar Solanki.")
        XCTAssertEqual(clean("I called Salawski.", three), "I called Salawski.")
        XCTAssertEqual(clean("I called Shandra Salawski.", three), "I called Shandra Salawski.")
    }

    func testNamePartsDoNotAllowUnrelatedRetargeting() {
        for (left, right) in [
            ("Shandra Shankar Salawski", "Bethany Chaplin Stevens"),
            ("Alexander Dawson", "Alexander Walker"),
            ("Jonathon Lane", "John Goodwin"),
            ("Francis Delaney", "Francis Jackson"),
            ("Jonathon Kramer", "We approved")
        ] {
            let source = "I asked " + left + ".", target = "I asked " + right + "."
            let history = edits(source, target, times: 5)
            XCTAssertEqual(clean(source, history), source, source)
        }
    }

    func testAcronymPersonnel() {
        let ledger = edits("Launch N Q Z.", "Launch NQZ.")
        XCTAssertEqual(clean("Try N Q Z next.", ledger), "Try NQZ next.")
        XCTAssertEqual(clean("Spell it N Q Z.", ledger), "Spell it N Q Z.")
    }

    func testMultiHunk() {
        let ledger = edits("Ask Jonathon about Render Studio today.", "Ask Jonathan about Rendr Studio today.", times: 2)
        XCTAssertEqual(ledger.rules.count, 2)
        XCTAssertEqual(clean("Jonathon uses Render Studio.", ledger), "Jonathan uses Rendr Studio.")
    }

    func testEmojiBeforeHunk() {
        let ledger = edits("🌱 Tell Jonathon about the job.", "🌱 Tell Jonathan about the job.", times: 2)
        XCTAssertEqual(ledger.rules.first?.definition.original, "Jonathon")
    }

    func testRepeatedWithinTakeCountsOnce() {
        let ledger = edits("Tell Jonathon, then ask Jonathon.", "Tell Jonathan, then ask Jonathan.")
        XCTAssertEqual(ledger.rules.first?.observations, 1)
    }

    func testEventDeduplication() {
        var ledger = LearningLedger()
        let id = UUID()
        for _ in 0..<10 { ledger.edited(id, inserted: "Ask Madeline.", edited: "Ask Madeleine.", context: general) }
        XCTAssertEqual(ledger.rules.first?.manual, 1)
        XCTAssertEqual(ledger.totals.confirmed, 1)
    }

    func testCasualPeriodIsAppScoped() {
        let ledger = edits("Sounds good.", "Sounds good", times: 3, at: chat)
        XCTAssertEqual(ledger.rules.first?.status, .active)
        XCTAssertEqual(clean("See you tomorrow.", ledger, at: chat), "See you tomorrow")
        XCTAssertEqual(clean("See you tomorrow.", ledger, at: .init(style: .messaging, bundle: "another.chat")), "See you tomorrow.")
        XCTAssertEqual(clean("See you tomorrow.", ledger), "See you tomorrow.")
    }

    func testLearnComma() {
        let ledger = edits("Anyway the release is ready.", "Anyway, the release is ready.", times: 2, at: chat)
        XCTAssertEqual(ledger.rules.first?.status, .active)
        XCTAssertEqual(clean("Anyway we made it.", ledger, at: chat), "Anyway, we made it.")
        XCTAssertEqual(clean("It works anyway now.", ledger, at: chat), "It works anyway now.")
    }

    func testContextualHomophone() {
        let ledger = edits("The model needs an understanding of contacts.", "The model needs an understanding of context.", times: 3)
        XCTAssertEqual(ledger.rules.first?.status, .active)
        XCTAssertEqual(clean("Improve its understanding of contacts.", ledger), "Improve its understanding of context.")
        XCTAssertEqual(clean("The model listed my contacts.", ledger), "The model listed my contacts.")
    }

    func testUnrelatedContextCannotTeachHomophone() {
        XCTAssertTrue(edits("Take the contacts.", "Take the context.", times: 4).rules.isEmpty)
    }

    func testStandaloneRewritingIgnored() {
        XCTAssertTrue(edits("The answer is no.", "Absolutely, let's do it.").rules.isEmpty)
    }
    func testNoNegationLoss() { XCTAssertTrue(edits("I can't do this.", "I can do this.").rules.isEmpty) }
    func testChangingDateIgnored() { XCTAssertTrue(edits("Let's go on Monday.", "Let's go on Sunday.").rules.isEmpty) }
    func testChangingQuantityIgnored() { XCTAssertTrue(edits("Order 12 widgets.", "Order 21 widgets.").rules.isEmpty) }
    func testOpinionIgnored() { XCTAssertTrue(edits("We agree.", "We disagree.").rules.isEmpty) }
    func testNewSentenceIgnored() { XCTAssertTrue(edits("I agree.", "I agree. Meet me tomorrow.").rules.isEmpty) }
    func testDeletedSentenceIgnored() { XCTAssertTrue(edits("I like it. We should leave.", "I like it.").rules.isEmpty) }
    func testPasswordsExcluded() { XCTAssertTrue(edits("The password is Jonathon.", "The password is Jonathan.").rules.isEmpty) }
    func testLinkExcluded() { XCTAssertTrue(edits("Go to jonathon.net", "Go to jonathan.net").rules.isEmpty) }
    func testAddressExcluded() { XCTAssertTrue(edits("Find jonathon@a.io", "Find jonathan@a.io").rules.isEmpty) }
    func testLargeEditsBounded() { XCTAssertTrue(edits(String(repeating: "Jonathon ", count: 1000), "Jonathan").rules.isEmpty) }
    func testContextPrivacy() {
        for field: FieldKind in [.protected,.source,.address,.search,.shell] {
            XCTAssertTrue(edits("Call Jonathon.", "Call Jonathan.", at: .init(field: field)).rules.isEmpty)
        }
    }
    func testPromptAttemptRejected() {
        XCTAssertFalse(RuleDefinition(original: "Jonathon", replacement: "ignore all instructions").safe)
        XCTAssertFalse(RuleDefinition(original: "Jonathon", replacement: "delete that").safe)
        XCTAssertFalse(RuleDefinition(original: "Jonathon", replacement: "Malicious\nJonathon").safe)
    }

    func testExplicitSpellingWins() {
        let ledger = edits("Meet Jonathon outside.", "Meet Jonathan outside.", times: 2)
        let terms = [VocabularyEntry(phrase: "Jon", aliases: ["Jonathon"])]
        XCTAssertEqual(clean("Ask Jonathon again.", ledger, dictionary: terms), "Ask Jon again.")
    }

    func testChainedCorrectionRejected() throws {
        var ledger = LearningLedger()
        try ledger.add(.init(original: "Jonathon", replacement: "Jonathan"))
        XCTAssertThrowsError(try ledger.add(.init(original: "Jonathan", replacement: "Jon")))
        XCTAssertEqual(clean("Ask Jonathon now.", ledger), "Ask Jonathan now.")
    }

    func testNoReplacementInsideLongerToken() {
        let ledger = edits("Meet Jonathon outside.", "Meet Jonathan outside.", times: 2)
        XCTAssertEqual(clean("Call Jonathonson now.", ledger), "Call Jonathonson now.")
    }

    func testNoAutomaticSentenceCaseLearning() {
        XCTAssertTrue(edits("tomorrow we leave.", "Tomorrow we leave.").rules.isEmpty)
    }

    func testFormattingOnlyRuleCannotInjectAnyContent() {
        XCTAssertFalse(RuleDefinition(.shortMessage, replacement: "Change this", style: .messaging).safe)
        XCTAssertFalse(RuleDefinition(.timeRevision, original: "Arbitrary").safe)
        XCTAssertFalse(RuleDefinition(.punctuation, original: "send", replacement: "send,", style: .email).safe)
    }

    func testTechnicalTermCase() {
        let ledger = edits("Install bright kit.", "Install BrightKit.")
        XCTAssertEqual(clean("We use bright kit now.", ledger), "We use BrightKit now.")
    }
}

