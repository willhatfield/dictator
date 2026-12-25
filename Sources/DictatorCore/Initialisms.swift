import Foundation

enum Initialisms {
    // Orthographies are prior knowledge, not substitutions for arbitrary
    // fragments. A new sequence can also be licensed by its local syntax.
    private static let known = Set("""
    AI ML NLP LLM GPT API SDK IDE UI UX QA SRE CLI GUI CPU GPU TPU NPU RAM ROM SSD HDD USB HDMI LCD OLED
    HDR ARM X86 AMD IBM PC OS DNS HTTP HTTPS HTML CSS XML JSON CSV YAML SQL SSH TLS SSL URL URI IP TCP UDP FTP
    PDF PNG JPEG JPG SVG GIF MP3 MP4 WAV OCR STT TTS ASR VAD TDT CNN RNN RAG GAN VR AR XR GPU FPGA DSP PCB LAN
    WAN CDN AWS GCP SaaS CI CD MVP FAQ ETA RSVP RSVP ASAP CEO CFO CTO COO VP PR HR IT ID PIN QR ATM GPS VPN SIM
    SMS MMS VOIP IoT iOS GPA SAT ACT MBA PhD BS MS BA MA STEM TA UW MIT UCLA NCAA NBA NHL NFL MLB FIFA ECNL USSF
    UEFA MLS USA UK EU UN FBI CIA IRS NIH FDA EPA CDC NASA IEEE ACM ACM CS CV RGB BGP CRM ERP KPI ROI RD CAD CFD
    PCI PCIe NVMe DDR PCI-X SATA AMD AVX ECC SIMD AIChE CSTR PFR VLE LLE BPE CSS JSX TSX JS TS GPU CUDA MPS ANE OCR URL TCP SQL TSV SDK DNA RNA WHO BBC CNN NATO
    """.split(whereSeparator: \.isWhitespace).map { $0.uppercased() })
    private static let casing = ["PCIE":"PCIe", "NVME":"NVMe", "IOS":"iOS", "PHD":"PhD", "AICHE":"AIChE", "IOT":"IoT", "SAAS":"SaaS",
                                 "MACOS":"macOS", "IPADOS":"iPadOS", "TVOS":"tvOS", "WATCHOS":"watchOS"]
    private static let digits = ["zero":"0", "one":"1", "two":"2", "three":"3", "four":"4", "five":"5", "six":"6",
                                 "seven":"7", "eight":"8", "nine":"9"]
    private static let candidate = #"(?<![\w@/])(?:[a-z][ \t.·–-]{1,3}){1,9}[a-z](?:['’]?s)?(?![\w@/])"#
    private static let cue = #"(?<![\w@/])(?:[a-z][. \t·–-]{1,3}[a-z](?:['’]?s)?\b|mac +o ?s\b|ipad +o ?s\b|gpt +(?:four|five|three|[0-9])\b|m +(?:one|two|three|four|five|six|\d)\b|chat\s+gpt\b)"#
    private static let environment = #"\b(?:abbreviation|acronym|initialism|short for|abbreviated|referred to as|known as|called)(?: (?:is|as))? *$"#
    private static let technicalHead = #"^\s*(?:protocol|standard|processor|chip|compiler|architecture|codec|model|interface|algorithm|framework|syntax|format|endpoint|adapter|specification|abbreviation|acronym)\b"#
    private static let hardware = #"\b(?:macbook|mac|macos|imac|mac mini|mac studio|apple|chip|silicon|ipad|processor|unified memory)\b"#
    private static let skip = #"\b(?:variables?|matrix|matrices|axis|axes|triangle|side lengths?|initials?|spell(?:ed|ing)?|alphabet|letter by letter|separate letters|chapter|answer choices|multiple choice|vitamins?|blood type|in order|musical notes?|major chord)\b|(?:^| )[\p{L}] ?(?:=|\+|×|÷|≈|≥|≤)"#

    static func permitsLearning(_ text: String) -> Bool {
        !text.hasCleanupMatch(skip) && !text.hasCleanupMatch(#"\b(?:name tags?|initialed|model [A-Z] [A-Z]{2} (?:and|or)|matrix|columns?|axes|coordinates?|letters?)\b|[=+÷×±<>]"#)
    }

    // Only partial tokenizations of a repeatedly observed three-letter term.
    // Exclude single-word pronouns, articles and a standalone word or known
    // two-letter abbreviation on either side. Never infer new letters.
    private static let separate: Set<String> = Set("""
    A I AD AH AM AN AS AT AX BE BY DO GO HE HI IF IN IS IT ME MY NO OF OH OK ON OR SO TO UP US WE YE YO
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func partialForms(_ term: String) -> [String] {
        guard term.count == 3, term.utf8.allSatisfy({ (65...90).contains($0) }) else { return [] }
        return [1,2].compactMap { offset in
            let left = String(term.prefix(offset)), right = String(term.dropFirst(offset))
            guard !separate.contains(left), !separate.contains(right),
                  !known.contains(left), !known.contains(right) else { return nil }
            return left + " " + right
        }
    }

    static func normalize(_ text: String, preserveNumbers: Bool) -> String {
        guard text.hasCleanupMatch(cue) else { return text }
        var output = text
        if !text.hasCleanupMatch(skip) {
            output = output.changing(#"(?<![\w@/])(mac|ipad|watch|tv) o[ .-]?s\b"#) {
                casing[$0[1].uppercased() + "OS"] ?? $0[0]
            }.changing(#"\ba[ .-]+i[ .-]+ch[ .-]+e\b"#) { _ in "AIChE" }
            output = sequences(output)
            output = output.changing(#"\b(chat|open|swift) (gpt|ai|ui)(s|['’]s)?\b"#) {
                let phrase = ($0[1]+$0[2]).lowercased()
                guard let preferred = ["chatgpt":"ChatGPT","openai":"OpenAI","swiftui":"SwiftUI"][phrase] else { return $0[0] }
                return preferred + $0[3]
            }.changing(#"\buw[ –-]+madison\b"#) { _ in "UW–Madison" }
        }
        if !preserveNumbers {
            let series = #"(one|two|three|four|five|six|seven|eight|nine|[1-9])"#
            output = output.changing(#"\b((?:chat)?gpt) +"# + series + #"\b"#) {
                ($0[1].lowercased() == "gpt" ? "GPT-" : "ChatGPT-") + (digits[$0[2].lowercased()] ?? $0[2])
            }
            let apple = text.hasCleanupMatch(hardware)
            output = output.changing(#"(?<![\w@/])m +"# + series + #"(?: +(pro|max|ultra))?\b"#) {
                guard apple || !$0[2].isEmpty else { return $0[0] }
                return "M" + (digits[$0[1].lowercased()] ?? $0[1]) + ($0[2].isEmpty ? "" : " " + $0[2].capitalized)
            }
        }
        return output
    }

    private static func sequences(_ text: String) -> String {
        let source = text as NSString
        var out = "", cursor = 0
        for hit in text.cleanupMatches(candidate) {
            let start = hit.range.location
            guard start >= cursor else { continue }
            let raw = source.substring(with: hit.range)
            let left = source.substring(with: NSRange(location: max(0,start-50), length: min(50,start)))
            var end = hit.range.upperBound
            let hasPeriod = end < source.length && source.character(at: end) == 46
            let look = hasPeriod ? end + 1 : end
            let right = source.substring(with: NSRange(location: look, length: min(50,source.length-look)))
            // Dotted hostnames, file extensions and partial identifiers.
            if hasPeriod && right.first?.isLetter == true || left.last == "@" || left.last == "/" { continue }
            var base = raw, suffix = ""
            if base.lowercased().hasSuffix("'s") || base.lowercased().hasSuffix("’s") {
                suffix = String(base.suffix(2))
                base.removeLast(2)
            } else if base.last?.lowercased() == "s", base.dropLast().last?.isLetter == true {
                suffix = "s"
                base.removeLast()
            }
            let parts = base.split { !$0.isLetter }
            guard parts.count >= 2, parts.allSatisfy({ $0.count == 1 }) else { continue }
            if parts.count == 2, base.contains("."),
               right.hasCleanupMatch(#"^ +(?-i:\p{Lu}\p{Ll}+)\b"#),
               left.isEmpty || left.hasCleanupMatch(#"(?-i:\p{Lu}\p{Ll}+) +$"#) { continue }
            let licensed = left.hasCleanupMatch(environment) || right.hasCleanupMatch(technicalHead)
            // "a P D F", "the U I I tested", or two adjacent initialisms.
            // Prefer a full match, then a known suffix or prefix. Don't eat
            // surrounding single-letter words such as "I" or "a".
            var replacements = [String]()
            var index = 0
            while index < parts.count {
                var selected: (String, Int)?
                if parts.count-index >= 2 {
                    for length in stride(from: parts.count-index, through: 2, by: -1) {
                        let group = parts[index..<(index+length)]
                        let key = group.joined().uppercased()
                        let confirmed = known.contains(key)
                        let independent = licensed && length >= 3 && group.allSatisfy({ $0.first?.isUppercase == true }) &&
                            !(length >= 4 && group.first?.lowercased() == "a" && known.contains(group.dropFirst().joined().uppercased()))
                        if confirmed || independent {
                            if key == "AI" && group.first == "a" && group.last == "I" && !licensed && !left.isEmpty { continue }
                            selected = (casing[key] ?? key, length)
                            break
                        }
                    }
                }
                if let selected { replacements.append(selected.0); index += selected.1 }
                else if ["i","a"].contains(parts[index].lowercased()) {
                    replacements.append(String(parts[index])); index += 1
                } else { break }
            }
            guard index == parts.count, replacements.count < parts.count else { continue }
            if hasPeriod && (base.contains(".") || left.isEmpty) &&
                !right.hasCleanupMatch(#"^ +(?-i:[A-Z][a-z]+)\b"#) { end += 1 }
            out += source.substring(with: NSRange(location: cursor, length: start-cursor))
            out += replacements.joined(separator: " ") + suffix
            cursor = end
        }
        if cursor == 0 { return text }
        return out + source.substring(from: cursor)
    }

    static func standalone(_ token: String) -> Bool {
        guard token.count <= 18 else { return false }
        if known.contains(token) || casing.values.contains(token) { return true }
        if token.hasSuffix("s") && known.contains(String(token.dropLast())) { return true }
        return token.hasCleanupMatch(#"^(?:M\d+(?: Pro| Max| Ultra)?|(?:Chat)?GPT-\d(?:\.\d)?)$"#)
    }
}

