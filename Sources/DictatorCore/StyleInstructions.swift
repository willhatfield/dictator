import Foundation

/// A local, inspectable translation of saved instructions into formatting
/// options. Neither spoken text nor nearby text ever enters this parser.
public struct InstructionReport: Equatable, Sendable {
    public var recognized = [String]()
    public var unsupported = [String]()
}

extension WritingOptions {
    public func typography(_ text: String) -> String {
        var result = text
        if straightQuotes {
            result = result.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
                .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
        }
        if avoidEmDashes {
            result = result.changing(#"[ ]*—[ ]*"#) { _ in " - " }
        }
        return result
    }

    @discardableResult
    public mutating func applyInstructions(_ source: String) -> [String] {
        interpret(source).unsupported
    }

    /// Keep instructions such as “spell A and B as A&B” intact. Separate
    /// independent style clauses only when another instruction verb follows.
    public mutating func interpret(_ source: String) -> InstructionReport {
        var report = InstructionReport()
        for segment in source.prefix(4096).split(whereSeparator: { $0.isNewline || $0 == ";" }) {
            let text = String(segment).trimmedForCleanup
            if text.isEmpty { continue }
            if let term = Self.spellingDirective(text) {
                instructionTerms.append(term)
                report.recognized.append((term.aliases.first ?? "") + " → " + term.phrase)
                continue
            }
            let clauses = text.changing(#"(?:[.!]\s+|,\s*(?:and\s+)?|\s+and\s+)(?=(?:please |always |never |don't |don’t |do not |omit |avoid |keep |limit |use |add |make |prefer |preserve |turn |write |format |remove |no |skip |leave |capitalize |include ))"#) { _ in "\n" }
            for raw in clauses.split(separator: "\n") {
                let clause = String(raw).trimmedForCleanup
                let key = clause.lowercased().replacingOccurrences(of: "’", with: "'")
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    .changing(#"^(?:(?:please|always|i prefer|i like|i want you to|i'd like you to|i would like you to|try to|can you|could you|for me) )+"#) { _ in "" }
                    .changing(#"[.!?]+$"#) { _ in "" }.trimmedForCleanup
                if key.isEmpty { continue }
                if let label = applyStyle(key) { report.recognized.append(label) }
                else { report.unsupported.append(clause) }
            }
        }
        return report
    }

    private static func spellingDirective(_ text: String) -> VocabularyEntry? {
        let pattern = #"^(?:(?:please|always) )*(?:replace|write|spell|capitalize|render) (.{1,80}?) (?:with|as) (.{1,100})$"#
        guard let match = text.cleanupMatches(pattern).first else { return nil }
        let source = text as NSString
        func unwrap(_ value: String) -> String {
            let word = value.trimmedForCleanup
            guard let first = word.first, let last = word.last, word.count >= 2,
                  ["\"\"", "''", "“”", "‘’", "«»"].contains(String(first) + String(last)) else { return word }
            return String(word.dropFirst().dropLast()).trimmedForCleanup
        }
        let original = unwrap(source.substring(with: match.range(at: 1)))
        var replacement = source.substring(with: match.range(at: 2)).trimmedForCleanup
        if replacement.hasSuffix("."), !replacement.dropLast().contains(".") { replacement.removeLast() }
        replacement = unwrap(replacement)
        guard !original.isEmpty, !replacement.isEmpty, original != replacement,
              !replacement.hasCleanupMatch(#"\b(?:and then|followed by|unless|only when|whenever|if you|except when|and use|and keep|and add)\b"#),
              !replacement.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return VocabularyEntry(phrase: replacement, aliases: [original])
    }

    private static func sentenceCap(_ key: String) -> Int? {
        let pattern = #"^(?:(?:keep|limit|make) )?(?:(?:my |the |each |every )?paragraphs? (?:to |under |at )?)?(?:no more than |at most |up to |a maximum of |max )?(one|two|three|four|five|six|seven|eight|nine|ten|[1-9]|10) sentences?(?: (?:per|in each|in a) paragraph)?$"#
        guard key.contains("paragraph"), let match = key.cleanupMatches(pattern).first else { return nil }
        let value = (key as NSString).substring(with: match.range(at: 1))
        let names = ["one","two","three","four","five","six","seven","eight","nine","ten"]
        guard let count = Int(value) ?? names.firstIndex(of: value).map({ $0 + 1 }) else { return nil }
        let bound = count - (key.contains("under ") ? 1 : 0)
        return bound > 0 ? bound : nil
    }

    private mutating func applyStyle(_ key: String) -> String? {
        if let limit = Self.sentenceCap(key) {
            paragraphSentenceLimit = limit
            return limit == 1 ? "One sentence per paragraph" : "Up to \(limit) sentences per paragraph"
        }
        if let rule = Self.styles.first(where: { key.hasCleanupMatch($0.pattern) }) {
            rule.apply(&self)
            return rule.label
        }
        return nil
    }

    private struct Style {
        let label: String
        let pattern: String
        let apply: (inout WritingOptions) -> Void
        init(_ label: String, _ pattern: String, _ apply: @escaping (inout WritingOptions) -> Void) {
            self.label = label
            self.pattern = "^(?:" + pattern + ")$"
            self.apply = apply
        }
    }

    private static let styles: [Style] = {
        let yes = #"(?:(?:use|prefer|add|include|enable|write in|format (?:as|in)) (?:the )?)?"#
        let no = #"(?:no|without|avoid|disable|skip|omit|remove|leave out|turn off|(?:don't|do not|never) (?:use|put|include|make|add|create|insert|end with|write|generate|format|convert to)) (?:a |an |the |any )?"#
        let keep = #"(?:keep|preserve|retain|leave|(?:don't|do not|never) (?:remove|change|delete|strip)) (?:all |my |the )?"#
        let short = #"(?:short|shorter|concise|brief|compact|succinct|small|tight|bite[- ]sized)"#
        let long = #"(?:long|longer|lengthy|extended)"#
        func paragraphs(_ qualifier: String) -> String {
            let degree = #"(?:fairly |very |relatively |reasonably |quite )?"# + qualifier
            return yes + degree + #" paragraphs|(?:keep|make) (?:my |the |each )?paragraphs? "# + degree
        }
        return [
            Style("Short paragraphs", paragraphs(short)) { $0.paragraphLength = .short },
            Style("Medium paragraphs", paragraphs(#"(?:medium|moderate|average|medium[- ]length)"#)) { $0.paragraphLength = .medium },
            Style("Long paragraphs", paragraphs(long)) { $0.paragraphLength = .long },
            Style("Single paragraph", #"(?:keep |use |keep it (?:in |as )?|write in )?(?:one|a single|just one) paragraph|(?:no|avoid) (?:paragraph|line) breaks"#) { $0.autoLayout = false },
            Style("No headings", no + #"(?:section |automatic |markdown )?(?:headings?|headers?|subheadings?|titles?)"#) { $0.headings = false },
            Style("No lists", no + #"(?:numbered |bulleted |automatic )?lists?"#) { $0.lists = false },
            Style("Bullets", yes + #"(?:bullets|bullet points|bulleted lists)(?: instead of (?:numbers|numbered lists))?"#) { $0.bullets = true; $0.lists = true; $0.numberedLists = false },
            Style("Numbered lists", yes + #"(?:numbered lists|numbers instead of bullets)|number (?:my |all )?lists"#) { $0.bullets = false; $0.lists = true; $0.numberedLists = true },
            Style("No Markdown", no + #"markdown(?: formatting)?|"# + yes + #"plain text"#) { $0.markdown = false },
            Style("Markdown headings", yes + #"markdown(?: headings?)?"#) { $0.markdown = true; $0.headings = true },
            Style("No email layout", no + #"(?:automatic )?e-?mail (?:formatting|layout)"#) { $0.formatEmail = false },
            Style("Keep fillers", keep + #"(?:filler words|fillers)(?: in| intact| alone| as spoken)?"#) { $0.keepFillers = true },
            Style("Remove fillers", no + #"(?:filler words|fillers)"#) { $0.keepFillers = false },
            Style("Keep repetition", keep + #"(?:repeated words|repetition|repetitions|intentional repetition)(?: intact| as spoken)?"#) { $0.keepRepetitions = true },
            Style("No final period", no + #"(?:(?:final|trailing|ending) )?(?:periods?|full stops?)(?: at the end(?: of (?:my )?(?:messages?|texts?|sentences?))?)?|(?:don't|do not|never) end (?:(?:my |the )?(?:messages?|texts?|sentences?) )?with (?:a )?(?:period|full stop)"#) { $0.dropFinalPeriod = true; $0.keepFinalPeriod = false },
            Style("Keep final period", keep + #"(?:final|trailing) (?:period|full stop)"#) { $0.dropFinalPeriod = false; $0.keepFinalPeriod = true },
            Style("Lowercase", #"(?:use |write (?:in |everything in |it in )?|keep (?:it |everything )?|make (?:it |everything )?)?(?:all )?lower ?case"#) { $0.lowercase = true },
            Style("Sentence case", yes + #"sentence case"#) { $0.lowercase = false },
            Style("No emoji", no + #"emojis?"#) { $0.emoji = false },
            Style("Spoken emoji", yes + #"(?:spoken )?emojis?"#) { $0.emoji = true },
            Style("Keep spoken numbers", keep + #"numbers(?: as (?:spoken|words|dictated)| alone| unchanged)?|(?:don't|do not|never) (?:format|convert) numbers"#) { $0.preserveNumbers = true },
            Style("British spelling", yes + #"(?:british|uk|u\.k\.?) (?:english|spellings?|english spelling)"#) { $0.britishEnglish = true },
            Style("American spelling", yes + #"(?:american|us|u\.s\.?) (?:english|spellings?|english spelling)"#) { $0.britishEnglish = false },
            Style("LaTeX math", #"(?:use |format (?:my )?(?:math|maths|equations|formulas) (?:as|in) |write (?:math|equations) in )?latex(?: for (?:math|equations))?"#) { $0.output = .latex },
            Style("Straight quotes", yes + #"(?:straight|plain|ascii) (?:quotes|quotation marks)|"# + no + #"(?:smart|curly) quotes"#) { $0.straightQuotes = true },
            Style("No em dashes", no + #"em[- ]?dash(?:es)?"#) { $0.avoidEmDashes = true }
        ]
    }()
}
