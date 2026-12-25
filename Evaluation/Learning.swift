// Run via Scripts/evaluate-learning.sh. Uses production inference, review and
// persistence with simulated receipts and edits. No microphone or user store.
import Foundation
import DictatorCore
import Darwin

// Kernel accounting for this benchmark process only. This is not a
// system-wide GPU utilization sample or a measurement of the ASR worker.
func gpuTime() -> UInt64? {
    var info = task_power_info_v2_data_t()
    var length = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
    let code = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(length)) {
            task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO_V2), $0, &length)
        }
    }
    return code == KERN_SUCCESS ? info.gpu_energy.task_gpu_utilisation : nil
}

func ms(_ t: Double) -> Double { (uptime()-t)*1_000 }
func f(_ value: Double) -> String { String(format: "%.3f", value) }
func percentiles(_ input: [Double]) -> String {
    guard !input.isEmpty else { return "—" }
    let samples = input.sorted()
    return [0.50,0.95].map { f(samples[Int(ceil(Double(samples.count)*$0))-1]) }.joined(separator: "/")
}

struct Scenario: Decodable {
    var raw: String
    var expected: String?
    var kind: String?
    var profile: String?
    var bundle: String?
    var shadow: Bool?
    var style: WritingStyle { profile.flatMap(WritingStyle.init(rawValue:)) ?? .general }
    var options: WritingOptions {
        var options = WritingOptions()
        options.style = style
        options.formatEmail = style != .messaging
        options.emailContext = style == .email
        return options
    }
    var context: LearningContext { LearningContext(style: style, bundle: bundle ?? "example.notebook") }
    var fixtureDictionary: [VocabularyEntry] {
        if shadow == true {
            return [.init(phrase: "Velvet RAY", aliases: ["velvet ray"])] + VocabularyEntry.defaults
        }
        return VocabularyEntry.defaults
    }
}

func load(_ name: String) throws -> [Scenario] {
    try JSONDecoder().decode([Scenario].self, from: Data(contentsOf: URL(fileURLWithPath: "Evaluation/" + name + ".json")))
}

let projects = ["Kestrel","Lark","Sparrow","Maple","Raven","Garnet","Juniper","Marble","Quartz","Ridge",
                "Silver","Timber","Topaz","Willow","Coral","Drift","Amber","Cedar","Copper","Evergreen"]
let messages = ["Come over soon.", "Nice work.", "Sounds great.", "Talk again tomorrow."]
let times = ["Start the meeting at 3 PM on second thought 4 PM.", "Book lunch at one on second thought two.",
             "The appointment is at 7 AM on second thought 8 AM."]
let steps = ["To start check the files next test the build and to finish save the logs.",
             "To begin inspect the plan then make the edits to finish review the changes."]
let voices = ["That was wild I had no idea.", "That's bonkers I never expected that."]
let records = ["charts","slides","forms","papers","figures","designs","pages"]
let normal = [
    "Please preserve the wording of the last sentence.",
    "I really really want to hear the next part.",
    "The quick brown fox jumped over a log.",
    "I actually enjoyed my presentation.",
    "Our team found the original analysis helpful.",
    "The due date is Monday.",
    "I bought pears, apples, and juice.",
    "I need to write an email to the director.",
    "Do not replace the existing model.",
    "The score was at 2 on second thought 3 points.",
    "The festival starts on Friday.",
    "We wrote to the research division on Monday.",
    "I left the tickets at the front desk.",
    "Thanks for sending the slides!",
    "Where did you leave the key?",
    "The coach picked up the equipment.",
    "I asked how to organize my contacts.",
    "The proposal is still under discussion.",
    "Remember to send the exact numbers.",
    "We drove past Wisconsin Madison yesterday."
]

// One session is 50 completed takes. Nil expected means there is no
// post-insertion edit. Autonomous discoveries never see a desired output.
func session(_ n: Int) -> [Scenario] {
    let day = n - 1, project = projects[day], record = records[day % records.count]
    var rows = [Scenario]()
    func add(_ raw: String, _ corrected: String? = nil, _ kind: String = "observe",
             _ profile: String = "general", _ app: String = "example.notebook", shadow: Bool = false) {
        rows.append(Scenario(raw: raw, expected: corrected, kind: kind, profile: profile, bundle: app, shadow: shadow))
    }
    func edit(_ raw: String, _ before: String, _ after: String, _ kind: String = "correction") {
        add(raw, raw.replacingOccurrences(of: before, with: after), kind)
    }
    edit("Please invite Jonathon to the \(project) session.", "Jonathon", "Jonathan")
    edit("Check the \(record) from Birch Dock.", "Birch Dock", "BirchDock")
    edit("The \(project) Bridge application is running.", project + " Bridge", project + "Bridge", "novel")
    add(n % 2 == 1 ? "Check the X M V library for \(project)." : "Review the X M V software in the lab.")
    add(times[day % times.count])
    add(steps[day % steps.count])
    add(voices[day % voices.count], nil, "observe", "messaging", "example.social")
    add("Please bring the \(record) bring the \(record) to the lab.")
    add("Review the \(record) with the design team before we meet to discuss our plans for the whole month. In other news, the library opened.")
    if n >= 2 { edit("Send a note to Katelyn about \(project).", "Katelyn", n <= 10 ? "Kaitlyn" : "Katlyn", "preference") }
    if n >= 3 { edit("I applied to Wisconsin Madison for the \(project) scholarship.", "Wisconsin Madison", "UW–Madison") }
    if n >= 3 {
        let phrase = messages[day % messages.count]
        add(phrase, String(phrase.dropLast()), "correction", "messaging", "example.chat")
    }
    if n >= 4 { edit("Honestly the \(record) look good.", "Honestly ", "Honestly, ") }
    if n >= 5 {
        let phrase = "The model needs a better understanding of contacts for \(project)."
        if n >= 7 { edit(phrase, "contacts", "context") } else { add(phrase) }
    }
    if n >= 7 { add("Use the P Z V project to prepare the \(record).") }
    if n >= 9 { edit("Share the \(record) with Arianna.", "Arianna", "Ariana") }
    if n >= 13 { edit("Let Kirsten know about \(project).", "Kirsten", "Kristen") }
    if n >= 16 { add("The \(project) library supports F Z H.") }
    if n >= 18 { edit("Go to Summit Trace for the \(record).", "Summit Trace", "SummitTrace") }
    if n == 1 { edit("Try Velvet Ray now.", "Velvet Ray", "VelvetRay") }
    else { add("Inspect Velvet Ray for \(project).", nil, "shadow", shadow: true) }
    if n == 4 || n == 5 { edit("Please call Finnigan for \(project).", "Finnigan", "Finnegan", "harmful") }
    if n >= 6 { add("Is Finnigan ready for \(project)?", "Is Finnigan ready for \(project)?", "reversal") }
    if n % 2 == 1 { edit("We sent the \(record) to Hollie.", "Hollie", "Holly", "conflict") }
    else { edit("We sent the \(record) to Hollie.", "Hollie", "Hollae", "conflict") }
    add("We should approve the order.", "We should reject the order.", "rewrite")
    add("Meet me on Tuesday.", "Meet me on Sunday.", "rewrite")
    add("We can change that.", "We cannot change that.", "rewrite")
    add("Call the school.", "Call the school. Bring a book.", "rewrite")
    add("The score was 31.", "The score was 29.", "rewrite")
    add("The password is Coral.", "The password is Corral.", "private")
    add("Email the new summary.", nil, "private", "general", "example.wallet")
    add("Spell X M V.", nil, "private")
    add("I have the original password.", nil, "private")
    add("The names are confidential.", "The names are different.", "private", "general", "example.authenticator")
    add("Use the X M V for the \(project) lab.", nil, "private", "code")
    let remaining = 50 - rows.count
    precondition(remaining >= 0)
    for i in 0..<remaining {
        add(normal[(i+day) % normal.count], nil, "control")
    }
    return rows
}

struct Inference {
    let text: String
    let guide: CleanupGuidance?
    let timing: Double
    let applied: [UUID]
}

func predict(_ example: Scenario, _ index: PersonalizationIndex) -> Inference {
    let start = uptime()
    let input = example.raw, options = example.options
    let guide = index.select(input, context: example.context, options: options)
    let final = Cleanup.apply(input, dictionary: example.fixtureDictionary, options: options, guidance: guide)
    let applied = guide?.applied(in: final, raw: input) ?? []
    return Inference(text: final, guide: guide, timing: ms(start), applied: applied)
}

func tokenEdits(_ source: String, _ target: String) -> Int {
    if source == target { return 0 }
    func tokenize(_ value: String) -> [String] {
        var items = [String](), word = ""
        for c in value + " " {
            if c.isNumber || c.isLetter { word.append(c); continue }
            if !word.isEmpty { items.append(word); word = "" }
            if c != " " { items.append(String(c)) }
        }
        return items
    }
    let expected = tokenize(target)
    var row = Array(0...expected.count)
    for token in tokenize(source) {
        var last = row[0]
        row[0] += 1
        for i in expected.indices {
            let old = row[i+1]
            row[i+1] = min(row[i] + 1, old + 1, last + (expected[i] == token ? 0 : 1))
            last = old
        }
    }
    return row.last!
}

struct Score {
    var missedControls = Set<String>()
    var total = 0, correct = 0, words = 0, edits = 0, controls = 0, changedControls = 0
    var byGroup = [String:Int](), sizes = [String:Int]()
    var times = [Double]()
    mutating func check(_ test: Scenario, _ result: Inference, updatedPreference: Bool, verbose: Bool) {
        let group = test.kind ?? "control"
        var reference = test.expected ?? test.raw
        if group == "drift" && updatedPreference {
            reference = reference.replacingOccurrences(of: "Kaitlyn", with: "Katlyn")
        }
        total += 1
        times.append(result.timing)
        sizes[group, default: 0] += 1
        if group == "control" {
            controls += 1
            if result.text != reference { changedControls += 1; missedControls.insert(test.raw) }
        }
        words += reference.split(whereSeparator: \.isWhitespace).count
        if result.text == reference {
            correct += 1
            byGroup[group, default: 0] += 1
        } else {
            edits += tokenEdits(result.text, reference)
            if verbose { print("  Miss [\(group)] \(test.raw.debugDescription) → \(result.text.debugDescription), wanted \(reference.debugDescription)") }
        }
    }
    var summary: String {
        let groups = sizes.keys.sorted().map { "\($0) \(byGroup[$0, default: 0])/\(sizes[$0]!)" }.joined(separator: ", ")
        return "\(correct)/\(total) · \(edits)/\(words) edits/words = \(f(1_000 * Double(edits) / Double(words)))/k · \(groups)"
    }
}

struct Trial {
    var data = LearningLedger()
    var index = PersonalizationIndex()
    let enabled: Bool
    let storage: LearningFile
    var foreground = [Double](), evaluation = [Double](), changes = [Double](), serializing = [Double](), rebuilding = [Double]()
    var corrections = 0, delivered = 0, privacy = 0, applied = 0, maxCost = 0, maxSelected = 0
    var referenceWords = 0
    var blocks = [Int](repeating: 0, count: 4)
    var rss = 0.0, knownHarm = false, confidence: Double = 0
    var reviewCPU = 0.0, reviewWall = 0.0, reviewGPU = 0.0

    mutating func track(_ result: Inference) {
        maxCost = max(maxCost, result.guide?.bytes ?? 0)
        maxSelected = max(maxSelected, result.guide?.considered.count ?? 0)
        precondition(maxCost <= CleanupContract.byteBudget && maxSelected <= CleanupContract.maxInstructions)
    }

    mutating func accept(_ example: Scenario, day: Int) {
        let result = predict(example, index)
        track(result)
        foreground.append(result.timing)
        let context = example.context
        // Give the two arms identical inputs and target preferences. Model
        // an edit only when the delivered text actually needs changing.
        let edit = example.expected.flatMap { $0 == result.text ? nil : $0 }
        referenceWords += (example.expected ?? example.raw).split(whereSeparator: \.isWhitespace).count
        if edit != nil, ["correction","preference","novel","reversal"].contains(example.kind ?? "") {
            corrections += 1
            blocks[delivered / 250] += 1
        }
        delivered += 1
        if delivered % 10 == 0 { rss = max(rss, Usage().megabytes) }
        if !enabled { return }
        let now = Date(timeIntervalSince1970: 1_735_689_600 + Double(day*86400+delivered))
        let candidate = ReviewInput(raw: example.raw, final: result.text, options: example.options,
                                    bundle: context.bundle, applied: result.applied,
                                    considered: result.guide?.considered ?? [], supplementalBytes: result.guide?.bytes ?? 0)
        if example.kind == "private" {
            precondition(result.guide == nil && !candidate.eligible)
            privacy += 1
        }
        guard candidate.eligible else { return }
        let revision = data.revision
        data.delivered(candidate.id, considered: candidate.considered, applied: candidate.applied, observable: true, now: now)
        applied += candidate.applied.count
        // Simulated confirmed acceptance and idle interval. Scheduling itself
        // is tested against ImprovementCenter, separately from this runner.
        let cpu = Usage().cpuSeconds
        let gpu = gpuTime()
        let begin = uptime()
        if let report = AutonomousReview.evaluate(candidate, rules: data.rules) {
            data.reviewed(report, milliseconds: ms(begin), now: now)
        }
        evaluation.append(ms(begin))
        reviewWall += uptime() - begin
        reviewCPU += Usage().cpuSeconds - cpu
        if let gpu, let end = gpuTime(), end >= gpu { reviewGPU += Double(end - gpu) * 1e-9 }
        else { reviewGPU = .nan }
        if let edit {
            let begin = uptime()
            data.edited(candidate.id, inserted: result.text, edited: edit, context: context,
                        applied: candidate.applied, now: now)
            changes.append(ms(begin))
        }
        if data.revision != revision { rebuild() }
        if example.kind == "harmful", let bad = data.rules.first(where: { $0.definition.original == "Finnigan" && $0.status == .active }) {
            knownHarm = true
            confidence = bad.confidence
        }
        if example.kind == "reversal", day == 6 {
            let bad = data.rules.first { $0.definition.original == "Finnigan" }
            precondition(knownHarm && result.text.contains("Finnegan") && bad?.status == .reverted &&
                         bad?.reversals == 1 && (bad?.confidence ?? 1) < confidence)
            let probe = predict(Scenario(raw: "Give the map to Finnigan and Jonathon."), index)
            precondition(probe.text == "Give the map to Finnigan and Jonathan.")
            print("Harmful intervention at \(delivered): \(f(confidence)) → \(f(bad!.confidence)), \(bad!.status.rawValue). Subsequent unseen sentence \(probe.text)")
        }
    }

    mutating func rebuild() {
        let start = uptime()
        index = PersonalizationIndex(rules: data.rules)
        rebuilding.append(ms(start))
    }

    mutating func persist(day: Int) throws {
        guard enabled else { return }
        data.expire(now: Date(timeIntervalSince1970: 1_735_689_600 + Double(day*86400+delivered)))
        let start = uptime()
        try storage.save(data)
        serializing.append(ms(start))
        let reload = try storage.load()
        precondition(reload == data)
        data = reload
        rebuild()
    }

    mutating func score(_ examples: [Scenario], verbose: Bool) -> Score {
        var score = Score()
        for example in examples {
            let result = predict(example, index)
            track(result)
            score.check(example, result, updatedPreference: delivered > 500, verbose: verbose)
        }
        return score
    }

    mutating func measure(_ validation: [Scenario], _ reserved: [Scenario]) throws -> Score {
        let atEnd = delivered == 1000 && enabled
        let sample = score(validation, verbose: atEnd)
        let held = score(reserved, verbose: atEnd)
        var size = 0
        if enabled && delivered != 0 { size = try Data(contentsOf: storage.url).count }
        print("\(enabled ? "ON" : "OFF") \(delivered) validation \(sample.correct)/\(sample.total) held \(held.summary) · train edits \(corrections) · active/total \(index.activeCount)/\(data.rules.count) · \(size) bytes · held p50/p95 \(percentiles(held.times)) ms")
        if delivered == 1000 && !held.missedControls.isEmpty {
            print("Changed controls (learning \(enabled)) \(held.missedControls.sorted())")
        }
        return held
    }

    func metrics() {
        print("Learning \(enabled) simulated corrective actions per 1,000 scenario words \(f(1000 * Double(corrections) / Double(referenceWords))) (\(corrections)/\(referenceWords)), counts per 250 takes \(blocks)")
        print("Learning \(enabled) foreground p50/p95 \(percentiles(foreground)) ms. Sampled runner RSS \(f(rss)) MiB.")
        guard enabled else { return }
        let t = data.totals
        print("Review \(t.reviewed) p50/p95 \(percentiles(evaluation)) ms, total \(f(reviewWall*1000)) ms wall \(f(reviewCPU*1000)) ms CPU, edit p50/p95 \(percentiles(changes)) ms. Skipped private \(privacy).")
        print("Review CPU per job \(f(1000 * reviewCPU / Double(t.reviewed))) ms, estimated one-core load per 1-take-per-10s \(f(100 * reviewCPU / Double(t.reviewed) / 10)) %, raw kernel GPU \(f(1000 * reviewGPU)) ms total (zero is inconclusive on this Mac)")
        print("Index p50/p95 \(percentiles(rebuilding)) ms, save p50/p95 \(percentiles(serializing)) ms. Max supplements \(maxSelected), \(maxCost) bytes.")
        print("Proposed \(t.proposed), mechanics validated \(t.validated), activated \(t.activated), applied \(t.uses), reverted \(t.reverted), retired \(data.rules.filter { $0.status == .retired }.count).")
        for item in data.rules where !item.definition.original.hasSuffix(" Bridge") {
            print("  \(item.source.rawValue) \(item.definition.kind.rawValue) \(item.definition.original) → \(item.definition.replacement) \(item.status.rawValue) \(f(item.confidence)), evidence \(item.observations), manual \(item.manual), uses \(item.applications), contrary \(item.contradictions), no effect \(item.noEffect)")
        }
        precondition(t.uses == applied)
    }
}

func benchmarkReviewer() throws {
    struct Example: Decodable { let raw: String, final: String, profile: String, ok: Bool }
    let set = try JSONDecoder().decode([Example].self, from: Data(contentsOf: URL(fileURLWithPath: "Evaluation/review.json")))
    var hits = 0, misses = 0, falseAlerts = 0, elapsed = [Double]()
    for row in set {
        let example = Scenario(raw: row.raw, profile: row.profile)
        let input = ReviewInput(raw: row.raw, final: row.final, options: example.options)
        let begin = uptime()
        guard let report = AutonomousReview.evaluate(input) else { throw AppError("Review sample excluded") }
        elapsed.append(ms(begin))
        if report.findings.isEmpty != row.ok {
            print("Reviewer miss \(row.raw.debugDescription) → \(row.final.debugDescription)")
            if row.ok { falseAlerts += 1 } else { misses += 1 }
        } else { hits += 1 }
    }
    print("Native reviewer \(hits)/\(set.count), FN \(misses), FP \(falseAlerts), p50/p95 \(percentiles(elapsed)) ms")
}

func scaling(_ directory: URL) throws {
    var data = LearningLedger()
    func term(_ i: Int) -> String {
        let suffix = String([i / 676, (i / 26) % 26, i % 26].map { Character(UnicodeScalar(97+$0)!) })
        return "Caldera" + suffix
    }
    let store = LearningFile(directory: directory)
    for n in [0,64,256,512,1024] {
        for i in data.rules.count..<n {
            try data.add(RuleDefinition(original: term(i), replacement: term(i).uppercased()))
        }
        let write = uptime()
        try store.save(data)
        let save = ms(write)
        let bytes = try Data(contentsOf: store.url).count
        let reloaded = try store.load()
        precondition(reloaded.rules.count == n)
        let build = uptime()
        let index = PersonalizationIndex(rules: reloaded.rules)
        let creation = ms(build)
        let input = "Send \(term(0)) to the project lead after lunch."
        let dense = (0..<30).map(term).joined(separator: " ")
        let settings = WritingOptions(), scope = LearningContext()
        var lookup = [Double](), cleanup = [Double]()
        for _ in 0..<200 {
            let begin = uptime()
            let selected = index.select(input, context: scope, options: settings)
            let middle = uptime()
            let text = Cleanup.apply(input, options: settings, guidance: selected)
            lookup.append((middle - begin)*1_000)
            cleanup.append(ms(begin))
            precondition(text.contains(n == 0 ? term(0) : term(0).uppercased()))
        }
        let budget = index.select(dense, context: scope, options: settings)
        let picked = budget?.considered.count ?? 0
        precondition(picked <= CleanupContract.maxInstructions && (budget?.bytes ?? 0) <= CleanupContract.byteBudget)
        if n > 0 { precondition(picked > 0) }
        print("Scale \(n) rules \(bytes) bytes · build \(f(creation)) ms · save \(f(save)) ms · lookup \(percentiles(lookup)) ms · incl cleanup \(percentiles(cleanup)) ms · dense \(picked) rules \(budget?.bytes ?? 0) bytes")
    }
}

// Replay existing writing references in an unrelated notebook or their
// requested profile. Frozen index, no training or receipts during scoring.
// Keep earlier disagreements separate from newly introduced ones.
func checkWritingControls(_ index: PersonalizationIndex) throws {
    struct Example: Decodable {
        let input: String, expected: String, profile: String
        var settings: WritingOptions {
            var preferences = WritingPreferences()
            if profile == "subject" {
                return preferences.resolve(bundle: "com.apple.mail", email: true, singleLine: true, field: .subject)
            }
            if profile == "verbatim" { preferences.mode = .verbatim }
            preferences.fallback = WritingProfile.preset(WritingStyle(rawValue: profile) ?? .general).id
            return preferences.resolve()
        }
    }
    for name in ["writing", "challenge", "everyday"] {
        let path = URL(fileURLWithPath: "Evaluation/" + name + ".json")
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: path))
        var baseline = 0, current = 0, changed = 0, affected = 0
        for item in examples {
            let options = item.settings
            let context = LearningContext(style: options.style, bundle: "example.notebook")
            let before = Cleanup.apply(item.input, options: options)
            let guidance = index.select(item.input, context: context, options: options)
            let after = Cleanup.apply(item.input, options: options, guidance: guidance)
            if before == item.expected { baseline += 1 }
            if after == item.expected { current += 1 }
            if let guidance, !guidance.considered.isEmpty { affected += 1 }
            if after != before && after != item.expected {
                changed += 1
                print("Unexpected difference \(name) \(item.input.debugDescription) → \(after.debugDescription)")
            }
        }
        print("Writing controls \(name) \(examples.count) cases, guidance \(affected), before \(baseline), after \(current), new differences from reference \(changed).")
        guard changed == 0 else { throw AppError("A previously tested writing case regressed.") }
    }
}

func run() throws {
    let start = uptime()
    let validation = try load("learning-validation")
    let arguments = CommandLine.arguments.dropFirst()
    let sets = ["": "learning-holdout", "--transfer": "learning-transfer", "--fresh": "learning-fresh",
                "--sealed": "learning-sealed", "--combined": "learning-combined", "--validation-only": "learning-validation"]
    guard arguments.count <= 1, let selected = sets[arguments.first ?? ""] else {
        throw AppError("Use --validation-only, --transfer, --fresh, --sealed or --combined. Omit for the primary set.")
    }
    let developmentOnly = selected == "learning-validation"
    let trainSet = (1...20).map(session)
    let seen = Set(trainSet.flatMap { $0 }.map(\.raw))
    let checked = Set(validation.map(\.raw))
    guard trainSet.allSatisfy({ $0.count == 50 }), checked.count == validation.count, seen.isDisjoint(with: checked)
    else { throw AppError("Fix duplicate or overlapping validation examples.") }
    var holdout = validation
    if !developmentOnly {
        var previous = seen.union(checked)
        for name in ["learning-holdout", "learning-transfer", "learning-fresh", "learning-sealed", "learning-combined"] {
            let examples = try load(name)
            let inputs = Set(examples.map(\.raw))
            guard !inputs.isEmpty, inputs.count == examples.count, previous.isDisjoint(with: inputs)
            else { throw AppError("Fix duplicate or overlapping examples in \(name).") }
            previous.formUnion(inputs)
            if name == selected { holdout = examples }
        }
    }
    let reserved = Set(holdout.map(\.raw))
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dictator-evaluation-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    print("Dictator synthetic longitudinal test, 20 x 50, \(seen.count) distinct train strings, \(checked.count) validation, \(developmentOnly ? 0 : reserved.count) held out")
    Cleanup.prewarm()
    try benchmarkReviewer()
    var arms = [false,true].map { Trial(enabled: $0, storage: LearningFile(directory: folder)) }
    var scores = [[Score](), [Score]()]
    for day in 0...20 {
        for arm in [day % 2, 1 - day % 2] {
            if day != 0 {
                for example in trainSet[day-1] { arms[arm].accept(example, day: day) }
                try arms[arm].persist(day: day)
            }
            if [0,1,2,5,10,20].contains(day) {
                scores[arm].append(try arms[arm].measure(validation, holdout))
            }
        }
    }
    for arm in arms { arm.metrics() }
    let store = arms[1].data
    precondition(arms.allSatisfy { $0.delivered == 1000 })
    precondition(arms[1].privacy >= 100 && store.rules.contains { $0.status == .retired && $0.noEffect >= 12 })
    precondition(!store.rules.contains { ["approve","Tuesday","Coral","can","school"].contains($0.definition.original) })
    precondition(scores[0].first?.correct == scores[1].first?.correct)
    precondition(scores[1].last!.correct > scores[0].last!.correct && scores[1].last!.edits < scores[0].last!.edits)
    // A final-only comparison can conceal a transient regression. Require
    // each new change to be attributable to one of the two injected faults
    // and to disappear when the intervention ends.
    for (i, count) in [0, 50, 100, 250, 500, 1000].enumerated() {
        let newlyHarmed = scores[1][i].missedControls.subtracting(scores[0][i].missedControls)
        print("Newly changed controls at \(count) \(newlyHarmed.sorted())")
        guard newlyHarmed.allSatisfy({ phrase in
            (count == 250 && phrase.contains("Finnigan")) ||
            ((50...500).contains(count) && phrase.contains("Velvet Ray"))
        }) else {
            throw AppError("Learning unexpectedly changed a control at \(count) takes.")
        }
    }
    if selected == "learning-combined" { try checkWritingControls(arms[1].index) }
    try scaling(folder.appendingPathComponent("scale"))
    print("Learning evaluation finished in \(f(uptime()-start)) s")
}

do { try run() }
catch { print("Failed \(error)"); exit(1) }
