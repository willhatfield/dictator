import XCTest
@testable import DictatorCore
@testable import Dictator

/// Runs the shipping MLX worker and real quantized weights. No dummy score or
/// network fallback. The application and the collector use only temporary data.
@MainActor final class SpellingInferenceTests: XCTestCase {
    private let bundle = "example.research"
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var context: LearningContext { .init(bundle: bundle) }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    static func worker() throws -> SpellingEngine {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let explicit = ProcessInfo.processInfo.environment["DICTATOR_TEST_CONTENTS"] ??
            ProcessInfo.processInfo.environment["DICTATOR_SPELLING_CONTENTS"]
        let package = explicit.map { URL(fileURLWithPath: $0) } ?? checkout.appendingPathComponent(".bench/evaluation/worker")
        let worker = SpellingEngine(binary: package.appendingPathComponent("MacOS/DictatorSpelling"),
                                    assets: package.appendingPathComponent("Resources/Spelling"))
        if explicit != nil { XCTAssertTrue(worker.available, "Required MLX worker is missing from \(package.path)") }
        guard worker.available else { throw XCTSkip("Run Scripts/check-learning.sh with the signed application or stage the MLX worker.") }
        return worker
    }

    static func waitForModel(_ engine: SpellingEngine) async throws {
        let limit = ContinuousClock.now + .seconds(15)
        while !engine.isReady && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(engine.isReady)
    }

    private func drain(_ center: ImprovementCenter) async throws {
        let limit = ContinuousClock.now + .seconds(5)
        while center.pending > 0 && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(center.pending, 0)
    }

    private func learn(_ center: ImprovementCenter) async throws {
        for take in ["Please install nebulink.", "The new version of nebulink shipped."] {
            center.edit(UUID(), before: take, after: take.replacingOccurrences(of: "nebulink", with: "nebulinx"),
                        context: context, applied: [], bundle: bundle, generation: center.generation)
            try await drain(center)
        }
    }

    func testGuidedInferenceChangesAnUnseenSentenceAndSurvivesRestart() async throws {
        let model = try Self.worker()
        defer { model.suspend(permanently: true) }
        var prefs = Preferences()
        prefs.improvement.intensity = .responsive
        let center = ImprovementCenter(scorer: model)
        center.load(directory: root, preferences: prefs)
        func process(_ input: String, in owner: ImprovementCenter, permit: Bool = true) async throws -> Recognition {
            try await Recognition.process(input, settings: prefs, policy: .init(),
                personalization: owner.selection(for: bundle), bundle: bundle,
                scorer: permit ? owner.scorer(for: bundle) : nil)
        }
        let raw = "Install the nebulink extension."
        let before = try await process(raw, in: center)
        guard case .text(raw) = before.action else { return XCTFail("Unexpected baseline") }
        XCTAssertNil(before.scored)
        XCTAssertNil(center.scorer(for: bundle))
        try await learn(center)
        let rule = try XCTUnwrap(center.ledger.rules.first)
        XCTAssertEqual(rule.status, .conditional)
        XCTAssertEqual(rule.manual, 2)
        XCTAssertEqual(rule.definition.replacement, "nebulinx")
        try await Self.waitForModel(model)
        let unscored = try await process(raw, in: center, permit: false)
        guard case .text(raw) = unscored.action else { return XCTFail("Unscored instruction changed the spelling") }
        XCTAssertTrue(unscored.applied.isEmpty)
        let neutral = try XCTUnwrap(SpellingRequest(id: rule.id, definition: rule.definition, text: raw, guided: false))
        let unbiased = await model.evaluate(neutral, limitMS: 500)
        let without = try XCTUnwrap(unbiased)
        XCTAssertFalse(without.prefersReplacement)
        let guided = try await process(raw, in: center)
        guard case .text(let output) = guided.action else { return XCTFail("Expected a spelling") }
        let score = try XCTUnwrap(guided.score)
        XCTAssertEqual(guided.scored, rule.id)
        XCTAssertEqual(output, "Install the nebulinx extension.")
        XCTAssertTrue(score.prefersReplacement)
        XCTAssertEqual(guided.applied, [rule.id])
        XCTAssertLessThanOrEqual(score.tokens, 96)
        XCTAssertLessThanOrEqual(score.total, 256)
        print("Qwen3 conditional neutral/guided = \(without.margin)/\(score.margin), tokens \(score.tokens)/\(score.total), cleanup ms \(guided.cleanupMS)")
        center.delivered(.init(raw: raw, final: output, options: .init(), bundle: bundle, applied: guided.applied,
                              considered: guided.considered, supplementalBytes: guided.supplementalBytes),
                         bundle: bundle, scored: guided.scored, score: guided.score)
        try await drain(center)
        XCTAssertEqual(center.ledger.totals.reviewed, 1)
        XCTAssertEqual(center.ledger.totals.modelChecks, 1)
        XCTAssertEqual(center.ledger.totals.modelAccepted, 1)
        center.flush()
        center.discard()
        model.suspend(permanently: true)
        let restarted = try Self.worker()
        defer { restarted.suspend(permanently: true) }
        let restored = ImprovementCenter(scorer: restarted)
        restored.load(directory: root, preferences: prefs)
        XCTAssertEqual(restored.ledger.rules.first?.applications, 1)
        XCTAssertEqual(restored.ledger.rules.first?.lastModelTokens, score.tokens)
        try await Self.waitForModel(restarted)
        let again = try await process("We're testing nebulink today.", in: restored)
        XCTAssertEqual(again.applied, [rule.id])
        XCTAssertTrue(again.score?.prefersReplacement == true)
        let protected = try await process("Spell nebulink exactly.", in: restored)
        XCTAssertNil(protected.score)
        XCTAssertTrue(protected.applied.isEmpty)
        prefs.improvement.useSpelling = false
        restored.configure(prefs)
        XCTAssertNil(restored.scorer(for: bundle))
        XCTAssertFalse(restarted.isReady)
        let disabled = try await process(raw, in: restored)
        guard case .text(raw) = disabled.action else { return XCTFail("Switch did not take effect") }
    }

    func testModelDisagreementPreservesOriginalAndBenchmarksWarmChoices() async throws {
        let engine = try Self.worker()
        defer { engine.suspend(permanently: true) }
        let start = uptime()
        engine.prepare()
        try await Self.waitForModel(engine)
        let load = (uptime() - start) * 1000
        let initial = Usage(pid: engine.pid)
        let choices = [
            ("framwork","framework","Try the framwork for iOS."),
            ("micheal","michael","Invite micheal to lunch."),
            ("calender","calendar","Use the calender for dates."),
            ("recieve","receive","We will recieve updates."),
            ("nebulink","nebulinx","Install the nebulink extension."),
            ("hollaway","holloway","Ask hollaway about the offer."),
            ("marleen","marlene","Talk to marleen at noon."),
            ("projector","protector","The projector is connected."),
            ("williams","williamz","Please ask williams to come."),
            ("kayleen","kaylene","Meet kayleen tomorrow.")
        ]
        var times = [Double](), peak = initial.megabytes
        var switched = 0, attempts = 0, timedOut = 0
        let time = uptime()
        for pass in 0..<3 {
            for (term, replacement, request) in choices {
                if !engine.isReady { engine.prepare(); try await Self.waitForModel(engine) }
                let d = RuleDefinition(original: term, replacement: replacement)
                var margins = [Double]()
                for guided in [false, true] {
                    let query = try XCTUnwrap(SpellingRequest(id: UUID(), definition: d, text: request, guided: guided))
                    let begin = uptime()
                    let score = await engine.evaluate(query, limitMS: 500)
                    let elapsed = (uptime() - begin) * 1000
                    let value = try XCTUnwrap(score)
                    if elapsed > 55 { timedOut += 1 }
                    times.append(elapsed)
                    margins.append(value.margin)
                    peak = max(peak, Usage(pid: engine.pid).megabytes)
                }
                if pass == 0 { print("Spelling \(term): \(margins)") }
                if margins[0] < 0.5 && margins[1] >= 0.5 { switched += 1 }
                attempts += 1
                if term == "projector" { XCTAssertLessThan(margins[1], 0.5) }
            }
        }
        let end = Usage(pid: engine.pid)
        let elapsed = uptime() - time
        times.sort()
        print("Qwen3 switched \(switched)/\(attempts), startup \(load) ms, timed \(times.count), above 55 ms \(timedOut), p50 \(times[times.count / 2]) p95 \(times[Int(ceil(Double(times.count) * 0.95)) - 1]) ms")
        print("Qwen3 RSS warm \(initial.megabytes), sampled peak \(peak), end \(end.megabytes) MiB, active CPU \((end.cpuSeconds-initial.cpuSeconds)/elapsed*100)%")
        XCTAssertGreaterThan(switched, attempts / 2)
        try await Task.sleep(for: .milliseconds(600))
        let idle = Usage(pid: engine.pid)
        print("Qwen3 quiescent RSS \(idle.megabytes) MiB, CPU \((idle.cpuSeconds-end.cpuSeconds)/(uptime()-time-elapsed)*100)%")
    }
}

extension SpellingInferenceTests {
    func testAutonomousGuidanceReachesActualModelOnlyInsideTechnicalContext() async throws {
        let model = try Self.worker()
        defer { model.suspend(permanently: true) }
        var preferences = Preferences()
        preferences.learn = false
        preferences.improvement.background = true
        preferences.improvement.intensity = .responsive
        let center = ImprovementCenter(scorer: model)
        center.load(directory: root, preferences: preferences)
        func process(_ value: String, owner: ImprovementCenter, options: WritingOptions = .init()) async throws -> Recognition {
            try await Recognition.process(value, settings: preferences, policy: options,
                personalization: owner.selection(for: bundle), bundle: bundle, scorer: owner.scorer(for: bundle))
        }
        func submit(_ take: Recognition, owner: ImprovementCenter) async throws {
            guard case .text(let text) = take.action else { return XCTFail("No text") }
            owner.delivered(.init(raw: take.raw, final: text, options: take.options, bundle: bundle,
                applied: take.applied, considered: take.considered, supplementalBytes: take.supplementalBytes),
                bundle: bundle, scored: take.scored, score: take.score)
            try await drain(owner)
        }
        let unseen = "Build the D ZR engine."
        let original = try await process(unseen, owner: center)
        guard case .text(unseen) = original.action else { return XCTFail("Expected the unlearned spelling") }
        XCTAssertNil(original.scored)
        try await submit(process("The D Z R library is available.", owner: center), owner: center)
        XCTAssertNil(center.scorer(for: bundle))
        try await submit(process("Our software needs D Z R today.", owner: center), owner: center)
        let parent = try XCTUnwrap(center.ledger.rules.first)
        XCTAssertEqual(parent.definition.kind, .initialism)
        XCTAssertEqual(parent.status, .active)
        XCTAssertEqual(parent.source, .review)
        XCTAssertEqual(parent.manual, 0)
        XCTAssertEqual(parent.observations, 2)
        XCTAssertEqual(parent.definition.replacement, "DZR")
        XCTAssertTrue(parent.validated)
        center.flush()
        center.discard()
        model.suspend(permanently: true)
        let engine = try Self.worker()
        defer { engine.suspend(permanently: true) }
        let restored = ImprovementCenter(scorer: engine)
        restored.load(directory: root, preferences: preferences)
        XCTAssertNotNil(restored.scorer(for: bundle))
        try await Self.waitForModel(engine)
        let plan = try XCTUnwrap(restored.selection(for: bundle)?.select(unseen, context: context, options: .init()))
        let request = try XCTUnwrap(plan.spellingQuery(in: unseen))
        XCTAssertEqual(request.system, SpellingRequest.instruction)
        XCTAssertEqual(request.supplement, "\nPreferred form: DZR")
        XCTAssertEqual(request.original, "D ZR")
        XCTAssertNil(plan.spellingQuery(in: "Run D ZR and D ZR on our server."))
        let neutral = try XCTUnwrap(SpellingRequest(id: parent.id, definition: .init(.initialism,
            original: "D ZR", replacement: "DZR", topic: .computing), text: unseen, guided: false))
        let neutralVote = await engine.evaluate(neutral, limitMS: 500)
        let without = try XCTUnwrap(neutralVote)
        XCTAssertFalse(without.prefersReplacement)
        let result = try await process(unseen, owner: restored)
        guard case .text("Build the DZR engine.") = result.action else { return XCTFail("Variant not learned, \(result)") }
        let scored = try XCTUnwrap(result.score)
        XCTAssertEqual(result.scored, parent.id)
        XCTAssertEqual(result.applied, [parent.id])
        XCTAssertTrue(scored.prefersReplacement)
        print("Autonomous Qwen3 partial acronym neutral/guided = \(without.margin)/\(scored.margin), tokens \(scored.tokens)/\(scored.total), cleanup ms \(result.cleanupMS)")
        try await submit(result, owner: restored)
        XCTAssertEqual(restored.ledger.totals.modelChecks, 1)
        XCTAssertEqual(restored.ledger.totals.modelAccepted, 1)
        XCTAssertEqual(restored.ledger.totals.uses, 1)
        XCTAssertEqual(restored.ledger.totals.reviewed, 3)
        XCTAssertEqual(restored.ledger.rules.first?.manual, 0)
        for control in ["We walked past D ZR today.", "Build the d zr engine.", "The app closed. Call D ZR.",
                        "Spell D ZR on the server.", "The D ZR variables are in the code.", "Use a matrix of D ZR with the library.",
                        "The app has D ZR + X.", "Check the X D ZR library.", "The system says “D ZR”."] {
            let take = try await process(control, owner: restored)
            XCTAssertNil(take.score, control)
            XCTAssertTrue(take.applied.isEmpty, control)
        }
        preferences.improvement.useSpelling = false
        restored.configure(preferences)
        XCTAssertNil(restored.scorer(for: bundle))
        let abstain = try await process(unseen, owner: restored)
        XCTAssertTrue(abstain.considered.isEmpty)
        let direct = try await process("Test the D Z R library.", owner: restored)
        XCTAssertEqual(direct.applied, [parent.id])
        XCTAssertNil(direct.score)
        preferences.improvement.background = false
        restored.configure(preferences)
        XCTAssertNil(restored.selection(for: bundle))
    }
}

extension SpellingInferenceTests {
    func testStalledModelAbstainsInsideDeadlineThenRecovers() async throws {
        let model = try Self.worker()
        defer { model.suspend(permanently: true) }
        model.prepare()
        try await Self.waitForModel(model)
        let raw = "The nebulink package is available."
        let request = try XCTUnwrap(SpellingRequest(id: UUID(), definition:
            .init(original: "nebulink", replacement: "nebulinx"), text: raw))
        let pid = model.pid
        // Stop only the isolated subprocess started above. Always resume it
        // so the engine's termination request can complete.
        guard pid > 1, pid != getpid(), kill(pid, SIGSTOP) == 0 else {
            return XCTFail("Could not pause the test's own worker")
        }
        var paused = true
        defer { if paused { kill(pid, SIGCONT) } }
        let start = uptime()
        let score = await model.evaluate(request)
        let elapsed = (uptime() - start) * 1000
        XCTAssertNil(score)
        XCTAssertGreaterThan(elapsed, 25)
        XCTAssertLessThan(elapsed, 135)
        let limit = ContinuousClock.now + .seconds(2)
        while model.isReady && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(model.isReady)
        if kill(pid, SIGCONT) == 0 { paused = false }
        model.prepare()
        try await Self.waitForModel(model)
        XCTAssertNotEqual(model.pid, pid)
        let restarted = await model.evaluate(request, limitMS: 500)
        XCTAssertNotNil(restarted)
        print("Stopped spelling child abstained after \(elapsed) ms, fresh worker replied.")
        model.suspend(permanently: true)
        model.prepare()
        XCTAssertFalse(model.isReady)
        let refused = await model.evaluate(request)
        XCTAssertNil(refused)
    }
}
