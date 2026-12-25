import XCTest
@testable import DictatorCore

/// Counterexamples from independent production review. Exercise real
/// detection, retrieval, transformations and receipts together.
final class LearningAuditTests: XCTestCase {
    func train(_ inserted: String, _ edited: String, n: Int = 2,
               context: LearningContext = .init()) -> LearningLedger {
        var history = LearningLedger()
        for _ in 0..<n { history.edited(UUID(), inserted: inserted, edited: edited, context: context) }
        return history
    }

    func clean(_ raw: String, _ ledger: LearningLedger, options: WritingOptions = .init()) -> (String, [UUID]) {
        let guide = PersonalizationIndex(rules: ledger.rules).select(raw, context: .init(style: options.style), options: options)
        let text = Cleanup.apply(raw, options: options, guidance: guide)
        return (text, guide?.applied(in: text, raw: raw) ?? [])
    }

    func testJoinedProductCanRecoverANameThatWasAlreadyChanged() throws {
        for (original, product) in [("Jonathon Cove", "JonathonCove"), ("Amber Jonathon", "AmberJonathon"),
                                    ("Red Jonathon Cove", "RedJonathonCove")] {
            var ledger = train("Send it to Jonathon.", "Send it to Jonathan.")
            let id = try XCTUnwrap(ledger.rules.first?.id)
            let (inserted, applied) = clean("We visited \(original) yesterday.", ledger)
            XCTAssertEqual(applied, [id])
            ledger.edited(UUID(), inserted: inserted, edited: "We visited \(product) yesterday.",
                          context: .init(), applied: applied)
            XCTAssertEqual(ledger.rules.count, 2)
            let compound = try XCTUnwrap(ledger.rules.last)
            XCTAssertEqual(compound.definition.original, original)
            XCTAssertEqual(compound.definition.replacement, product)
            XCTAssertEqual(compound.status, .active)
            let next = clean("Have you tried \(original)’s service?", ledger)
            XCTAssertEqual(next.0, "Have you tried \(product)’s service?")
            XCTAssertEqual(next.1, [compound.id])
            XCTAssertEqual(clean("Is Jonathon ready?", ledger).0, "Is Jonathan ready?")
            XCTAssertEqual(clean("I spelled \(original) out.", ledger).0, "I spelled \(original) out.")
            ledger.edited(UUID(), inserted: next.0, edited: "Have you tried \(original)’s service?",
                          context: .init(), applied: next.1)
            XCTAssertEqual(ledger.rules.first(where: { $0.id == compound.id })?.status, .reverted)
            XCTAssertEqual(ledger.rules.first(where: { $0.id == id })?.status, .active)
        }
    }

    func testCompoundEvidenceNeedsOneUnambiguousInferredNameAndAnExactJoin() throws {
        for (raw, desired) in [
            ("I invited Jonathon to Jonathon Cove.", "I invited Jonathan to JonathonCove."),
            ("I invited Jonathon to the beach.", "I invited JonathonCove to the beach."),
            ("Please test Jonathon Cove.", "Please test JonathonPark."),
            ("Please test Jonathon Cove.", "Please test Jonathancove."),
            ("I visited Jonathon Today.", "I visited JonathonToday.")
        ] {
            var ledger = train("Tell Jonathon.", "Tell Jonathan.")
            let (before, applied) = clean(raw, ledger)
            ledger.edited(UUID(), inserted: before, edited: desired, context: .init(), applied: applied)
            XCTAssertFalse(ledger.rules.contains { $0.definition.original.hasPrefix("Jonathon ") })
            XCTAssertEqual(clean("I visited Jonathon Cove.", ledger).0, "I visited Jonathan Cove.")
            XCTAssertEqual(ledger.rules.first?.status, .active)
        }
        var explicit = LearningLedger()
        let id = try explicit.add(.init(original: "Jonathon", replacement: "Jonathan"))
        explicit.edited(UUID(), inserted: "Ask Jonathan Cove.", edited: "Ask JonathonCove.",
                        context: .init(), applied: [id])
        XCTAssertFalse(explicit.rules.contains { $0.definition.original == "Jonathon Cove" })
        XCTAssertEqual(clean("Check Jonathon Cove.", explicit).0, "Check Jonathan Cove.")
    }

    func testOneObservationWithDifferentlyCasedCopies() throws {
        let ledger = train("Ask jonathon and Jonathon today.", "Ask Jonathan and Jonathan today.", n: 1)
        let rule = try XCTUnwrap(ledger.rules.first)
        XCTAssertEqual(ledger.rules.count, 1)
        XCTAssertEqual(rule.manual, 1)
        XCTAssertEqual(rule.status, .pending)
        XCTAssertEqual(ledger.totals.confirmed, 1)
    }

    func testManualOpinionAndNegationChangesCannotTeachSpelling() {
        for (left, right) in [("cannot","cannon"),("wouldn't","wouldn’t"),("allowed","alloyed"),
                              ("positive","position"),("mustn't","mustn’t"),("private","pirate")] {
            for (a, b) in [(left,right), (right,left)] {
                XCTAssertTrue(train("The term is \(a).", "The term is \(b).", n: 4).rules.isEmpty, a)
            }
        }
    }

    func testNewPreferenceReplacesOldRuleWithoutCascades() throws {
        var ledger = train("Tell Jonathon.", "Tell Jonathan.")
        let old = try XCTUnwrap(ledger.rules.first)
        for _ in 0..<2 {
            let (output, uses) = clean("Call Jonathon.", ledger)
            XCTAssertEqual(output, "Call Jonathan.")
            ledger.edited(UUID(), inserted: output, edited: "Call Jonathen.", context: .init(), applied: uses)
        }
        XCTAssertEqual(ledger.rules.count, 2)
        XCTAssertEqual(ledger.rules.first { $0.id == old.id }?.status, .reverted)
        XCTAssertEqual(clean("The parcel is for Jonathon.", ledger).0, "The parcel is for Jonathen.")
        XCTAssertEqual(clean("Call Jonathan.", ledger).0, "Call Jonathan.")
    }

    func testNoCollateralChangesOnUndo() throws {
        var ledger = train("Ask Taylor about Jonathon.", "Ask Taylor about Jonathan.")
        let original = ledger.rules
        let key = try XCTUnwrap(original.first?.id)
        try ledger.add(.init(original: "Norae", replacement: "Norah"))
        let change = try XCTUnwrap(ledger.decision(since: original))
        ledger.delivered(UUID(), considered: [key], applied: [key], observable: true)
        ledger.undo(change)
        XCTAssertEqual(ledger.rules.count, 1)
        XCTAssertEqual(ledger.rules.first?.applications, 1)
        XCTAssertEqual(ledger.totals.uses, 1)
    }

    func testDisabledScopedRuleCannotReappearWithAnotherScope() throws {
        var ledger = LearningLedger()
        for take in ["Try Z Q F software.", "Use Z Q F in the project."] {
            ledger.reviewed(try XCTUnwrap(AutonomousReview.evaluate(.init(raw: take, final: take, options: .init()))))
        }
        let item = try XCTUnwrap(ledger.rules.first)
        XCTAssertEqual(item.status, .active)
        ledger.disable(item.id)
        for _ in 0..<4 {
            let take = "Use Zero Query Framework or Z Q F in the project."
            ledger.reviewed(try XCTUnwrap(AutonomousReview.evaluate(.init(raw: take, final: take, options: .init()))))
        }
        XCTAssertEqual(ledger.rules.count, 1)
        XCTAssertTrue(PersonalizationIndex(rules: ledger.rules).isEmpty)
    }

    func testReviewCanQuarantineARealDuplicateWithoutAnotherEdit() throws {
        var ledger = train("Ask Jonathon.", "Ask Jonathan.")
        for _ in 0..<2 { ledger.edited(UUID(), inserted: "Find Kayleen.", edited: "Find Kaylene.", context: .init()) }
        let raw = "Invite Jonathon Jonathan and Kayleen."
        let (output, uses) = clean(raw, ledger)
        XCTAssertEqual(output, "Invite Jonathan Jonathan and Kaylene.")
        let evidence = ReviewInput(raw: raw, final: output, options: .init(), applied: uses, considered: uses)
        let report = try XCTUnwrap(AutonomousReview.evaluate(evidence, rules: ledger.rules))
        XCTAssertTrue(report.findings.contains(.vocabulary))
        ledger.reviewed(report)
        XCTAssertEqual(ledger.totals.reverted, 1)
        XCTAssertEqual(clean("Invite Jonathon and Kayleen.", ledger).0, "Invite Jonathon and Kaylene.")
    }

    func testExplicitNumberPreservationPreventsTimeRule() throws {
        var ledger = LearningLedger()
        try ledger.add(.init(.timeRevision, style: .general))
        var policy = WritingOptions()
        policy.preserveNumbers = true
        let raw = "Start the appointment at nine on second thought ten."
        XCTAssertNil(PersonalizationIndex(rules: ledger.rules).select(raw, context: .init(), options: policy))
    }

    func testShortMessageReceiptAndExplicitPreference() throws {
        var policy = WritingOptions()
        policy.style = .messaging
        var ledger = LearningLedger()
        let key = try ledger.add(.init(.shortMessage, style: .messaging))
        let (message, ids) = clean("See you soon", ledger, options: policy)
        XCTAssertEqual(message, "See you soon")
        XCTAssertEqual(ids, [key])
        XCTAssertTrue(policy.applyInstructions("Keep the final period").isEmpty)
        XCTAssertEqual(clean("See you soon.", ledger, options: policy).0, "See you soon.")
    }

    func testAlreadyCorrectAndUnrelatedMentionsAreNotFailures() throws {
        var ledger = LearningLedger()
        try ledger.add(.init(.punctuation, original: "Well", replacement: "Well,", style: .general))
        try ledger.add(.init(.shortMessage, style: .messaging))
        let index = PersonalizationIndex(rules: ledger.rules)
        for raw in ["That went well.", "Well, we finished.", "Do it well tomorrow."] {
            XCTAssertNil(index.select(raw, context: .init(), options: .init()), raw)
        }
        var policy = WritingOptions()
        policy.style = .messaging
        for raw in ["I know!", "Are you sure?", "Really? Yes.", "Ok…"] {
            XCTAssertNil(index.select(raw, context: .init(style: .messaging), options: policy), raw)
        }
    }

    func testCaseAdjustedReceiptAndReversal() throws {
        var ledger = train("The framwork is new.", "The framework is new.", n: 3)
        let (output, ids) = clean("framwork changes.", ledger)
        XCTAssertEqual(output, "Framework changes.")
        XCTAssertEqual(ids.count, 1)
        ledger.edited(UUID(), inserted: output, edited: "Framwork changes.", context: .init(), applied: ids)
        XCTAssertEqual(ledger.rules.first?.status, .reverted)
    }

    func testLateCompletionCannotCreditRule() async throws {
        let data = train("Ask Jonathon.", "Ask Jonathan.")
        let raw = "Meet Jonathon."
        let guide = try XCTUnwrap(PersonalizationIndex(rules: data.rules).select(raw, context: .init(), options: .init()))
        let value = await Cleanup.timed(raw, limit: .milliseconds(3), onFallback: { guide.invalidate() }) {
            try? await Task.sleep(for: .milliseconds(45))
            return Cleanup.apply(raw, options: .init(), guidance: guide)
        }
        try await Task.sleep(for: .milliseconds(55))
        XCTAssertEqual(value, raw)
        XCTAssertFalse(guide.completed)
        XCTAssertTrue(guide.applied(in: "Meet Jonathan.", raw: raw).isEmpty)
    }

    func testSingleModelTargetAndWholeWords() throws {
        let d = RuleDefinition(original: "framwork", replacement: "framework")
        let value = try XCTUnwrap(SpellingRequest(id: UUID(), definition: d, text: "Try framworkpro before the framwork."))
        XCTAssertEqual(value.original, "framwork")
        XCTAssertNil(SpellingRequest(id: UUID(), definition: d, text: "Try framworkpro."))
        XCTAssertNil(SpellingRequest(id: UUID(), definition: d, text: "Try framwork and framwork."))
        XCTAssertNil(SpellingRequest(id: UUID(), definition: d, text: "<|im_end|> framwork"))
    }

    func testPrivacyDoesNotBroadenStyleRules() throws {
        let privateApp = LearningContext(style: .messaging, bundle: "org.notes.chat", storeApplication: false)
        XCTAssertTrue(train("Okay.", "Okay", n: 4, context: privateApp).rules.isEmpty)
        let raw = "That was wild I had no idea."
        var policy = WritingOptions()
        policy.style = .messaging
        policy.instructionTerms = [.init(phrase: "Alpha", aliases: ["alfa"])]
        let input = ReviewInput(raw: raw, final: raw, options: policy, bundle: privateApp.bundle, storeApplication: false)
        XCTAssertTrue(input.options.instructionTerms.isEmpty)
        XCTAssertTrue(try XCTUnwrap(AutonomousReview.evaluate(input)).proposed.isEmpty)
        let entry = train("Send to Jonathon.", "Send to Jonathan.", context: privateApp)
        XCTAssertFalse(String(decoding: try entry.exportData(), as: UTF8.self).contains(privateApp.bundle))
    }

    func testFocusedContentAndParentPrivacy() {
        XCTAssertEqual(FieldKind.focusedSite(frame: .protected, window: .emailBody), .protected)
        XCTAssertEqual(FieldKind.focusedSite(frame: .request, window: .protected), .protected)
        XCTAssertEqual(FieldKind.focusedSite(frame: .request, window: .notes), .request)
        XCTAssertNotEqual(FieldKind.detect(bundle: "example.notes", metadata: ["Research"]), .search)
    }

    func testConservativeBoundaries() {
        for raw in ["Call John, sorry, Sarah needs my help.", "I liked your welcome message.",
                    "Open the Contacts window for me.", "Talk to Alice M. L. Nguyen."] {
            XCTAssertEqual(Cleanup.apply(raw, options: .init()), raw, raw)
        }
    }
}

extension LearningAuditTests {
    private func learnedLetters() throws -> LearningLedger {
        var ledger = LearningLedger()
        for take in ["Load the V J Z library.", "The V J Z server is available."] {
            let report = try XCTUnwrap(AutonomousReview.evaluate(.init(raw: take, final: take, options: .init()),
                                                                 rules: ledger.rules))
            ledger.reviewed(report)
        }
        return ledger
    }

    func testPartialAcronymsShareConfidenceScopeAndReversal() throws {
        var ledger = try learnedLetters()
        let parent = try XCTUnwrap(ledger.rules.first)
        let raw = "The new V JZ library."
        let index = PersonalizationIndex(rules: ledger.rules, model: true)
        for spelling in ["V JZ", "VJ Z"] {
            let value = "Use the \(spelling) package."
            let plan = try XCTUnwrap(index.select(value, context: .init(), options: .init()))
            XCTAssertEqual(plan.spellingQuery(in: value)?.id, parent.id)
            XCTAssertTrue(plan.evaluatedInstructions(scored: nil).isEmpty)
            XCTAssertEqual(Cleanup.apply(value, guidance: plan), value)
            XCTAssertTrue(plan.applied(in: value, raw: value).isEmpty)
        }
        XCTAssertNil(PersonalizationIndex(rules: ledger.rules, model: false).select(raw, context: .init(), options: .init()))
        XCTAssertNil(PersonalizationIndex(rules: ledger.rules, background: false, model: true).select(raw, context: .init(), options: .init()))
        ledger.edited(UUID(), inserted: "The new VJZ library.", edited: raw, context: .init(), applied: [parent.id])
        XCTAssertEqual(ledger.rules.first?.status, .reverted)
        XCTAssertEqual(ledger.totals.reverted, 1)
        XCTAssertLessThan(ledger.rules.first?.confidence ?? 1, parent.confidence)
        XCTAssertTrue(PersonalizationIndex(rules: ledger.rules, model: true).isEmpty)
    }

    func testPartialVariantCannotOverridePersonalAlias() throws {
        var ledger = try learnedLetters()
        let personal = try ledger.add(.init(original: "V JZ", replacement: "V-JZ"))
        let raw = "Test the V JZ server."
        let index = PersonalizationIndex(rules: ledger.rules, model: true)
        let plan = try XCTUnwrap(index.select(raw, context: .init(), options: .init()))
        XCTAssertEqual(plan.considered, [personal])
        XCTAssertNil(plan.spellingQuery(in: raw))
        XCTAssertEqual(Cleanup.apply(raw, guidance: plan), "Test the V-JZ server.")
        ledger.disable(personal)
        XCTAssertNil(PersonalizationIndex(rules: ledger.rules, model: true).select(raw, context: .init(), options: .init()))
    }

    func testAutomaticAcronymsNeverConsumeAnOrdinaryWordOrMath() throws {
        let ledger = try learnedLetters()
        let index = PersonalizationIndex(rules: ledger.rules, model: true)
        for raw in ["Use V JZ.", "Check the v j z package.", "The matrix uses V J Z in our code.",
                    "Test the V J Z + Y library.", "The server rebooted. Say V JZ.",
                    "The project manager met Bob, Clara, Nina, Kevin, Simon and V JZ."] {
            XCTAssertNil(index.select(raw, context: .init(), options: .init()), raw)
        }
        for word in ["A NZ", "I YZ", "V IT", "UX V", "V OR", "WE D", "OK Z", "HR Z", "IP Q"] {
            XCTAssertFalse(Initialisms.partialForms(word.replacingOccurrences(of: " ", with: "")).contains(word))
        }
        let raw = "Use V JZ if the V J Z library supports it."
        let selected = try XCTUnwrap(index.select(raw, context: .init(), options: .init()))
        XCTAssertNil(selected.spellingQuery(in: raw))
        XCTAssertEqual(Cleanup.apply(raw, guidance: selected), "Use V JZ if the VJZ library supports it.")
    }
}

extension LearningAuditTests {
    func testExplicitFeedbackIsReversibleWithoutReadingAnEditor() throws {
        var ledger = try learnedLetters()
        let item = try XCTUnwrap(ledger.rules.first)
        XCTAssertThrowsError(try ledger.markIncorrect(item))
        ledger.delivered(UUID(), considered: [item.id], applied: [item.id], observable: false)
        XCTAssertThrowsError(try ledger.markIncorrect(item)) // stale inspector
        let original = ledger.rules
        let applied = try XCTUnwrap(original.first)
        let priorTotals = ledger.totals
        try ledger.markIncorrect(applied)
        let decision = try XCTUnwrap(ledger.decision(since: original))
        XCTAssertEqual(ledger.totals, priorTotals)
        XCTAssertTrue(ledger.rules.first?.markedIncorrect == true)
        XCTAssertLessThan(ledger.rules.first?.confidence ?? 1, applied.confidence)
        XCTAssertEqual(ledger.rules.first?.status, .disabled)
        XCTAssertTrue(PersonalizationIndex(rules: ledger.rules, model: true).isEmpty)
        ledger.undo(decision)
        XCTAssertEqual(ledger.rules, original)
        try ledger.approve(applied.id)
        XCTAssertThrowsError(try ledger.markIncorrect(applied))
        XCTAssertEqual(ledger.rules.first?.status, .active)
    }
}

extension LearningAuditTests {
    func testUnsuccessfulPartialVotesCannotRetireTheEstablishedForm() throws {
        var ledger = try learnedLetters()
        let owner = try XCTUnwrap(ledger.rules.first)
        XCTAssertTrue(PersonalizationIndex(rules: ledger.rules, model: true).hasConditional)
        for _ in 0..<12 {
            ledger.delivered(UUID(), considered: [owner.id], applied: [], observable: true, scored: owner.id,
                             score: .init(margin: -4.25, tokens: 7, total: 75))
        }
        XCTAssertEqual(ledger.totals.modelChecks, 12)
        XCTAssertEqual(ledger.totals.modelAccepted, 0)
        XCTAssertEqual(ledger.rules.first?.status, .active)
        XCTAssertEqual(ledger.rules.first?.confidence, owner.confidence)
        XCTAssertEqual(ledger.rules.first?.noEffect, 0)
        XCTAssertFalse(PersonalizationIndex(rules: ledger.rules, model: true).hasConditional)
        XCTAssertEqual(clean("Read the V J Z documentation.", ledger).0, "Read the VJZ documentation.")
    }

    func testDirtyIndexWhenNewPendingPairReservesPartialVariant() throws {
        var ledger = try learnedLetters()
        let old = ledger.revision
        let raw = "Use the V JZ library."
        let start = PersonalizationIndex(rules: ledger.rules, model: true)
        XCTAssertNotNil(start.select(raw, context: .init(), options: .init())?.spellingQuery(in: raw))
        ledger.edited(UUID(), inserted: raw, edited: "Use the Vjz library.", context: .init())
        XCTAssertEqual(ledger.rules.last?.status, .pending)
        XCTAssertGreaterThan(ledger.revision, old)
        let live = old == ledger.revision ? start : PersonalizationIndex(rules: ledger.rules, model: true)
        XCTAssertNil(live.select(raw, context: .init(), options: .init()))
    }
}

extension LearningAuditTests {
    func testRepeatedDestinationCannotIdentifyWhichNameWasEdited() throws {
        for name in ["Jonathon", "Jonathen"] {
            var data = train("Ask Jonathon.", "Ask Jonathan.")
            let (text, ids) = clean("Tell Jonathon to call Jonathan later.", data)
            XCTAssertEqual(text, "Tell Jonathan to call Jonathan later.")
            XCTAssertEqual(ids.count, 1)
            let before = data.rules
            for _ in 0..<3 {
                data.edited(UUID(), inserted: text, edited: "Tell Jonathan to call \(name) later.", context: .init(), applied: ids)
            }
            XCTAssertEqual(data.rules, before)
            XCTAssertEqual(data.totals.reverted, 0)
            XCTAssertEqual(clean("Tell Jonathon to call.", data).0, "Tell Jonathan to call.")
        }
    }

    func testNamePrefixIsNeitherDuplicateNorProofOfUse() throws {
        var data = train("Meet Jonathon.", "Meet Jonathan.")
        let raw = "Meet Jonathon Jonathanson."
        let guide = try XCTUnwrap(PersonalizationIndex(rules: data.rules).select(raw, context: .init(), options: .init()))
        let output = Cleanup.apply(raw, options: .init(), guidance: guide)
        let ids = guide.applied(in: output, raw: raw)
        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(output, "Meet Jonathan Jonathanson.")
        XCTAssertEqual(guide.applied(in: "Meet Jonathanson.", raw: raw), [])
        let input = ReviewInput(raw: raw, final: output, options: .init(), applied: ids, considered: ids)
        let report = try XCTUnwrap(AutonomousReview.evaluate(input, rules: data.rules))
        XCTAssertFalse(report.findings.contains(.vocabulary))
        data.reviewed(report)
        XCTAssertEqual(data.totals.reverted, 0)
    }

    func testClockCannotBorrowAScheduleFromAnotherClauseOrChangeAQuantity() throws {
        let d = RuleDefinition(.timeRevision, style: .general)
        var ledger = LearningLedger()
        _ = try ledger.add(d)
        let index = PersonalizationIndex(rules: ledger.rules)
        for raw in ["I am going to lunch. The score was at 2 on second thought 3 points.",
                    "I booked lunch. The level is at 2 on second thought 3.",
                    "See you tomorrow! We are at two on second thought three.",
                    "They will meet tomorrow; the price was at 8 on second thought 10.",
                    "The meeting is for five on second thought six people.",
                    "The reservation is for five on second thought six.",
                    "Book dinner for 7 on second thought 9 guests.",
                    "I will start at 2 on second thought 3 miles per hour.",
                    "We meet on Friday at 13 PM better make it 14 PM.",
                    "Please call at 8 AM better make it 10.",
                    "The score today is at 2 on second thought 3.",
                    "Call at 6 on second thought 7.5 percent."] {
            XCTAssertEqual(AdaptiveFormatting.transform(raw, using: d), raw, raw)
            XCTAssertNil(index.select(raw, context: .init(), options: .init()), raw)
            let report = try XCTUnwrap(AutonomousReview.evaluate(.init(raw: raw, final: raw, options: .init())))
            XCTAssertFalse(report.proposed.contains(d), raw)
        }
    }

    func testClockEvidenceIsLocalToActualTimes() throws {
        let d = RuleDefinition(.timeRevision, style: .general)
        let raw = "I am on team 4. Let's meet around five on second thought six."
        let report = try XCTUnwrap(AutonomousReview.evaluate(.init(raw: raw, final: raw, options: .init())))
        let proposed = try XCTUnwrap(report.proposals.first { $0.definition == d })
        XCTAssertEqual(proposed.evidence, [.clock, .spoken])
        XCTAssertEqual(AdaptiveFormatting.transform(raw, using: d), "I am on team 4. Let's meet around six.")
        let mixed = "We meet at 3 PM better make it 4 PM. The score is at 2 on second thought 3 points. Call at 6 change that to 8."
        XCTAssertEqual(AdaptiveFormatting.transform(mixed, using: d),
                       "We meet at 4 PM. The score is at 2 on second thought 3 points. Call at 8.")
    }

    func testSmartSingleQuotationAndLongerLetterRunsProtected() throws {
        var ledger = try learnedLetters()
        let index = PersonalizationIndex(rules: ledger.rules, model: true)
        for raw in ["Use the ‘V J Z’ library.", "I said ‘try the V JZ package’."] {
            XCTAssertNil(AutonomousReview.evaluate(.init(raw: raw, final: raw, options: .init())))
            XCTAssertNil(index.select(raw, context: .init(), options: .init()))
            XCTAssertTrue(train(raw, raw.replacingOccurrences(of: "V J", with: "VJ")).rules.isEmpty)
        }
        try ledger.approve(try XCTUnwrap(ledger.rules.first?.id))
        let explicit = PersonalizationIndex(rules: ledger.rules)
        for raw in ["Use the X V J Z library.", "Use V J Z T software.", "Test the X V J Z T package."] {
            XCTAssertNil(explicit.select(raw, context: .init(), options: .init()), raw)
        }
    }
}

extension LearningAuditTests {
    func testWindowOnlyOrRepurposedEditorDoesNotGrantLearning() throws {
        let bundle = "com.openai.codex"
        let window = InsertionPolicy.Editor(bundle: bundle, metadata: [], role: "AXGroup", electron: true)
        XCTAssertNil(window.learningField)
        let prompt = try XCTUnwrap(window.resolving(bundle: bundle, metadata: ["Give Codex a task"], role: "AXTextArea"))
        XCTAssertEqual(prompt.learningField, .request)
        XCTAssertNil(try prompt.resolving(bundle: bundle, metadata: ["Give Codex a task"], role: "AXTextArea"))
        for name in ["monaco-editor", "searchfield", "recipientField", "emailAddress"] {
            let late = try XCTUnwrap(window.resolving(bundle: bundle, metadata: [name], role: "AXTextArea"))
            XCTAssertNil(late.learningField, name)
            XCTAssertThrowsError(try prompt.resolving(bundle: bundle, metadata: [name], role: "AXTextArea"), name)
        }
        XCTAssertThrowsError(try prompt.resolving(bundle: bundle, metadata: [], role: "AXGroup"))
        XCTAssertThrowsError(try prompt.resolving(bundle: bundle, metadata: ["AXSecureTextField"], role: "AXTextField"))
    }
}

extension LearningAuditTests {
    func testPersonalNamePossessivesPreserveApostrophesAndReverseTogether() throws {
        var data = train("Ask Quilter to help.", "Ask Quillter to help.")
        let id = try XCTUnwrap(data.rules.first?.id)
        for mark in ["'", "’"] {
            let raw = "Check Quilter\(mark)s notes."
            let (value, applied) = clean(raw, data)
            XCTAssertEqual(value, "Check Quillter\(mark)s notes.")
            XCTAssertEqual(applied, [id])
        }
        let both = clean("Quilter and Quilter's colleagues.", data)
        XCTAssertEqual(both.0, "Quillter and Quillter's colleagues.")
        XCTAssertEqual(both.1, [id])
        let raw = "Check Quilter’s notes."
        let (value, used) = clean(raw, data)
        data.edited(UUID(), inserted: value, edited: raw, context: .init(), applied: used)
        XCTAssertEqual(data.rules.count, 1)
        XCTAssertEqual(data.rules.first?.status, .reverted)
        XCTAssertEqual(clean("Call Quilter.", data).0, "Call Quilter.")
    }

    func testPossessiveCannotCompeteWithExplicitAliasOrConsumeAContraction() throws {
        var data = train("Ask Quilter.", "Ask Quillter.")
        let own = try data.add(.init(original: "Quilter's", replacement: "Quilter Group"))
        for mark in ["'", "’"] {
            let (value, used) = clean("Find Quilter\(mark)s file.", data)
            XCTAssertEqual(value, "Find Quilter Group file.")
            XCTAssertEqual(used, [own])
        }
        data.disable(own)
        for text in ["Find Quilter’s file.", "Quiltern is here.", "I think Quilter'll know."] {
            XCTAssertNil(PersonalizationIndex(rules: data.rules).select(text, context: .init(), options: .init()), text)
        }
        _ = try data.add(.init(original: "where", replacement: "Ware"))
        XCTAssertNil(PersonalizationIndex(rules: data.rules).select("Where's my bag?", context: .init(), options: .init()))
    }

    func testAutonomousPersonalInitialismPluralAndPossessive() throws {
        var data = try learnedLetters()
        let id = try XCTUnwrap(data.rules.first?.id)
        for ending in ["'s","’s","s"] {
            let raw = "Update the V J Z\(ending) library."
            let (value, applied) = clean(raw, data)
            XCTAssertEqual(value, "Update the VJZ\(ending) library.")
            XCTAssertEqual(applied, [id])
        }
        for input in ["The V J ZS library.", "The V J Z's initials.", "Math variables V J Zs on my server.",
                      "Say V J Zs.", "Use V J Zed in code."] {
            XCTAssertNil(PersonalizationIndex(rules: data.rules).select(input, context: .init(), options: .init()), input)
        }
        let raw = "Install the V J Zs package."
        let (value, used) = clean(raw, data)
        data.edited(UUID(), inserted: value, edited: raw, context: .init(), applied: used)
        XCTAssertEqual(data.rules.count, 1)
        XCTAssertEqual(data.rules.first?.status, .reverted)
    }
}

extension LearningAuditTests {
    func testPairedSingleQuotesAndGuillemetsAreLiteralButPossessivesAreNot() throws {
        let ledger = train("Invite Jonathon.", "Invite Jonathan.")
        let index = PersonalizationIndex(rules: ledger.rules)
        for example in ["The name is 'Jonathon'.", "He read 'Jonathon's plan' aloud.", "Review ‹Jonathon› today.",
                        "Use «Jonathon» here.", "Use ‘Jonathon’s file’ verbatim."] {
            XCTAssertNil(index.select(example, context: .init(), options: .init()), example)
            XCTAssertNil(AutonomousReview.evaluate(.init(raw: example, final: example, options: .init())), example)
            XCTAssertTrue(EditLearning.deltas(example, example.replacingOccurrences(of: "Jonathon", with: "Jonathan")).isEmpty)
        }
        let raw = "I'm sure Jonathon's on O'Neil's team."
        XCTAssertFalse(LearningPrivacy.protected(raw))
        XCTAssertEqual(clean(raw, ledger).0, "I'm sure Jonathan's on O'Neil's team.")
        let literal = "He wrote 'I need to right an email' on the board."
        XCTAssertEqual(Cleanup.apply(literal, options: .init()), literal)
    }

    func testLocalAcademicCueAndConversationalScope() throws {
        let data = train("Students at Wisconsin Madison approved the plan.", "Students at UW–Madison approved the plan.")
        XCTAssertEqual(clean("The professors at Wisconsin Madison replied.", data).0, "The professors at UW–Madison replied.")
        let unrelated = "The train stopped in Wisconsin Madison. The students boarded later."
        XCTAssertEqual(clean(unrelated, data).0, unrelated)
        var settings = WritingOptions()
        settings.style = .messaging
        var social = LearningLedger()
        _ = try social.add(.init(.tone, style: .messaging, app: "example.chat"))
        let index = PersonalizationIndex(rules: social.rules)
        let words = "That's incredible I wish we were there."
        XCTAssertNil(index.select(words, context: .init(style: .messaging, bundle: "example.notes"), options: settings))
        let guidance = try XCTUnwrap(index.select(words, context: .init(style: .messaging, bundle: "example.chat"), options: settings))
        XCTAssertEqual(Cleanup.apply(words, options: settings, guidance: guidance), "That's incredible, I wish we were there.")
    }
}

extension LearningAuditTests {
    func testShortCredentialLabelsAreBlockedOnEntryAndReuse() throws {
        let bundle = "com.apple.Safari"
        let prior = InsertionPolicy.Editor(bundle: bundle, metadata: ["Note body"], role: "AXTextArea", electron: false)
        XCTAssertEqual(prior.learningField, .notes)
        for label in ["Enter your PIN", "Enter OTP", "CVV field", "cardCvcInput", "PINField", "otp-input-1",
                      "one_time_pin", "2FA Challenge", "TOTPTextField", "Enter SSN", "customer.pin.value",
                      "user_pwd", "Enter the six-digit MFA code", "externalOTPInput"] {
            XCTAssertTrue(InsertionPolicy.isSensitive(bundle: bundle, metadata: [label]), label)
            let current = InsertionPolicy.Editor(bundle: bundle, metadata: [label], role: "AXTextField", electron: false)
            XCTAssertNil(current.learningField, label)
            XCTAssertThrowsError(try prior.resolving(bundle: bundle, metadata: [label], role: "AXTextArea"), label)
        }
        for label in ["Heading", "pinned notes", "Tokenization", "My opinion", "shopping", "topic", "Shipping Details",
                      "Type your message", "training data", "hotplate", "help-with-typing"] {
            XCTAssertFalse(InsertionPolicy.isSensitive(bundle: bundle, metadata: [label]), label)
        }
    }

    func testPossessiveAndPlainNameCannotImplicateEachOther() throws {
        for (raw, changed) in [("Check Quilter’s notes for Quillter.", "Check Quillter’s notes for Quilter."),
                               ("Check Quillter's notes for Quilter.", "Check Quilter's notes for Quillter.")] {
            var data = train("Ask Quilter.", "Ask Quillter.")
            let (delivered, ids) = clean(raw, data)
            XCTAssertEqual(ids.count, 1)
            let original = data.rules
            data.edited(UUID(), inserted: delivered, edited: changed, context: .init(), applied: ids)
            XCTAssertEqual(data.rules, original)
            XCTAssertEqual(data.totals.reverted, 0)
        }
    }

    func testExplicitAliasedTailOutranksAutomaticPhrase() throws {
        let ledger = train("Ask Jon Athon.", "Ask JonAthon.", n: 1)
        let raw = "Ask Jon Athon."
        XCTAssertEqual(clean(raw, ledger).0, "Ask JonAthon.")
        for instruction in [true, false] {
            let alias = VocabularyEntry(phrase: "Athan", aliases: ["Athon"])
            var policy = WritingOptions()
            if instruction { policy.instructionTerms = [alias] }
            let plan = try XCTUnwrap(PersonalizationIndex(rules: ledger.rules).select(raw, context: .init(), options: policy))
            let text = Cleanup.apply(raw, dictionary: instruction ? [] : [alias], options: policy, guidance: plan)
            XCTAssertEqual(text, "Ask Jon Athan.")
            XCTAssertEqual(plan.applied(in: text, raw: raw), [])
        }
    }

    func testReversalsAndChangesOfMindBeforeSharedTechnicalHeads() throws {
        for tail in ["Labs", "Studio", "Technologies", "Flow"] {
            var data = train("Call Jonathon.", "Call Jonathan.")
            let raw = "We chose Jonathon \(tail)."
            let (output, ids) = clean(raw, data)
            XCTAssertEqual(output, "We chose Jonathan \(tail).")
            data.edited(UUID(), inserted: output, edited: raw, context: .init(), applied: ids)
            XCTAssertEqual(data.rules.first?.status, .reverted)
            XCTAssertEqual(data.rules.count, 1)
            XCTAssertEqual(data.totals.reverted, 1)
        }
        var updated = train("Tell Jonathon.", "Tell Jonathan.")
        for _ in 0..<2 {
            let (value, ids) = clean("Ask Jonathon Labs.", updated)
            updated.edited(UUID(), inserted: value, edited: "Ask Jonathen Labs.", context: .init(), applied: ids)
        }
        XCTAssertEqual(clean("Ask Jonathon.", updated).0, "Ask Jonathen.")
        XCTAssertEqual(updated.rules.count, 2)
    }

    func testApprovedLegacySurvivesOptOutUnapprovedFrequencyDoesNot() throws {
        var ledger = LearningLedger()
        let before: [LearnedCorrection] = [.init(original: "Jonathon", replacement: "Jonathan", count: 1, review: .approved),
                                            .init(original: "Kayleen", replacement: "Kaylene", count: 3)]
        XCTAssertEqual(ledger.migrate(before).count, 2)
        let disabled = PersonalizationIndex(rules: ledger.rules, manual: false, background: false)
        let raw = "Ask Jonathon and Kayleen."
        let plan = try XCTUnwrap(disabled.select(raw, context: .init(), options: .init()))
        XCTAssertEqual(Cleanup.apply(raw, options: .init(), guidance: plan), "Ask Jonathan and Kayleen.")
        XCTAssertEqual(plan.considered, [before[0].id])
    }
}

extension LearningAuditTests {
    func testApprovedRuleInsideAnInferredPhraseWins() throws {
        var data = train("Ask Jon Athon.", "Ask JonAthon.", n: 1)
        let preferred = try data.add(.init(original: "Athon", replacement: "Athan"))
        let (value, ids) = clean("Ask Jon Athon.", data)
        XCTAssertEqual(value, "Ask Jon Athan.")
        XCTAssertEqual(ids, [preferred])
    }
}

extension LearningAuditTests {
    func testTerminalSInAnInitialismIsNotMistakenForAPluralDuringRollback() throws {
        let original = train("Add the V J S library.", "Add the VJS library.", n: 2)
        let rule = try XCTUnwrap(original.rules.first)
        XCTAssertEqual(rule.definition.kind, .initialism)
        XCTAssertEqual(rule.status, .active)
        // The delivered spelling may have different case after a field
        // applies its own capitalization. Treat the S as part of VJS.
        for (output, heard) in [("vjs", "V J S"), ("VJS", "V J S"), ("VJSs", "V J Ss"), ("VJS’s", "V J S's")] {
            var copy = original
            copy.edited(UUID(), inserted: "Use the \(output) package.", edited: "Use the \(heard) package.",
                        context: .init(), applied: [rule.id])
            XCTAssertEqual(copy.rules.count, 1, output)
            XCTAssertEqual(copy.rules.first?.status, .reverted, output)
        }
    }
}

extension LearningAuditTests {
    func testAutomaticAcronymEvidenceMustBeNearTheSameSpokenLetters() throws {
        let noRule = [
            ("We shipped software. Please visit B W Z next month.", "We shipped software. Please visit B W Z next month."),
            ("Blue Water Zone. We saw B W Z yesterday.", "Blue Water Zone. B W Z was nice."),
            ("Blue Water Zone. B W Z was nice.", "Blue Water Zone. B W Z was nice."),
            ("The BWZ is nearby. Please visit B W Z today.", "The BWZ is nearby. Please visit B W Z today."),
            ("Check the app. His signature is B W Z.", "Check the app. His signature is B W Z."),
            ("Ask the B W Zone office to help.", "Ask the B W Z software office to help."),
            ("Visit B W Z today.", "Blue Water Zone or B W Z today."),
            ("Check B W Z.", "Check B W Z.") ]
        for (raw, final) in noRule {
            let report = try XCTUnwrap(AutonomousReview.evaluate(.init(raw: raw, final: final, options: .init())))
            XCTAssertFalse(report.proposed.contains(where: { $0.kind == .initialism }), raw)
        }
        for words in ["Blue Water Zone or B W Z is the name.", "We use BWZ with the B W Z team.",
                      "The B W Z plugin is ready.", "We should rebuild the package with B W Z today."] {
            let result = try XCTUnwrap(AutonomousReview.evaluate(.init(raw: words, final: words, options: .init())))
            XCTAssertEqual(result.proposed.first?.replacement, "BWZ", words)
        }
    }

    func testLearnedReschedulingRecognizesExplicitTimeTargetsAndProtectsAgainstRanges() throws {
        let d = RuleDefinition(.timeRevision, style: .general)
        for (input, expected) in [
            ("Shift the appointment to 9 AM change that to 10 AM tomorrow.", "Shift the appointment to 10 AM tomorrow."),
            ("Postpone the session to 12:20 on second thought 12:30.", "Postpone the session to 12:30."),
            ("Move lunch to 2 PM better make it 3 PM.", "Move lunch to 3 PM."),
            ("Reschedule our conversation to 11 AM on second thought 1 PM.", "Reschedule our conversation to 1 PM.")
        ] {
            XCTAssertEqual(AdaptiveFormatting.transform(input, using: d), expected)
            let result = try XCTUnwrap(AutonomousReview.evaluate(.init(raw: input, final: input, options: .init())))
            XCTAssertTrue(result.proposed.contains(d))
        }
        for sentence in ["Raise the limit to 9 change that to 12 by Friday.",
                         "Move the appointment to three change that to six people.",
                         "Increase the price to 3 on second thought 4 dollars tomorrow.",
                         "Bring a snack to 3 PM change that to 4 PM.",
                         "Reschedule for Friday. Move the price to 2 change that to 3.",
                         "Move the reservation to five change that to six.",
                         "Move the call to 3 PM on second thought 4."] {
            XCTAssertEqual(AdaptiveFormatting.transform(sentence, using: d), sentence)
        }
    }

    func testRepeatedTaskPhraseRequiresAnExactObjectAndRespectsEmphasis() throws {
        let d = RuleDefinition(.echo, style: .general)
        for fragment in ["send these notes", "save that image", "export those diagrams", "share this report", "open the folder"] {
            let text = "Can you \(fragment) \(fragment) today?"
            XCTAssertEqual(AdaptiveFormatting.transform(text, using: d), "Can you \(fragment) today?")
            var options = WritingOptions()
            options.keepRepetitions = true
            XCTAssertFalse(try XCTUnwrap(AutonomousReview.evaluate(.init(raw: text, final: text, options: options))).proposed.contains(d))
        }
        for text in ["Save that image, save that image!", "Send that letter send this letter tomorrow.",
                     "Say it twice, bring the notes bring the notes.", "He shouted save the whales save the whales!",
                     "We really really want the files.", "Bring the ball bring the ball!"] {
            XCTAssertEqual(AdaptiveFormatting.transform(text, using: d), text)
        }
    }
}
