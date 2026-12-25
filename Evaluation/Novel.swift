// No fixture labels in the app. Generate 192 new preferences together in one
// disposable store, reload once and probe new sentences plus negative controls.
import Foundation
import DictatorCore

struct Term {
    let family: String
    let raw: String
    let expected: String
    let training: [String]
    let tests: [String]
    let controls: [String]

    func original(_ pattern: String) -> String { pattern.replacingOccurrences(of: "%", with: raw) }
    func desired(_ pattern: String) -> String { pattern.replacingOccurrences(of: "%", with: expected) }
}

func examples() -> [Term] {
    let starts = ["Alv", "Fen", "Bren", "Cor", "Tav", "Jor", "Kir", "Zur"]
    let ends = ["arel", "emar", "irius", "oral", "abel", "urell", "ivan", "orin"]
    let first = Array("BPVFTJQR")
    let second = Array("DZKVWPXY")
    let third = Array("NCXHRQMW")
    var terms = [Term]()
    for i in 0..<64 {
        let x = i / 8, y = i % 8
        let letters = [first[x], second[y], third[(x * 3 + y) % 8]].map(String.init)
        terms.append(Term(family: "automatic", raw: letters.joined(separator: " "), expected: letters.joined(),
            training: ["We should patch the % library tonight.", "Have they upgraded the % software?"],
            tests: ["The new package needs % to run.", "Try the % engine on another server."],
            controls: ["Mark the campsite with % before the hike.", "My initials are % on the server.",
                       "Spell % for the software team.", "The package has a % J label."]))
        let left = starts[x] + ends[y]
        let right = starts[(x + 5) % 8] + ends[(y + 3) % 8]
        terms.append(Term(family: "compound", raw: right + " Wave", expected: right + "Wave",
            training: ["We signed up for % today."],
            tests: ["The bus to % is ready.", "Have you tried %’s new service?"],
            controls: ["The quotation is “%” in the article.", "Please write % verbatim.",
                       "She spelled % slowly.", "Use the passphrase for %."]))
        let alternate = starts[x] + String(ends[y].prefix(1)) + "n" + ends[y].dropFirst()
        terms.append(Term(family: "name", raw: left, expected: alternate,
            training: ["We sent the letter to % yesterday.", "Have you heard from % yet?"],
            tests: ["Could we meet % at the museum?", "The red scarf is %'s favorite."],
            controls: ["The ticket was for %ton.", "The note says ‘%’ in blue.",
                       "Do you know the login password for %?", "He asked me to spell %."]))
    }
    return terms
}

func run() throws {
    let terms = examples()
    precondition(terms.count == 192 && Set(terms.map(\.raw)).count == terms.count)
    let taught = Set(terms.flatMap { term in term.training.map(term.original) })
    let probes = terms.flatMap { term in (term.tests + term.controls).map(term.original) }
    precondition(taught.isDisjoint(with: probes) && Set(probes).count == probes.count)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Dictator-novel-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = LearningFile(directory: dir)
    let baseline = PersonalizationIndex()
    let context = LearningContext(style: .general, bundle: "example.notes")
    let options = WritingOptions()
    func predict(_ raw: String, _ index: PersonalizationIndex) -> String {
        let guidance = index.select(raw, context: context, options: options)
        return Cleanup.apply(raw, options: options, guidance: guidance)
    }

    var data = LearningLedger()
    for term in terms {
        for pattern in term.training {
            let raw = term.original(pattern)
            let guide = PersonalizationIndex(rules: data.rules).select(raw, context: context, options: options)
            let final = Cleanup.apply(raw, options: options, guidance: guide)
            let input = ReviewInput(raw: raw, final: final, options: options, bundle: context.bundle,
                                    applied: guide?.applied(in: final, raw: raw) ?? [],
                                    considered: guide?.considered ?? [], supplementalBytes: guide?.bytes ?? 0)
            guard let report = AutonomousReview.evaluate(input, rules: data.rules) else {
                throw AppError("Unexpected exclusion in the generated training data.")
            }
            data.delivered(input.id, considered: input.considered, applied: input.applied, observable: true)
            data.reviewed(report, milliseconds: 0)
            if term.family != "automatic" && final != term.desired(pattern) {
                data.edited(input.id, inserted: final, edited: term.desired(pattern), context: context, applied: input.applied)
            }
        }
    }
    try store.save(data)
    let restored = try store.load()
    precondition(restored == data)
    let trained = PersonalizationIndex(rules: restored.rules)
    print("Generated \(terms.count) terms, \(taught.count) training statements, \(probes.count) disjoint probes. Active after reload \(trained.activeCount).")
    var failures = 0
    for family in ["automatic", "compound", "name"] {
        var before = 0, after = 0, total = 0, controls = 0, beforeControls = 0, afterControls = 0, newHarm = 0
        for term in terms where term.family == family {
            for format in term.tests {
                let text = term.original(format), target = term.desired(format)
                let original = predict(text, baseline), current = predict(text, trained)
                total += 1
                if original == target { before += 1 }
                if current == target { after += 1 }
                else { print("Miss \(family) \(text.debugDescription) produced \(current.debugDescription)") }
            }
            for format in term.controls {
                let text = term.original(format), original = predict(text, baseline), current = predict(text, trained)
                controls += 1
                if original == text { beforeControls += 1 }
                if current == text { afterControls += 1 }
                if current != original && current != text {
                    newHarm += 1
                    print("Unintended change \(family) \(text.debugDescription) produced \(current.debugDescription)")
                }
            }
        }
        print("Group \(family) exact \(before)/\(total) → \(after)/\(total), controls \(beforeControls)/\(controls) → \(afterControls)/\(controls), new harm \(newHarm).")
        if after <= before || after != total || afterControls != controls || newHarm > 0 { failures += 1 }
    }
    if failures != 0 { throw AppError("Unexpected generalization or control failure.") }
}

do { try run() } catch { print("Failed \(error)"); exit(1) }
