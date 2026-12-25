import Foundation
import DictatorCore

extension Bench {
    /// Known text only. Include both cold setup and warm end-to-end formatting
    /// in a separate run so recognition and editor latency cannot be confused.
    static func writingBench() async throws {
        let message = "Um I think we should go tomorrow at three thirty PM."
        let email = "Dear Professor Lee, I finished the report and attached the plots we discussed. The data look consistent with last week's measurements. Separately, could I stop by during office hours next Wednesday? Kind regards, Will."
        let request = "Context: the app uses a local model and a native text editor. Requirements: preserve the selected range and avoid clipboard conflicts. Test plan: cover the first recording and repeat with the microphone disconnected."
        let sections = [
            "The reactor temperature was stable during the entire run. The control valve kept the pressure within the range we expected. We need to collect another sample before we can confirm the final concentration of the solution.",
            "On a separate note, the next soccer game is in Madison. The team is traveling together on the afternoon bus. We need to confirm the exact departure time with the coach before booking tickets.",
            "Moving on to the software project, the compiler now accepts the revised syntax. Every test passed except the one that checks file permissions. We can resolve that issue by changing the location of the temporary folder.",
            "The vegetable garden needs more water during the summer. Potatoes and carrots grow well in deep soil. We planted the seeds last week and covered them carefully to protect the new roots from the cold."
        ]
        let long = Array(repeating: sections, count: 5).flatMap { $0 }.joined(separator: " ")
        let start = uptime()
        _ = await Cleanup.applyTimed(message, options: WritingOptions())
        print(String(format: "Cold short cleanup %.2f ms", (uptime() - start) * 1_000))
        Cleanup.prewarm()
        for (name, text, style) in [("Short", message, WritingStyle.messaging), ("Email", email, .email),
                                   ("Prompt", request, .prompt), ("Extended", long, .document)] {
            var prefs = WritingPreferences()
            prefs.fallback = WritingProfile.preset(style).id
            let options = prefs.resolve()
            var timings = [Double]()
            var maxBlocks = 0, minBlocks = Int.max
            for _ in 0..<(name == "Extended" ? 20 : 60) {
                let start = uptime()
                let result = await Cleanup.applyTimed(text, options: options)
                timings.append((uptime() - start) * 1000)
                let blocks = result.components(separatedBy: "\n\n").count
                maxBlocks = max(blocks, maxBlocks)
                minBlocks = min(blocks, minBlocks)
                if name == "Extended" && result.replacingOccurrences(of: "\n\n", with: " ") != text {
                    throw AppError("Unexpected wording change in long passage")
                }
                if name == "Short" && result != "I think we should go tomorrow at 3:30 PM." { throw AppError("Unexpected short cleanup") }
            }
            timings.sort()
            let words = text.split(separator: " ").count
            let p95 = timings[Int(ceil(Double(timings.count) * 0.95)) - 1]
            print("\(name) · \(words) words · \(minBlocks)–\(maxBlocks) blocks · \(timings.count) trials · " +
                  String(format: "%.2f ms median · %.2f ms p95 · %.2f ms max", median(timings), p95, timings.last!))
            if name != "Short" && minBlocks < 2 { throw AppError("Structure missing for \(name)") }
        }
    }
}
