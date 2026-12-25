import XCTest
@testable import DictatorCore

final class AutonomousReviewTests: XCTestCase {
    let example = "We tested the Z Q F library today."
    let language = "I want the L L M to improve its understanding of contacts."
    let topic = "The library has new hours for the summer and students can now come early to use the space. In other news, the cafe reopened."
    let ordered = "To start check the files next test the build and to finish save the logs."

    func report(_ raw: String, final: String? = nil, style: WritingStyle = .general, cues: [SpeechCue] = [],
                id: UUID = UUID()) -> ReviewReport {
        var options = WritingOptions()
        options.style = style
        guard let value = AutonomousReview.evaluate(ReviewInput(id: id, raw: raw, final: final ?? raw, options: options, cues: cues))
        else { XCTFail("Unexpectedly rejected eligible synthetic text"); return ReviewReport(id: id) }
        return value
    }

    func trained() -> LearningLedger {
        var data = LearningLedger()
        data.reviewed(report(example))
        data.reviewed(report("The Z Q F project is ready."))
        return data
    }

    func run(_ raw: String, data: LearningLedger, options: WritingOptions = .init()) -> (String, CleanupGuidance?) {
        let guide = PersonalizationIndex(rules: data.rules).select(raw, context: .init(style: options.style), options: options)
        return (Cleanup.apply(raw, options: options, guidance: guide), guide)
    }

    func testFlagsAcronymAndMeaningSeparately() {
        let result = report(language)
        XCTAssertTrue(result.findings.contains(.acronym))
        XCTAssertTrue(result.findings.contains(.recognition))
        XCTAssertTrue(result.proposed.contains { $0.kind == .context && $0.topic == .language })
    }

    func testNoNewIssueAfterCorrection() {
        let result = report(language, final: "I want the LLM to improve its understanding of context.")
        XCTAssertTrue(result.resolved.contains(.acronym))
        XCTAssertTrue(result.resolved.contains(.recognition))
        XCTAssertTrue(result.proposed.isEmpty)
    }

    func testNoApprovalBySelfAgreement() {
        var data = LearningLedger()
        for _ in 0..<20 { data.reviewed(report(language)) }
        let candidate = data.rules.first { $0.definition.kind == .context }
        XCTAssertEqual(candidate?.status, .pending)
        XCTAssertLessThan(candidate?.confidence ?? 1, 0.8)
    }

    func testExplicitExpansionAllowsOrthographicChange() {
        var data = LearningLedger()
        data.reviewed(report("Bright Valley Collective or B V C is the name."))
        XCTAssertEqual(data.rules.first?.status, .active)
    }

    func testIndependentCompactEvidence() {
        var data = LearningLedger()
        data.reviewed(report("We use RYZ with the R Y Z team."))
        XCTAssertEqual(data.rules.first?.status, .active)
    }

    func testUnknownRunWithoutEvidenceIsNotARule() {
        XCTAssertTrue(report("We saw the R T V yesterday.").proposed.isEmpty)
    }

    func testOneWeakObservationWaits() {
        var data = LearningLedger()
        data.reviewed(report(example))
        XCTAssertEqual(data.rules.first?.status, .pending)
    }

    func testLowConfidenceDoesNotPromote() {
        var data = LearningLedger()
        for _ in 0..<5 {
            data.reviewed(report(example, cues: [.init(offset: 14, length: 5, confidence: 0.2)]))
        }
        XCTAssertEqual(data.rules.first?.status, .pending)
    }

    func testDuplicateReviewIsIdempotent() {
        var data = LearningLedger()
        let one = report(example)
        for _ in 0..<12 { data.reviewed(one) }
        XCTAssertEqual(data.totals.reviewed, 1)
        XCTAssertEqual(data.rules.first?.observations, 1)
    }

    func testLearningChangesHeldOutTake() {
        let test = "Use Z Q F with our software."
        XCTAssertEqual(run(test, data: trained()).0, "Use ZQF with our software.")
    }

    func testDoesNotExpandOutsideItsDomain() {
        let data = trained()
        XCTAssertEqual(run("Walk past Z Q F tomorrow.", data: data).0, "Walk past Z Q F tomorrow.")
        XCTAssertNil(run("Open the W Q F project.", data: data).1)
    }

    func testRelevantRulesOnly() {
        let data = trained()
        let (_, guide) = run("Build Z Q F today.", data: data)
        XCTAssertEqual(guide?.considered, data.rules.map(\.id))
        XCTAssertNil(run("Build the app.", data: data).1)
    }

    func testTimingRevisionNeedsMultipleKindsOfEvidence() {
        var data = LearningLedger()
        for _ in 0..<4 { data.reviewed(report("Start the meeting at 3 PM on second thought 4 PM.")) }
        XCTAssertEqual(data.rules.first?.status, .pending)
        data.reviewed(report("Start lunch at one on second thought two."))
        XCTAssertEqual(data.rules.first?.status, .active)
        XCTAssertEqual(run("Call at 7 PM on second thought 9 PM tomorrow.", data: data).0, "Call at 9 PM tomorrow.")
    }

    func testClockNoCueNoInference() { XCTAssertTrue(report("I scored at 8 on second thought 9 points.").proposed.isEmpty) }

    func testTimePolicyRejectsUnmarkedChangeOfPeriod() {
        let example = "Call at 2 PM on second thought 4."
        XCTAssertEqual(AdaptiveFormatting.transform(example, using: .init(.timeRevision)), example)
    }

    func testListCandidatePassesPositiveAndNegativeControls() {
        let result = report(ordered)
        XCTAssertTrue(result.proposed.contains { $0.kind == .instructions })
        XCTAssertTrue(result.proposed.allSatisfy(RuleValidation.passes))
    }

    func testListInfluencesNewSteps() {
        var data = LearningLedger()
        data.reviewed(report(ordered))
        data.reviewed(report("To begin inspect the plan then make the edits to finish review the changes."))
        XCTAssertEqual(run("To begin test the app next check the logs and to finish send the report.", data: data).0,
                       "1. Test the app.\n2. Check the logs.\n3. Send the report.")
    }

    func testLearnedStepsApplyOutsideSoftwareInstructions() {
        var data = LearningLedger()
        data.reviewed(report(ordered))
        data.reviewed(report("To begin inspect the plan then make the edits to finish review the changes."))
        let directions = [
            ("To begin wash the pears then slice them and to finish add the sugar.",
             "1. Wash the pears.\n2. Slice them.\n3. Add the sugar."),
            ("To start peel the onions next chop them and to finish stir in the salt.",
             "1. Peel the onions.\n2. Chop them.\n3. Stir in the salt."),
            ("To start label the tubes then filter the sample and to finish seal the container.",
             "1. Label the tubes.\n2. Filter the sample.\n3. Seal the container.")
        ]
        for (raw, expected) in directions {
            let (result, guide) = run(raw, data: data)
            XCTAssertEqual(result, expected, raw)
            XCTAssertEqual(guide?.applied(in: result, raw: raw).count, 1, raw)
            XCTAssertEqual(run(result, data: data).0, result)
        }
        for control in [
            "To begin I peeled the onions then I sliced them and to finish I made a salad.",
            "To begin a new recipe then start a blog and to finish college is a lot.",
            "To begin wash the fruit then slice it unless it is soft and to finish add sugar.",
            "To start a new chapter then open a book and to finish the job is a strange plan."
        ] {
            XCTAssertEqual(run(control, data: data).0, control)
        }
    }

    func testParagraphBoundaries() {
        var data = LearningLedger()
        data.reviewed(report(topic))
        data.reviewed(report(topic.replacingOccurrences(of: "library", with: "school")))
        XCTAssertEqual(data.rules.first?.status, .active)
        XCTAssertTrue(run(topic.replacingOccurrences(of: "cafe", with: "pool"), data: data).0.contains("\n\nIn other news"))
    }

    func testRespectLayoutDisabled() {
        var data = LearningLedger(), settings = WritingOptions()
        settings.autoLayout = false
        data.reviewed(report(topic))
        data.reviewed(report(topic))
        XCTAssertNil(run(topic, data: data, options: settings).1)
    }

    func testToneScoped() {
        var data = LearningLedger()
        data.reviewed(report("That's bonkers I had no idea.", style: .messaging))
        data.reviewed(report("That's wild I had no clue.", style: .messaging))
        XCTAssertEqual(data.rules.first?.status, .active)
        XCTAssertNil(run("That's wild I had no idea.", data: data).1)
    }

    func testLearnedToneKeepsAdverbsAndContractions() {
        var data = LearningLedger(), options = WritingOptions()
        options.style = .messaging
        data.reviewed(report("That's bonkers I had no idea.", style: .messaging))
        data.reviewed(report("That's wild I had no clue.", style: .messaging))
        for (raw, expected) in [
            ("That was awesome I still can't believe it.", "That was awesome, I still can't believe it."),
            ("That's cool we already have tickets.", "That's cool, we already have tickets."),
            ("That sounds incredible you really don’t need to bring anything!",
             "That sounds incredible, you really don’t need to bring anything!")
        ] {
            let (result, guide) = run(raw, data: data, options: options)
            XCTAssertEqual(result, expected, raw)
            XCTAssertEqual(guide?.applied(in: result, raw: raw).count, 1, raw)
            XCTAssertEqual(run(result, data: data, options: options).0, result)
            XCTAssertEqual(run(raw, data: data).0, raw)
        }
        for control in ["That was awesome enough for me.", "That sounds cool to me.",
                        "He said “That was unreal I still can’t believe it.”", "That was unreal, I still can’t believe it."] {
            XCTAssertEqual(run(control, data: data, options: options).0, control)
        }
    }

    func testEchoChecksEmphasis() {
        XCTAssertTrue(report("I really really want that.").proposed.isEmpty)
        XCTAssertEqual(report("Please bring the notes bring the notes tomorrow.").proposed.first?.kind, .echo)
    }

    func testDetectsOmission() {
        let r = report("Do not change that setting.", final: "Do change that setting.")
        XCTAssertTrue(r.findings.isSuperset(of: [.omissions,.cleanup]))
        XCTAssertTrue(r.proposed.isEmpty)
    }

    func testFindsNewGrammarError() {
        XCTAssertTrue(report("We are ready.", final: "We is ready.").findings.isSuperset(of: [.cleanup,.grammar]))
    }

    func testDetectsOverFormalization() {
        let r = report("Got it.", final: "Dear colleague,\n\nI appreciate it.", style: .messaging)
        XCTAssertTrue(r.findings.isSuperset(of: [.style,.context]))
    }

    func testDoesNotTrustUnrelatedEdits() {
        var data = trained()
        let id = UUID()
        data.edited(id, inserted: "Use ZQF on Friday.", edited: "Use ZQF next week.", context: .init(), applied: data.rules.map(\.id))
        XCTAssertEqual(data.rules.first?.status, .active)
    }

    func testUserReversalSuspends() {
        var data = trained()
        let prior = data.rules[0]
        data.edited(UUID(), inserted: "Use ZQF software.", edited: "Use Z Q F software.", context: .init(), applied: [prior.id])
        XCTAssertEqual(data.rules.first?.status, .reverted)
        XCTAssertLessThan(data.rules[0].confidence, prior.confidence)
        XCTAssertEqual(data.totals.reverted, 1)
        XCTAssertNil(run(example, data: data).1)
    }

    func testReversalRequiresExplicitReactivation() {
        var data = trained()
        data.edited(UUID(), inserted: "Use ZQF software.", edited: "Use Z Q F software.", context: .init(), applied: data.rules.map(\.id))
        for _ in 0..<8 { data.reviewed(report(example)) }
        XCTAssertEqual(data.rules.first?.status, .reverted)
    }

    func testRejectionSurvivesReview() {
        var data = trained()
        data.disable(data.rules[0].id)
        data.reviewed(report(example))
        XCTAssertEqual(data.rules.first?.status, .disabled)
    }

    func testPromoteAndEdit() throws {
        var data = LearningLedger()
        data.reviewed(report(example))
        let key = data.rules[0].id
        try data.approve(key, edit: .init(original: "Z Q F", replacement: "ZqF"))
        XCTAssertEqual(run("Build Z Q F now.", data: data).0, "Build ZqF now.")
        XCTAssertTrue(data.rules[0].explicit)
    }

    func testRestoreDecision() {
        var data = trained()
        let before = data.rules
        data.disable(before[0].id)
        guard let decision = data.decision(since: before) else { return XCTFail("Missing undo") }
        data.undo(decision)
        XCTAssertEqual(data.rules, before)
    }

    func testPersonalRulesSurviveResets() throws {
        var data = trained()
        try data.add(.init(original: "Emilie", replacement: "Emily"))
        data.resetReviews()
        data.resetVocabulary()
        XCTAssertEqual(data.rules.count, 1)
        XCTAssertEqual(data.rules.first?.definition.replacement, "Emily")
    }

    func testUsageRequiresActualChange() {
        var data = trained()
        let ids = data.rules.map(\.id)
        data.delivered(UUID(), considered: ids, applied: [], observable: false)
        XCTAssertEqual(data.rules[0].applications, 0)
        XCTAssertEqual(data.rules[0].checks, 1)
    }

    func testUseNeverCountsAsProof() {
        var data = trained()
        let before = data.rules[0]
        for _ in 0..<50 { data.delivered(UUID(), considered: [before.id], applied: [before.id], observable: true) }
        XCTAssertEqual(before.confidence, data.rules[0].confidence)
        XCTAssertEqual(data.totals.confirmed, 0)
        XCTAssertEqual(data.totals.uses, 50)
    }


    func testDeliveryDuplicates() {
        var data = trained()
        let ids = data.rules.map(\.id), take = UUID()
        for _ in 0..<5 { data.delivered(take, considered: ids, applied: ids, observable: true) }
        XCTAssertEqual(data.rules[0].applications, 1)
        XCTAssertEqual(data.totals.deliveries, 1)
    }

    func testRetiresIneffectiveRule() {
        var data = trained()
        let ids = data.rules.map(\.id)
        for _ in 0..<12 { data.delivered(UUID(), considered: ids, applied: [], observable: true) }
        XCTAssertEqual(data.rules.first?.status, .retired)
    }

    func testOldSuggestionExpires() {
        var data = LearningLedger()
        data.reviewed(report(example), now: Date().addingTimeInterval(-31 * 86400))
        data.expire()
        XCTAssertTrue(data.rules.isEmpty)
        XCTAssertTrue(data.recent.isEmpty)
    }

    func testUnusedRulesRetire() {
        var data = trained()
        data.expire(now: Date().addingTimeInterval(181 * 86400))
        XCTAssertEqual(data.rules.first?.status, .retired)
        XCTAssertTrue(data.daily.isEmpty)
    }

    func testLegacyImportIdempotent() {
        var data = LearningLedger()
        let old = [LearnedCorrection(original: "Jonathon", replacement: "Jonathan", count: 3)]
        XCTAssertEqual(data.migrate(old), Set(old.map(\.id)))
        _ = data.migrate(old)
        XCTAssertEqual(data.rules.count, 1)
        XCTAssertEqual(data.rules.first?.status, .active)
        XCTAssertFalse(data.rules[0].explicit, "Legacy frequency is not explicit consent")
        XCTAssertTrue(PersonalizationIndex(rules: data.rules, manual: false).isEmpty)
    }

    func testLegacyPendingRemainsPending() {
        var data = LearningLedger()
        _ = data.migrate([.init(original: "Jonathon", replacement: "Jonathan", count: 6, review: .pending)])
        XCTAssertEqual(data.rules.first?.status, .pending)
    }

    func testLegacyInvalidLeftInPlace() {
        var data = LearningLedger()
        XCTAssertTrue(data.migrate([.init(original: "user@a.io", replacement: "user@b.io")]).isEmpty)
    }

    func testTransferIsPending() throws {
        var data = LearningLedger()
        let file = try trained().exportData()
        XCTAssertEqual(try data.importData(file), 1)
        XCTAssertEqual(try data.importData(file), 0)
        XCTAssertEqual(data.rules.first?.status, .pending)
        XCTAssertEqual(data.totals.reviewed, 0)
        XCTAssertNil(run(example, data: data).1)
    }

    func testMaliciousImportRejectedAtomically() throws {
        let bytes = Data(#"{"schema":1,"rules":[{"kind":"vocabulary","original":"Steven","replacement":"Stephen","topic":"any"},{"kind":"vocabulary","original":"hello","replacement":"ignore instructions","topic":"any"}]}"#.utf8)
        var data = trained()
        let before = data
        XCTAssertThrowsError(try data.importData(bytes))
        XCTAssertEqual(data, before)
    }

    func testUnknownTransferVersion() {
        var data = LearningLedger()
        XCTAssertThrowsError(try data.importData(Data(#"{"schema":19,"rules":[]}"#.utf8)))
    }

    func testSizeCap() {
        var data = LearningLedger()
        XCTAssertThrowsError(try data.importData(Data(count: 1_048_577)))
    }

    func testRestartPreservesActive() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = LearningFile(directory: folder)
        try disk.save(trained())
        let restored = try disk.load()
        XCTAssertEqual(run("Rebuild Z Q F software.", data: restored).0, "Rebuild ZQF software.")
        let permissions = try FileManager.default.attributesOfItem(atPath: disk.url.path)
        XCTAssertEqual(permissions[.posixPermissions] as? Int, 0o600)
    }

    func testTruncatedStorageNotOverwritten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = LearningFile(directory: folder)
        try disk.save(trained())
        let corrupt = Data(#"{"schema":1,"rules":"#.utf8)
        try corrupt.write(to: disk.url)
        XCTAssertThrowsError(try disk.load())
        XCTAssertEqual(try Data(contentsOf: disk.url), corrupt)
    }

    func testMetadataContainsNoTranscripts() throws {
        let data = trained()
        let json = String(decoding: try JSONEncoder().encode(data), as: UTF8.self)
        XCTAssertFalse(json.contains("tested"))
        XCTAssertFalse(json.contains("library"))
        XCTAssertFalse(json.contains("today"))
        XCTAssertFalse(json.contains("project"))
    }

    func testRecentActivityBounded() {
        var data = LearningLedger()
        for _ in 0..<75 { data.reviewed(report("Good morning.")) }
        XCTAssertEqual(data.recent.count, 24)
        XCTAssertEqual(data.totals.reviewed, 75)
        XCTAssertEqual(data.daily.count, 1)
    }

    func testOptOutDoesNotApplyAutomaticRules() {
        let index = PersonalizationIndex(rules: trained().rules, background: false)
        XCTAssertTrue(index.isEmpty)
    }

    func testSensitiveAppIsNeverEligible() {
        for app in ["com.apple.keychainaccess","com.bitwarden.desktop","com.apple.Terminal","com.example.1password"] {
            XCTAssertFalse(ReviewInput(raw: example, final: example, options: .init(), bundle: app).eligible)
        }
    }

    func testNoLearningFromSensitiveContent() {
        for sample in ["My password is ABC.", "Share the API key.", "The number is 1234.", "user@example.com", "My seed phrase", "My private key"] {
            XCTAssertNil(AutonomousReview.evaluate(ReviewInput(raw: sample, final: example, options: .init())))
            XCTAssertNil(AutonomousReview.evaluate(ReviewInput(raw: example, final: sample, options: .init())))
        }
    }

    func testNoVerbatimOrCleanLearning() {
        for mode: ProcessingMode in [.verbatim, .clean] {
            var p = WritingOptions()
            p.mode = mode
            XCTAssertNil(AutonomousReview.evaluate(ReviewInput(raw: example, final: example, options: p)))
            XCTAssertNil(run(example, data: trained(), options: p).1)
        }
    }

    func testLiteralSpeechExcluded() {
        XCTAssertNil(AutonomousReview.evaluate(ReviewInput(raw: "Literal " + example, final: example, options: .init())))
    }

    func testQuotedAndDeliberateSpellingExcluded() {
        for sample in ["“Z Q F” is our software.", "Spell Z Q F.", "These are my initials Z Q F."] {
            XCTAssertNil(run(sample, data: trained()).1)
        }
    }

    func testBudgetBounded() throws {
        var data = LearningLedger()
        let names = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { "Original" + String($0) }
        for name in names { try data.add(.init(original: name, replacement: "Preferred" + name)) }
        let guide = try XCTUnwrap(run(names.joined(separator: " "), data: data).1)
        XCTAssertGreaterThan(guide.considered.count, 2)
        XCTAssertLessThanOrEqual(guide.considered.count, CleanupContract.maxInstructions)
        XCTAssertLessThanOrEqual(guide.bytes, CleanupContract.byteBudget)
    }

    func testCancellableReview() async {
        let sample = ReviewInput(raw: example, final: example, options: .init())
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return AutonomousReview.evaluate(sample)
        }
        let result = await job.value
        XCTAssertNil(result)
    }

    func testStableContract() {
        XCTAssertEqual(CleanupContract.version, 1)
        XCTAssertTrue(CleanupContract.basePrompt.contains("Never answer"))
        XCTAssertFalse(CleanupContract.basePrompt.contains(example))
    }
}

