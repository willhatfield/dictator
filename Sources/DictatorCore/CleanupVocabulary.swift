import Foundation

public enum OutputMode: String, CaseIterable, Codable, Sendable {
    case automatic, plain, unicode, latex, programming

    public var title: String {
        switch self {
        case .automatic: "Automatic"
        case .plain: "Plain text"
        case .unicode: "Mathematical Unicode"
        case .latex: "LaTeX"
        case .programming: "Programming"
        }
    }
}

public struct VocabularyEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var phrase: String
    public var aliases: [String]

    public init(id: UUID = UUID(), phrase: String, aliases: [String] = []) {
        self.id = id
        self.phrase = phrase
        self.aliases = aliases
    }

    public static let defaults: [VocabularyEntry] = {
        func term(_ phrase: String, _ aliases: String...) -> VocabularyEntry {
            VocabularyEntry(phrase: phrase, aliases: aliases)
        }
        return [
            term("UW–Madison", "uw madison", "u w madison", "w madison", "uw-madison", "uw—madison"),
            term("ECNL", "e c n l", "e.c.n.l"),
            term("Navier–Stokes", "navier stokes", "navier-stokes", "navier's stokes", "navy air stokes", "navy a stokes"),
            term("Reynolds number", "reynold's number", "reynolds' number", "reynold number"),
            term("Nusselt number", "nusselt's number", "new salt number", "new selt number", "nussel number", "nusslet number"),
            term("Prandtl number", "prandtl's number", "prandtle number", "prandall number", "prandle number", "prandial number"),
            term("Sherwood number", "sherwood's number", "sure wood number"),
            term("Grashof number", "grashoff number", "grass hoff number", "grashof's number"),
            term("Schmidt number", "schmitt number", "schmidt's number", "smith number"),
            term("Biot number", "biot's number", "bee oh number", "bio number"),
            term("Fourier's law", "fourier law", "fouriers law"),
            term("Fick's laws", "ficks laws", "fick laws", "fix laws"),
            term("Fick's law", "ficks law", "fick law", "fix law"),
            term("Raoult's law", "raoult law", "raoul's law", "raoults law", "raul's law", "rault's law"),
            term("Henry's law", "henrys law", "henry law"),
            term("Gibbs free energy", "gibb's free energy", "gibbs' free energy", "gibs free energy"),
            term("Fugacity", "fugassity"), term("Enthalpy", "enthalpie"), term("Entropy"),
            term("Stoichiometry", "stochiometry", "stoikiometry"), term("Thermodynamics"),
            term("Vapor–liquid equilibrium", "vapor liquid equilibrium", "vapour liquid equilibrium", "vapor-liquid equilibrium", "vapour-liquid equilibrium"),
            term("CSTR", "c s t r", "c.s.t.r"), term("PFR", "p f r", "p.f.r"),
            term("VLE", "v l e", "v.l.e"), term("LLE", "l l e", "l.l.e"),
            term("MATLAB", "mat lab", "math lab"), term("Aspen Plus", "aspen +"),
            term("ExxonMobil", "exxon mobile", "exxon mobil", "exon mobile", "exxonmobile"),
            term("Python"), term("JavaScript", "java script"), term("TypeScript", "type script"),
            term("Swift"), term("C++", "c plus plus", "c + +"), term("RISC-V", "risk five", "risk 5", "risc five", "risc v", "risc 5", "riscv", "risk-v", "risc-5"),
            term("GitHub", "git hub"), term("Git"), term("NumPy", "num pie", "num py", "numb pie", "numpy"),
            term("PyTorch", "pie torch", "py torch", "pytorch"), term("Pandas"),
            term("API", "a p i", "a.p.i"), term("JSON", "j son", "jay son", "j s o n"),
            term("SQL", "s q l", "s.q.l"), term("PostgreSQL", "postgres sql", "postgre sql", "postgres q l", "postgre s q l", "postgres sequel"),
            term("Docker"), term("Kubernetes", "kuber netes", "k eight s"), term("Big O notation", "big oh notation", "big zero notation"),
            term("ChatGPT", "chat gpt", "chat g p t"), term("Codex"), term("OpenAI", "open ai", "open a i")
        ]
    }()
}

public struct LearnedCorrection: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var original: String
    public var replacement: String
    public var count: Int
    public var observedAt: Date

    public enum Review: String, Codable, Sendable { case pending, approved, rejected }
    public var review: Review?
    // Legacy decoding only. Current corrections live in the personalization store.
    public var active: Bool { review == .approved || review == nil && count >= 3 }
    public var suggested: Bool { !active && review != .rejected && count >= 3 }
    public var expired: Bool { !active && observedAt.timeIntervalSinceNow <= -30 * 86_400 }

    public init(id: UUID = UUID(), original: String, replacement: String, count: Int = 1, observedAt: Date = Date(), review: Review? = nil) {
        self.review = review
        self.id = id
        self.original = original
        self.replacement = replacement
        self.count = count
        self.observedAt = observedAt
    }
}

// Match literal words, never user-provided regular expressions. Keep addresses and
// dotted identifiers intact. Replacements cannot recursively activate another rule.
struct VocabularyMatcher {
    private struct Rule {
        let tokens: [String]
        let phrase: String
        var preservePossessive = false
    }

    static let standard = VocabularyMatcher(VocabularyEntry.defaults, [])
    private static let commonNouns: Set<String> = [
        "Fugacity", "Enthalpy", "Entropy", "Stoichiometry", "Thermodynamics", "Vapor–liquid equilibrium"
    ]
    private var rules = [String: [Rule]]()
    private(set) var terms = Set<String>()

    private static let tokens = #"(?:https?://|www\.)\S++|(?<![\w.+-])[\w.+-]++@[\w.-]++|(?<![\w-])[\w-]++(?:\.[\w-]++)++(?:/\S++)?|\w++(?:['’]\w++)*+(?:\+\+|#)?|\S"#

    static func key(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    static func tokenize(_ text: String) -> [(key: String, range: NSRange)] {
        let source = text as NSString
        return text.cleanupMatches(tokens).map {
            (key(source.substring(with: $0.range)), $0.range)
        }
    }

    /// Match delivered phrases at the same boundaries as the foreground
    /// matcher. A surname starting with a first name is a different word.
    struct TokenSequence {
        private let text: NSString
        private let words: [(key: String, range: NSRange)]
        init(_ value: String) {
            text = value as NSString
            words = VocabularyMatcher.tokenize(value)
        }

        func occurrences(of phrase: String, exactCase: Bool = false, limit: Int = 2) -> Int {
            let keys = VocabularyMatcher.tokenize(phrase).map(\.key)
            guard let first = keys.first, keys.count <= words.count, limit > 0 else { return 0 }
            var count = 0
            for i in 0...(words.count - keys.count) where words[i].key == first {
                guard keys.indices.dropFirst().allSatisfy({ words[i + $0].key == keys[$0] }) else { continue }
                if exactCase || keys.count > 1 {
                    let start = words[i].range.location
                    let length = words[i + keys.count - 1].range.upperBound - start
                    let value = text.substring(with: NSRange(location: start, length: length))
                    if value.contains(where: \.isNewline) || (exactCase && value != phrase) { continue }
                }
                count += 1
                if count == limit { break }
            }
            return count
        }

        func contains(_ phrase: String, exactCase: Bool = false) -> Bool {
            occurrences(of: phrase, exactCase: exactCase, limit: 1) > 0
        }
    }

    init(_ entries: [VocabularyEntry], _ learned: [LearnedCorrection]) {
        var byKey = [[String]: String]()
        func add(_ raw: String, variants: [String]) {
            let phrase = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return }
            terms.insert(phrase)
            for variant in variants {
                let words = Self.tokenize(variant).map(\.key)
                guard !words.isEmpty else { continue }
                byKey[words] = phrase
            }
        }
        // A tied pair of conflicting learned rules is insufficient evidence.
        let eligible = learned.filter(\.active)
        for group in Dictionary(grouping: eligible, by: { Self.key($0.original) }).values {
            guard let best = group.max(by: { $0.count < $1.count }),
                  !group.contains(where: { $0.count == best.count && $0.replacement != best.replacement })
            else { continue }
            add(best.replacement, variants: [best.original])
        }
        // Prefer explicit dictionary terms over suggestions. A personal
        // alias at the front of the list takes precedence over a built-in.
        for entry in entries.reversed() {
            add(entry.phrase, variants: [entry.phrase] + entry.aliases)
        }
        // The tokenizer deliberately keeps contractions whole. Derive a
        // possessive only for names and terms, never over an explicit alias.
        let contractions: Set<String> = ["it", "he", "she", "that", "this", "there", "here", "who", "how",
                                         "what", "where", "when", "why", "let", "one", "someone", "everyone"]
        for (tokens, phrase) in byKey {
            rules[tokens[0], default: []].append(Rule(tokens: tokens, phrase: phrase))
            guard let end = tokens.last, end.count > 1, end.allSatisfy({ $0.isLetter || $0.isNumber }),
                  !contractions.contains(end), phrase.contains(where: \.isUppercase),
                  phrase.last?.isLetter == true, !Self.key(phrase).hasSuffix("'s") else { continue }
            var possessive = tokens
            possessive[possessive.count - 1] += "'s"
            guard byKey[possessive] == nil else { continue }
            rules[possessive[0], default: []].append(Rule(tokens: possessive, phrase: phrase, preservePossessive: true))
        }
        for key in rules.keys {
            rules[key]?.sort { $0.tokens.count > $1.tokens.count }
        }
    }

    func applying(to text: String, guidance: CleanupGuidance? = nil) -> String {
        let words = Self.tokenize(text)
        let source = text as NSString
        var output = ""
        var cursor = 0, i = 0
        func dictionaryRule(at i: Int) -> Rule? {
            rules[words[i].key]?.first(where: { candidate in
                let end = i + candidate.tokens.count
                guard end <= words.count else { return false }
                for j in candidate.tokens.indices.dropFirst() {
                    let pluralNumber = i + j == end - 1 && candidate.phrase.hasSuffix(" number") &&
                        candidate.tokens[j] == "number" && words[i + j].key == "numbers"
                    guard candidate.tokens[j] == words[i + j].key || pluralNumber else { return false }
                    let gap = NSMaxRange(words[i + j - 1].range)
                    if words[i + j].range.location > gap,
                       source.substring(with: NSRange(location: gap, length: words[i + j].range.location - gap)).contains("\n") {
                        return false
                    }
                }
                // Avoid interpreting a financial risk or everyday adjective as a technology.
                let next = end < words.count ? words[end].key : ""
                if candidate.phrase == "RISC-V", words[i].key == "risk",
                   ["dollars", "bucks", "percent", "%", "hundred", "thousand", "million", "times"].contains(next) {
                    return false
                }
                if candidate.phrase == "Swift", ["response", "action", "reply", "recovery", "kick", "change", "decision"].contains(next) {
                    return false
                }
                if candidate.phrase == "Pandas", i > 0, ["giant", "red", "baby", "the"].contains(words[i-1].key) {
                    return false
                }
                if candidate.phrase == "UW–Madison", words[i].key == "w", ["street", "st", "avenue", "ave"].contains(next) {
                    return false
                }
                return true
            })
        }
        while i < words.count {
            let start = words[i].range.location
            let base = dictionaryRule(at: i)
            // A supplied dictionary spelling always wins. Match all personal
            // operands on the original token stream so edits cannot cascade.
            // Check inside the match too, e.g. the second word may begin a
            // dictionary alias. Only look ahead if an instruction matched.
            if base == nil, let (item, spelling) = guidance?.match(in: words, at: i, source: source),
               !((i+1)..<(i+item.keys.count)).contains(where: { dictionaryRule(at: $0) != nil }) {
                output += source.substring(with: NSRange(location: cursor, length: start-cursor))
                output += spelling
                i += item.keys.count
                cursor = words[i-1].range.upperBound
                guidance?.record(item.id)
                continue
            }
            guard let rule = base else { i += 1; continue }
            output += source.substring(with: NSRange(location: cursor, length: start - cursor))
            let commonNoun = Self.commonNouns.contains(rule.phrase) && i > 0 &&
                ![".", "!", "?"].contains(words[i - 1].key)
            output += commonNoun ? rule.phrase.lowercased() : rule.phrase
            i += rule.tokens.count
            if rule.preservePossessive {
                output += source.substring(with: words[i - 1].range).suffix(2)
            }
            if words[i - 1].key == "numbers", rule.phrase.hasSuffix(" number") { output += "s" }
            cursor = NSMaxRange(words[i - 1].range)
            // The final stop in a dotted alias can belong to the initialism
            // itself ("A.P.I. for …"). Keep a true sentence boundary.
            if cursor + 2 < source.length, source.character(at: cursor) == 46,
               source.character(at: cursor+1) == 32,
               (97...122).contains(source.character(at: cursor+2)),
               rule.phrase.allSatisfy(\.isUppercase),
               rule.tokens.last?.filter({ $0 == "." }).count ?? 0 >= 1 {
                cursor += 1
            }
        }
        if cursor == 0 { return text }
        output += source.substring(from: cursor)
        return output
    }
}
