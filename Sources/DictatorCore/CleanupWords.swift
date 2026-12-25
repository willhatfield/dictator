import Foundation

/// A transient set of ASCII words used only to skip expensive English passes.
/// The real parsers still check spelling, context, locale and boundaries. A
/// non-ASCII character may split a word here, never in the returned text.
struct CleanupWords {
    private var words = Set<String>()
    private(set) var hasDigit = false

    init(_ text: String) {
        let data = text.lowercased().utf8
        var start = data.startIndex
        var i = start
        while i < data.endIndex {
            let c = data[i]
            let next = data.index(after: i)
            if !(97...122).contains(c) {
                if i > start { words.insert(String(decoding: data[start..<i], as: UTF8.self)) }
                if (48...57).contains(c) { hasDigit = true }
                start = next
            }
            i = next
        }
        if start < data.endIndex { words.insert(String(decoding: data[start...], as: UTF8.self)) }
        // ICU's \d is not limited to ASCII.
        if !hasDigit, data.contains(where: { $0 >= 128 }) {
            hasDigit = text.unicodeScalars.contains(where: CharacterSet.decimalDigits.contains)
        }
    }

    func has(_ word: String) -> Bool { words.contains(word) }
    func any(_ triggers: Set<String>) -> Bool { !words.isDisjoint(with: triggers) }
}
