// Compile against either release's DictatorCore with Scripts/evaluate-writing.sh.
// The original build knows only the Mail bundle and single-line flag.
import Foundation
import DictatorCore

struct Sample: Decodable {
    let category: String, profile: String, input: String, expected: String

    var settings: WritingOptions {
        var settings = WritingPreferences()
        if profile == "subject" {
            #if ORIGINAL
            return settings.resolve(bundle: "com.apple.mail", email: true, singleLine: true)
            #else
            return settings.resolve(bundle: "com.apple.mail", email: true, singleLine: true, field: .subject)
            #endif
        }
        if profile == "verbatim" { settings.mode = .verbatim }
        settings.fallback = WritingProfile.preset(WritingStyle(rawValue: profile) ?? .general).id
        return settings.resolve()
    }
}

struct Totals {
    var positives = 0, negatives = 0, changed = 0, fixed = 0, harmed = 0
    var delta = 0, words = 0, faithful = 0
    var times = [Double]()
    var count: Int { positives + negatives }

    mutating func add(_ test: Sample, output: String, ms: [Double]) {
        times += ms
        if test.input != test.expected {
            positives += 1
            if output == test.expected { fixed += 1 }
        } else {
            negatives += 1
            if output != test.expected { harmed += 1 }
        }
        if output != test.input { changed += 1 }
        let reference = test.expected
        words += reference.split(whereSeparator: \.isWhitespace).count
        // Lexical preservation proxy. Ignore punctuation, whitespace and case, including list markers.
        if reference.filter({ $0.isLetter || $0.isNumber }).lowercased() ==
            output.filter({ $0.isLetter || $0.isNumber }).lowercased() { faithful += 1 }
        func pieces(_ text: String) -> [String] {
            var result = [String](), word = ""
            for c in text + " " {
                if c.isLetter || c.isNumber { word.append(c); continue }
                if !word.isEmpty { result.append(word); word = "" }
                if c != " " { result.append(String(c)) }
            }
            return result
        }
        let desired = pieces(reference)
        var row = Array(0...desired.count)
        for item in pieces(output) {
            var previous = row[0]
            row[0] += 1
            for i in desired.indices {
                let old = row[i+1]
                row[i+1] = min(row[i]+1, old+1, previous + (desired[i] == item ? 0 : 1))
                previous = old
            }
        }
        delta += row.last!
    }

    func report(_ name: String) {
        let samples = times.sorted()
        func metric(_ value: Double) -> String { String(format: "%.3f", value) }
        func percentile(_ value: Double) -> String { metric(samples[Int(ceil(Double(samples.count)*value))-1]) }
        print("\(name) exact \(fixed + negatives - harmed)/\(count) · changed precision \(fixed)/\(changed) · recall \(fixed)/\(positives) · false changes \(harmed)/\(negatives) · lexical \(faithful)/\(count) · \(delta) token edits/\(words) words (\(metric(1000*Double(delta)/Double(words)))/k) · median/p95 \(percentile(0.5))/\(percentile(0.95)) ms")
    }
}

let dataset = CommandLine.arguments.dropFirst(2).first ?? "Evaluation/writing.json"
let cases = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: URL(fileURLWithPath: dataset)))
precondition(!cases.isEmpty, "Empty writing evaluation")
let repetitions = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 5
Cleanup.prewarm()
var summary = [String: Totals]()
for (i, test) in cases.enumerated() {
    let options = test.settings
    let text = Cleanup.apply(test.input, options: options)
    var times = [Double]()
    for _ in 0..<max(1, repetitions) {
        let start = uptime()
        let repeatText = Cleanup.apply(test.input, options: options)
        times.append((uptime() - start) * 1_000)
        precondition(repeatText == text, "unstable result \(i)")
    }
    if text != test.expected { print("FAIL \(i+1) \(test.category) " + text.replacingOccurrences(of: "\n", with: "↩")) }
    summary[test.category, default: Totals()].add(test, output: text, ms: times)
    summary["total", default: Totals()].add(test, output: text, ms: times)
}
for key in summary.keys.sorted() { summary[key]!.report(key) }

