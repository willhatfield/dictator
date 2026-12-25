import DictatorCore
import Foundation

let file = URL(fileURLWithPath: "Evaluation/spellings.json")
let choices = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
for _ in 0..<3 {
    for row in choices {
        precondition(row.count == 3)
        let d = RuleDefinition(original: row[0], replacement: row[1])
        for use in [false, true] {
            guard let query = SpellingRequest(id: UUID(), definition: d, text: row[2], guided: use)
            else { fatalError("Invalid test case") }
            print(String(decoding: try encoder.encode(query), as: UTF8.self))
        }
    }
}
