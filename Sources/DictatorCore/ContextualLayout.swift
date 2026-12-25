import Foundation

/// Keeps acoustic evidence separate from the words. Match the local word
/// boundary after cleanup instead of using stale character offsets.
struct PauseIndex {
    private var boundaries: [String: Int] = [:]
    init(raw: String = "", cues: [SpeechCue] = []) {
        guard cues.contains(where: { $0.pauseMS >= 650 }) else { return }
        let text = raw as NSString
        var seen = Set<String>()
        for cue in cues where cue.offset > 0 && cue.offset < text.length {
            let start = max(cue.offset - 70, 0)
            let before = text.substring(with: NSRange(location: start, length: cue.offset - start))
            let after = text.substring(with: NSRange(location: cue.offset, length: min(90, text.length - cue.offset)))
            guard let key = Self.key(before, after) else { continue }
            if !seen.insert(key).inserted {
                boundaries[key] = 0
            } else if cue.pauseMS >= 650 {
                boundaries[key] = cue.pauseMS
            }
        }
    }

    var isEmpty: Bool { boundaries.isEmpty }
    func gap(_ left: String, _ right: String) -> Int {
        guard !boundaries.isEmpty, let key = Self.key(left, right) else { return 0 }
        return boundaries[key] ?? 0
    }

    private static func key(_ before: String, _ after: String) -> String? {
        let tail = before.suffix(70).lowercased().split { !$0.isLetter && !$0.isNumber }
        let head = after.prefix(90).lowercased().split { !$0.isLetter && !$0.isNumber }
        guard let last = tail.last, !head.isEmpty else { return nil }
        return String(last) + " " + head.prefix(2).joined(separator: " ")
    }
}

enum SentenceUnits {
    // Only split between complete sentences. Preserve initials, decimal
    // points, the periods in filenames and URLs, and quoted punctuation.
    private static let end = #"[.!?。！？]+[”’"')\]]*(?=\s|$)"#
    private static let abbreviation = #"(?:\b(?:mr|ms|mrs|dr|prof|sr|jr|st|mt|vs|fig|eq|no|dept|inc|corp|e\.g|i\.e|etc)|(?:^|\s)(?-i:[A-Z])|\b[A-Z](?:\.[A-Z])+)\.$"#

    static func ranges(_ value: String) -> [NSRange] {
        let source = value as NSString
        var ranges = [NSRange]()
        var cursor = 0, inQuotes = false
        for match in value.cleanupMatches(end) {
            let finish = NSMaxRange(match.range)
            let part = source.substring(with: NSRange(location: cursor, length: finish - cursor))
            if finish < source.length, part.last == "." {
                let suffix = String(part.suffix(18))
                if suffix.hasCleanupMatch(abbreviation) || part.trimmedForCleanup.hasCleanupMatch(#"^\d{1,3}\.$"#) { continue }
            }
            inQuotes = part.filter({ $0 == "\"" }).count % 2 == 1 ||
                (part.contains("“") && !part.contains("”"))
            if inQuotes { continue }
            ranges.append(NSRange(location: cursor, length: finish - cursor))
            cursor = finish
        }
        if cursor < source.length { ranges.append(NSRange(location: cursor, length: source.length - cursor)) }
        return ranges
    }

    static func parts(_ value: String) -> [String] {
        let text = value as NSString
        return ranges(value).compactMap {
            let sentence = text.substring(with: $0).trimmedForCleanup
            return sentence.isEmpty ? nil : sentence
        }
    }
}

/// Structure the transcript by choosing boundaries. Headings can come only
/// from explicit labels already present in the transcript. No text generation
/// or instruction following takes place here.
struct ContextualLayout {
    let options: WritingOptions
    let pauses: PauseIndex

    private static let major = #"(?:on (?:(?:a|an) (?:completely )?(?:different|separate|unrelated|new)|another) (?:note|topic|subject|matter|issue)|(?:now )?(?:switching|changing) (?:gears|topics?|subjects?)|(?:now )?moving (?:on )?to\b|(?:now )?turning to\b|in (?:other|related|unrelated) news|(?:as )?a (?:quick |brief )?side note(?=[:,—])|as for\b|regarding\b|separately\b|meanwhile\b|that (?:said|brings us to)\b|in (?:summary|conclusion)\b|to (?:sum up|summarize|wrap up)\b|on the other hand\b|the (?:next|second|third|last|other|final) (?:point|issue|problem|thing|topic|question|task|request|step|reason|part|idea)\b|one (?:last|more) thing\b|another (?:point|issue|problem|thing|topic|question|task|reason|idea)\b|(?:now )?let['’]s (?:move on to|talk about|discuss|look at)\b|(?:now )?about the\b|by the way\b|back to (?:the|our)\b)"#
    private static let shift = #"^(?:however|instead|alternatively|conversely|additionally|furthermore|in addition|also|next|finally|lastly|more importantly|for (?:the |our )?(?:second|next|final|other)|i (?:also |still )?(?:need|want|would like|have) you to|please (?:make|include|consider|review|check|confirm)|could you|can you|would you|would it be possible|is there (?:any |a )?chance|please let me know|thanks? (?:again|for)|looking forward|i look forward|let me know|my (?:next|second|third|other)|in contrast|the (?:problem|solution|goal|plan|approach|result|reason|question) (?:here )?is|par ailleurs|en revanche|por otro lado|sin embargo|en resumen|andererseits|außerdem|inoltre|d’altra parte)\b"#
    private static let tie = #"^(?:it|its|they|them|their|these|those|this|that|he|she|so|because|which|but|and|or|then|as a result|consequently|in other words|for (?:example|instance)|such as|specifically|to clarify|therefore|yes|no|of course|in fact|i mean|i think so)\b"#
    private static let common: Set<String> = Set("""
        this that these those have been with from going just them their there here when where which would could should
        might really very need want about your they into only other much more also then will know like what while would
        some time think things because make after first next before were through take look people don’t don't sure
        work every than over same please being another still used using doing does come between each plan
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let labels = #"(?:introduction|overview|summary|executive summary|background|context|goals?|objectives?|requirements?|scope|constraints?|instructions?|tasks?|deliverables?|expected (?:output|behavior|results?)|output (?:format|requirements?)|acceptance criteria|test plan|implementation(?: details| plan)?|design|examples?|motivation|problem(?: statement)?|solution|approach|proposal|materials and methods|materials|methods?|methodology|hypothesis|analysis|results?(?: and discussion)?|findings|discussion|data|limitations?|conclusions?|recommendations?|references|timeline|schedule|budget|costs?|risks?|action items|next steps|open questions|assumptions|priorities|decisions|(?:sub)?section (?:[0-9]+|one|two|three|four|five|six|seven|eight|nine|ten)(?: [\p{L}-]+){0,4})"#

    private var target: Int {
        switch options.paragraphLength {
        case .short: return 35
        case .medium: return 68
        case .long: return 105
        case .automatic:
            switch options.style {
            case .messaging: return 48
            case .email: return 47
            case .prompt: return 60
            case .document: return 86
            default: return 65
            }
        }
    }

    func apply(_ text: String) -> String {
        guard options.autoLayout, options.mode == .intelligent, options.output != .programming,
              !options.terminal, text.utf8.count > 20 || options.paragraphSentenceLimit != nil else { return text }
        var fenced = false
        return text.components(separatedBy: "\n").map { line in
            if line.contains("```") { fenced.toggle(); return line }
            if !fenced && options.lists && line.lowercased().contains("sub"),
               let nested = NaturalLists.nested(line, options: options) { return nested }
            guard !fenced, !line.contains("`"), !line.hasCleanupMatch(#"^\s*(?:[-•*#>]|\d{1,3}[.)] )"#) else { return line }
            return layoutLine(line)
        }.joined(separator: "\n")
    }

    private func layoutLine(_ input: String) -> String {
        guard input.utf8.count > 20 || options.paragraphSentenceLimit != nil else { return input }
        let total = input.split(whereSeparator: \.isWhitespace).count
        if options.style == .messaging && total < 35 && options.paragraphSentenceLimit == nil { return input }
        var text = input
        // Run-on speech may lack any punctuation. Only create an inferred
        // sentence boundary at a strong transition with words on both sides.
        if total >= 24 && !text.contains("\"") && !text.contains("“") {
            text = text.changing(#"([\p{L}\d])[,;]? +("# + Self.major + #")(?=[ ,])"#) { m in
                let phrase = m[2]
                guard !phrase.hasCleanupMatch(#"^(?:as for|regarding|about|moving to|turning to|another|the |back to|that |now about)"#) else { return m[0] }
                return m[1] + ". " + phrase.prefix(1).uppercased() + phrase.dropFirst()
            }
        }
        let sentences = SentenceUnits.parts(text).flatMap { ClauseBoundaries.split($0, pauses: pauses, style: options.style) }
        let headings = headingCandidates(sentences)
        var blocks: [String] = [], prose: [String] = []
        func flush() {
            if !prose.isEmpty { blocks.append(contentsOf: paragraphs(prose)); prose = [] }
        }
        var nextProseIndex = 0
        for (i, sentence) in sentences.enumerated() where i >= nextProseIndex {
            if options.lists, let list = countedInstructions(sentence, following: sentences[(i+1)...]) {
                flush()
                blocks.append(list.block)
                nextProseIndex = i + 1 + list.used
            } else if options.lists, let natural = NaturalLists.implicit(sentence, options: options) {
                flush()
                blocks.append(natural.lead)
                blocks.append(natural.items)
            } else if let label = headings[i] {
                flush()
                blocks.append(label.title)
                if !label.rest.isEmpty { prose.append(label.rest) }
            } else if options.lists, let list = listBlock(sentence) {
                flush()
                blocks.append(list)
            } else {
                prose.append(sentence)
            }
        }
        flush()
        return blocks.count > 1 ? blocks.joined(separator: "\n\n") : blocks.first ?? input
    }

    private struct Label { let title: String; let rest: String }
    // Parakeet often writes "Background the app ..." instead of a
    // colon. Only consider known section labels introducing a separate
    // clause. At least two distinct labels must still agree below.
    private static let impliedHeading = #"^((?:sub)?section (?:\d+|one|two|three|four|five|six|seven|eight|nine|ten)|background|executive summary|overview|context|scope|goals?|objectives?|requirements|constraints|test plan|acceptance criteria|expected (?:output|behavior|results)|instructions|deliverables|implementation plan|hypothesis|methodology|methods|results|findings|limitations|discussion|recommendations|conclusions?|action items|next steps)[,–—]? +(?=(?:i |we |our |the |this |these |there (?:is|are) |you |please |keep |include |preserve |make sure |avoid |use |verify |build |implement |add |test |show |measure |do not |provide |return |check |compare |run |create |write ))"#

    private func headingCandidates(_ sentences: [String]) -> [Int: Label] {
        guard options.headings, [.document, .general, .prompt].contains(options.style),
              sentences.count >= 2 else { return [:] }
        var found: [Int: Label] = [:], known = 0
        for (index, sentence) in sentences.enumerated() {
            let name: String, rest: String
            let explicit: Bool
            if let match = String(sentence.prefix(100)).cleanupMatches(Self.impliedHeading).first {
                let source = sentence as NSString
                // A partial match on "The results show..." is never enough.
                name = source.substring(with: match.range(at: 1))
                rest = source.substring(from: NSMaxRange(match.range)).trimmedForCleanup
                explicit = true
            } else {
                guard let mark = sentence.firstIndex(where: { $0 == ":" || $0 == "." }),
                      sentence.distance(from: sentence.startIndex, to: mark) < 56 else { continue }
                name = String(sentence[..<mark]).trimmedForCleanup
                rest = String(sentence[sentence.index(after: mark)...]).trimmedForCleanup
                explicit = sentence[mark] == ":"
            }
            let commonLabel = name.hasCleanupMatch("^" + Self.labels + "$")
            guard (explicit && !rest.hasPrefix("//") && !rest.isEmpty) ||
                (rest.isEmpty && commonLabel && index < sentences.count - 1) else { continue }
            guard commonLabel || name.hasCleanupMatch(#"^[\p{L}][\p{L}-]*(?: [\p{L}-]+){0,3}$"#) &&
                !name.hasCleanupMatch(#"^(?:i|we|you|he|she|it|they|these|there|here|do|is|a|an|the|yes|no|note|warning|dear|hi|please|remember|example|https?)\b"#) else { continue }
            guard !name.isEmpty else { continue }
            if commonLabel { known += 1 }
            let sub = name.lowercased().hasPrefix("subsection")
            let prefix = options.markdown ? (sub ? "### " : "## ") : ""
            let body = rest.prefix(1).uppercased() + rest.dropFirst()
            found[index] = Label(title: prefix + name, rest: body)
        }
        // A single colon or familiar noun is often just part of a sentence.
        guard found.count >= 2, known > 0 || found.count >= 3,
              Set(found.values.map { $0.title.lowercased() }).count >= 2 else { return [:] }
        return found
    }

    /// Some speakers announce a count, then dictate each step as a
    /// complete sentence. Require exactly that many parallel directions
    /// or questions. Ordinary narrative after a number stays in prose.
    private func countedInstructions(_ intro: String, following: ArraySlice<String>) -> (block: String, used: Int)? {
        guard following.count >= 2, intro.utf16.count <= 260, !intro.contains("“"), !intro.contains("\""),
              let match = intro.cleanupMatches(#"^(.{0,96}?\b(three|four|five|six|seven|eight|nine|ten|[3-9]|10) (steps|things|tasks|changes|requests|questions|instructions|requirements|action items))(?:[.!]|: +(.+))$"#).first
        else { return nil }
        let source = intro as NSString
        let word = source.substring(with: match.range(at: 2)).lowercased()
        let numbers = ["three","four","five","six","seven","eight","nine","ten"]
        guard let n = Int(word) ?? numbers.firstIndex(of: word).map({ $0 + 3 }) else { return nil }
        let questions = source.substring(with: match.range(at: 3)).lowercased() == "questions"
        let first = match.range(at: 4)
        let used = n - (first.location == NSNotFound ? 0 : 1)
        func valid(_ item: String) -> Bool {
            guard item.utf16.count <= 240, !item.contains("“"), !item.contains("\"") else { return false }
            if questions {
                return item.hasSuffix("?") && item.hasCleanupMatch(#"^(?:who|what|where|why|when|how|which|is|are|could|can|would|will|should|do|does|did|has|have)\b"#)
            }
            return Cleanup.isListInstruction(item)
        }
        guard following.count >= used,
              following.dropFirst(used).first.map(valid) != true else { return nil }
        var items = first.location == NSNotFound ? [] : [source.substring(with: first)]
        items += following.prefix(used)
        guard items.allSatisfy(valid) else { return nil }
        let bullet = options.markdown || options.output == .plain ? "- " : "• "
        let rows = items.enumerated().map { index, item in
            (options.bullets && !options.numberedLists ? bullet : "\(index + 1). ") + item
        }
        return (source.substring(with: match.range(at: 1)) + ":\n" + rows.joined(separator: "\n"), used)
    }

    /// For an unpunctuated list, require an announced count, a final
    /// conjunction and exactly that many one-word items. Ambiguous phrases
    /// such as "three things to take into account" stay in prose.
    private func punctuateList(_ text: String) -> String {
        let pattern = #"^((?:(?:here are|there are|i (?:want|need|have)|we (?:want|need|have)|please (?:include|bring|pack)) )?(three|four|five|[3-5]) (?:things|items|priorities|features|tasks|goals|options|requirements|ingredients|issues|ideas|steps))(?: are| include)? +([\p{L}-]+(?:,? +[\p{L}-]+){1,3},? +(?:and|or) +[\p{L}-]+[.!?]?)$"#
        guard let match = text.cleanupMatches(pattern).first else { return text }
        let source = text as NSString
        let count = source.substring(with: match.range(at: 2)).lowercased()
        let words = source.substring(with: match.range(at: 3)).replacingOccurrences(of: ",", with: "").split(separator: " ")
        guard let n = Int(count) ?? ["three": 3, "four": 4, "five": 5][count],
              words.count == n + 1, words.dropLast(2).allSatisfy({
                  !["to", "for", "of", "in", "and", "or", "that", "we", "i", "the", "are"].contains($0.lowercased())
              }) else { return text }
        let label = source.substring(with: match.range(at: 1))
        return label + ": " + words.dropLast(2).joined(separator: ", ") + ", " + words.suffix(2).joined(separator: " ")
    }

    private func listBlock(_ value: String) -> String? {
        let sentence = value.hasCleanupMatch(#"\b(?:three|four|five|[3-5])\b"#) ? punctuateList(value) : value
        guard sentence.contains(",") || sentence.contains(";"), !sentence.contains("\""),
              !sentence.contains("“"), !sentence.contains("://"), !sentence.contains("@") else { return nil }
        let intro = #"^(.{0,85}?\b(?:(?:the |these )?following(?: [\p{L}-]+){0,2}|(?:three|four|five|six|seven|eight|nine|ten|[3-9]|10) (?:things|items|goals|tasks|priorities|reasons|steps|requirements|ingredients|options|changes|issues|questions|points|features|ideas)|(?:(?:shopping|grocery|packing|reading|to[- ]do|task) )?list|ingredients|action items|requirements|priorities|next steps|here['’]s what (?:we|i|you) need)(?: here)?) *(?:[:,—-]|are\b|is\b|include\b) *(.+)$"#
        guard let match = sentence.cleanupMatches(intro).first else { return nil }
        let source = sentence as NSString
        let label = source.substring(with: match.range(at: 1)).trimmedForCleanup
        var items = source.substring(with: match.range(at: 2))
        let semicolon = items.contains(";")
        if !semicolon && items.hasCleanupMatch(#"\d,\d|(?:^| )\d{4}(?: |,|$)"#) { return nil }
        if !semicolon && !items.contains(", and ") && !items.contains(", or ") {
            items = items.changing(#" +(and|or) +([^,]{1,54})$"#) { ", " + $0[1] + " " + $0[2] }
        }
        let pieces = items.components(separatedBy: semicolon ? ";" : ",").map(\.trimmedForCleanup)
        guard (3...10).contains(pieces.count), pieces.allSatisfy({
            !$0.isEmpty && $0.split(separator: " ").count <= (semicolon ? 24 : 12)
        }) else { return nil }
        let counts = ["three","four","five","six","seven","eight","nine","ten"]
        if let quantity = label.cleanupMatches(#"\b(three|four|five|six|seven|eight|nine|ten|[3-9]|10)\b"#).last {
            let word = (label as NSString).substring(with: quantity.range).lowercased()
            let number = Int(word) ?? counts.firstIndex(of: word).map { $0 + 3 }
            if number != pieces.count { return nil }
        }
        let numbered = options.numberedLists || !options.bullets && label.hasCleanupMatch(#"\b(?:steps|priorities)\b"#)
        let bullet = options.markdown || options.output == .plain ? "- " : "• "
        let rows = pieces.enumerated().map { i, part in
            let item = i == pieces.count - 1 && part.lowercased().hasPrefix("and ") ? String(part.dropFirst(4)) : part
            return (numbered ? "\(i + 1). " : bullet) + item
        }
        return label + ":\n" + rows.joined(separator: "\n")
    }

    private struct Unit {
        let sentence: String
        let count: Int
        let tokens: Set<String>
        let major, shift, tie: Bool

        init(_ sentence: String) {
            self.sentence = sentence
            let words = sentence.lowercased().split { !$0.isLetter && !$0.isNumber }
            count = words.count
            tokens = Set(words.lazy.filter { $0.count >= 4 }.map(String.init).filter { !ContextualLayout.common.contains($0) })
            let prefix = String(sentence.prefix(92))
            major = prefix.hasCleanupMatch("^" + ContextualLayout.major)
            shift = prefix.hasCleanupMatch(ContextualLayout.shift)
            tie = prefix.hasCleanupMatch(ContextualLayout.tie)
        }
    }

    /// Score every sentence boundary using lexical cohesion on both sides,
    /// rhetorical transitions, subject continuity and optional acoustic gaps.
    /// Dynamic programming balances the whole passage so the last line is
    /// less likely to be stranded as a one-sentence paragraph.
    private func paragraphs(_ sentences: [String]) -> [String] {
        guard sentences.count >= 2 else { return sentences }
        let units = sentences.map(Unit.init)
        let n = units.count
        let words = units.reduce(0) { $0 + $1.count }
        let sentenceLimit = max(1, min(18, options.paragraphSentenceLimit ?? 18))
        if n <= sentenceLimit && words < 17 && !units.dropFirst().contains(where: \.major) { return [sentences.joined(separator: " ")] }
        let goal = Double(target)
        let themes = words >= 32 ? TopicVectors.similarities(units.map(\.tokens)) :
            [Double?](repeating: nil, count: units.count + 1)
        var boundary = [Double](repeating: 0, count: n + 1)
        for i in 1..<n {
            let left = units[i-1], right = units[i]
            let prior = i > 1 ? units[i-2].tokens : []
            let next = i + 1 < n ? units[i+1].tokens : []
            let related = !left.tokens.union(prior).isDisjoint(with: right.tokens) || !left.tokens.isDisjoint(with: next)
            let sameBefore = !prior.isDisjoint(with: left.tokens)
            let sameAfter = !next.isDisjoint(with: right.tokens)
            let topic = !related && sameBefore && sameAfter
            let pause = pauses.gap(left.sentence, right.sentence)
            var score = right.major ? 4.5 : right.shift ? 1.45 : 0
            if right.tie && !right.major { score -= 1.35 }
            if related && !right.major { score -= 0.72 }
            if topic && !right.tie { score += 2.3 }
            if let current = themes[i] {
                // Compare this transition to the local cohesion on each side.
                // Relative dips are more robust than an absolute threshold
                // when terminology is sparse or the subject is technical.
                if current >= 0.68 && !right.major { score -= 0.68 }
                if !related && !right.tie && !topic && current < 0.54,
                   let before = themes[i-1], let after = themes[i+1] {
                    let dip = min(before, after) - current
                    if dip > 0.14 && min(before, after) > 0.5 { score += 2.15 }
                    else if dip > 0.07 { score += 0.88 }
                }
            }
            if pause >= 650 && !right.tie && (!related || right.shift) && ((themes[i] ?? 0) < 0.64 || right.shift) {
                score += pause >= 1450 ? 1.85 : 0.68
            }
            if left.sentence.hasSuffix("?") && right.sentence.hasCleanupMatch(#"^(?:the answer|yes|no|it|because|that|absolutely)\b"#) {
                score -= 1.25
            }
            if options.style == .email, right.shift, !right.tie { score += 0.65 }
            boundary[i] = score
        }
        var costs = [Double](repeating: .infinity, count: n + 1)
        var previous = [Int](repeating: 0, count: n + 1)
        costs[0] = 0
        for end in 1...n {
            var length = 0
            for start in stride(from: end - 1, through: max(0, end - sentenceLimit), by: -1) {
                length += units[start].count
                let ratio = Double(length) / goal
                if end - start > 1 && ratio > 2.3 { break }
                let miss = max(0, ratio - 0.83)
                let shortfall = max(0, 0.42 - ratio)
                let cost = costs[start] + 1.12 + 2.6 * miss * miss + 2.6 * shortfall * shortfall - boundary[start]
                if cost < costs[end] {
                    costs[end] = cost
                    previous[end] = start
                }
            }
        }
        var chunks = [String](), end = n
        while end > 0 {
            let start = previous[end]
            chunks.append(sentences[start..<end].joined(separator: " "))
            end = start
        }
        return chunks.reversed()
    }
}
