import XCTest
import DictatorCore

final class WritingCorpusTests: XCTestCase {
    private struct Sample: Decodable {
        let category: String, input: String, expected: String, profile: String
    }

    func testPairedWritingEvaluation() throws { try check("writing", count: 223) }
    func testChallengeSet() throws { try check("challenge", count: 110) }

    private func check(_ name: String, count: Int) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Evaluation/\(name).json")
        let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: file))
        XCTAssertEqual(samples.count, count)
        for (i, sample) in samples.enumerated() {
            var settings = WritingPreferences()
            if sample.profile == "verbatim" { settings.mode = .verbatim }
            settings.fallback = WritingProfile.preset(WritingStyle(rawValue: sample.profile) ?? .general).id
            let options = sample.profile == "subject"
                ? settings.resolve(bundle: "com.apple.mail", email: true, singleLine: true, field: .subject) : settings.resolve()
            XCTAssertEqual(Cleanup.apply(sample.input, options: options), sample.expected,
                           "Case \(i + 1), \(sample.category) – \(sample.input)")
        }
    }
}

