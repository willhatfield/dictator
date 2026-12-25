import Foundation

/// Require an actual list introduction and supporting structure. No general
/// comma splitting, bare noun runs or arbitrarily generated item text.
enum NaturalLists {
    private static let label = #"(?:(?:here (?:are|is)|here['’]s|there are|i (?:have|need|want)|we (?:have|need|want)) +)?(?:(?:the|my|our|your|these|some|today['’]s|tomorrow['’]s|tonight['’]s|this (?:week|month|weekend)['’]s) )?(?:(?:two|three|four|five|six|seven|eight|nine|ten|[2-9]|10) )?(?:(?:things|items|ideas|features|changes|areas|points|tasks|requirements|priorities|improvements|actions|reasons|steps|instructions|issues|goals|suggestions|questions|errands|chores|action items|next steps)(?: (?:that )?(?:(?:i|we|you) (?:need|have|want|would like|plan)(?: you)? |you should |we should )?to (?:do|improve|add|finish|complete|make|work on|change|buy|pack|bring|fix|implement|address|cover|discuss|take care of|focus on))?|(?:grocery|shopping|packing|reading|task|to[- ]do|wish|feature|bucket) list)(?: (?:for )?(?:today|tomorrow|tonight|this (?:week|month|weekend|morning|afternoon|evening)|next (?:week|month|year)))?(?: (?:are|is)(?: as follows)?)?"#
    private static let anchor = #"\b(?:things|items|tasks|features|requirements|priorities|actions|goals|ideas|errands|chores|list|changes|improvements|areas|suggestions|steps|instructions|issues|questions|points|reasons)\b"#
    private static let directions = #"\b(?:go|head|travel|pick up|drop off|take out|take|finish|complete|email|write|text|call|message|contact|reply|answer|meet|join|visit|buy|order|purchase|book|schedule|pay|shop|read|return|submit|hand in|collect|send|print|run|work|study|exercise|wash|clean|cook|do|fold|vacuum|walk|check|feed|pack|unpack|sort|organize|prepare|bring|review|fix|change|update|upload|download|add|remove|improve|support|allow|avoid|prevent|create|build|test|design|compare|implement|include|make|ensure|keep|preserve|provide|maintain|enable|disable|reduce|increase|measure|analyze|show|give|verify|find|document|record|report|deliver|research|plan|arrange|confirm|cancel|file|sign|pick)\b"#
    private static let linking = #"(?:[,;]? +(?:and |then |and then )?|[,;])$"#
    private static let stop = Set("my your our his her the a an some to of with without by in can should would could for will not don't must may that how if i you we they it".split(separator: " "))
    private static let shopPairs: Set<String> = ["peanut butter","orange juice","apple juice","paper towels","ice cream",
        "cream cheese","ground beef","chicken breast","chicken breasts","brown rice","olive oil","soy sauce","hot sauce",
        "dish soap","laundry detergent","toilet paper","trash bags","garbage bags","black pepper","sweet potatoes","baking soda",
        "sparkling water","green tea","salad dressing","cheddar cheese","almond milk","oat milk","soy milk","whole milk","greek yogurt",
        "sourdough bread","chocolate chips","bell peppers","hot dogs","coffee beans","fresh fruit","bread crumbs","hand soap"]
    private static let featureHead: Set<String> = ["mode","support","notifications","layout","capture","updates","storage","themes",
        "sync","shortcuts","formatting","performance","speed","latency","accuracy","security","privacy","accessibility","interface","search",
        "recognition","backup","backups","integration","integrations","controls","settings","editing","export","import","history","detection","feedback"]
    private static let counts = ["two","three","four","five","six","seven","eight","nine","ten"]

    static func orderedLead(_ phrase: String) -> Bool {
        guard !phrase.isEmpty, phrase.count <= 140 else { return false }
        return phrase.hasCleanupMatch("^" + label + #"[:,.]?$"#)
    }

    static func nested(_ line: String, options: WritingOptions) -> String? {
        guard line.hasCleanupMatch(#"^(?:\d{1,2}[.)]|[-•]) "#), line.hasCleanupMatch(#"\bsub[ -]?item\b"#) else { return nil }
        let marked = line.changing(#"[,;.: ]+(?:and )?sub[ -]?item[,.: ]+"#) { _ in "\n" }
        let parts = marked.components(separatedBy: "\n")
        guard parts.count >= 3, let first = parts.first, !first.isEmpty, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let initial = first.hasSuffix(".") ? first : first + "."
        let indent = options.output == .unicode ? "   ◦ " : "   - "
        return ([initial] + parts.dropFirst().map { indent + item($0) }).joined(separator: "\n")
    }

    static func implicit(_ input: String, options: WritingOptions) -> (lead: String, items: String)? {
        guard input.utf8.count < 2_400, input.hasCleanupMatch(anchor),
              !input.contains(":"), !input.contains("“"), !input.contains("\""), !input.contains("@"),
              !input.contains("://"), !input.contains("?"),
              let match = input.cleanupMatches("^(" + label + #")[, —-]+(.+)$"#).first else { return nil }
        let value = input as NSString
        let lead = value.substring(with: match.range(at: 1))
        guard lead.contains(" "), !lead.hasCleanupMatch(#"^(?:my|our|the|your) (?:things|items|changes)$"#) else { return nil }
        var body = value.substring(with: match.range(at: 2))
        if body.last == "." { body.removeLast() }
        guard body.hasCleanupMatch(#"\band\b|[,;]"#), !body.hasCleanupMatch(#"^(?:are|is|were|was|have|can|that|to|of|for|include|from)\b|\b(?:unless|whether|either|because|instead of|rather than|in order to)\b"#) else { return nil }
        let expected = lead.lowercased().split(separator: " ").compactMap {
            Int($0) ?? counts.firstIndex(of: String($0)).map { $0 + 2 }
        }.first
        let items: [String]
        if lead.hasCleanupMatch(#"\b(?:grocery|shopping|packing) list\b"#) {
            items = shopping(body)
        } else if let parsed = tasks(body) {
            items = parsed
        } else if let expected, lead.hasCleanupMatch(#"\b(?:features|requirements|improvements|priorities|ideas|changes)\b"#) {
            items = features(body, expected: expected)
        } else { return nil }
        guard (3...12).contains(items.count), expected == nil || expected == items.count,
              items.allSatisfy({ !$0.isEmpty && $0.split(separator: " ").count <= 20 }) else { return nil }
        let ordered = options.numberedLists || (!options.bullets && lead.hasCleanupMatch(#"\b(?:steps|instructions)\b"#))
        let symbol = options.output == .unicode ? "• " : "- "
        let output = items.enumerated().map { i, row in
            (ordered ? "\(i+1). " : symbol) + item(row) + (ordered ? "." : "")
        }.joined(separator: "\n")
        return (lead + ":", output)
    }

    private static func item(_ text: String) -> String {
        let body = text.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".,;")))
        if body.count > 1 && body.dropFirst().first?.isUppercase == true { return body }
        return body.prefix(1).uppercased() + body.dropFirst()
    }


    private static func tasks(_ value: String) -> [String]? {
        let source = value as NSString
        let hits = value.cleanupMatches(directions)
        guard hits.count >= 3, hits.count <= 28, hits[0].range.location == 0 else { return nil }
        var rows = [String](), previous = 0
        for candidate in hits.dropFirst() {
            let position = candidate.range.location
            let segment = source.substring(with: NSRange(location: previous, length: position - previous))
            guard let divider = segment.cleanupMatches(linking).last else { continue }
            let part = (segment as NSString).substring(to: divider.range.location).trimmedForCleanup
            let words = part.lowercased().split(separator: " ")
            guard let last = words.last, !stop.contains(last),
                  words.count >= 2 || segment.contains(",") || segment.contains(" and ") else { continue }
            if words.count == 2 && ["take out", "pick up", "drop off", "work on", "make sure"].contains(part.lowercased()) { continue }
            if part.hasCleanupMatch(#"\b(?:and then|then|and)\b$"#) { continue }
            rows.append(part)
            previous = position
        }
        rows.append(source.substring(from: previous).trimmedForCleanup)
        guard rows.count >= 3, rows.allSatisfy({ !$0.hasCleanupMatch(#"\b(?:was|went|because|since|whenever|whether|would|could|might|while|instead)\b"#) }) else { return nil }
        return rows
    }

    private static func shopping(_ value: String) -> [String] {
        guard !value.contains(","), !value.contains(";") else { return [] }
        let words = value.split(separator: " ").map(String.init)
        guard words.count >= 4, words.count <= 28, words.filter({ $0.lowercased() == "and" }).count == 1,
              let split = words.firstIndex(where: { $0.lowercased() == "and" }),
              split >= 2, split >= words.count-4, split < words.count-1,
              !value.hasCleanupMatch(#"\b(?:app|the|a|i|it|my|you|we|to|is|of|with|for|from|or|looks|seems|was|will|includes|has|have|made|like|went|are)\b"#) else { return [] }
        var index = 0, rows = [String]()
        while index < split {
            if index + 1 < split {
                let pair = words[index] + " " + words[index+1]
                if shopPairs.contains(pair.lowercased()) { rows.append(pair); index += 2; continue }
            }
            rows.append(words[index]); index += 1
        }
        rows.append(words[(split+1)...].joined(separator: " "))
        return rows
    }

    private static func features(_ body: String, expected: Int) -> [String] {
        let words = body.split(separator: " ").map(String.init)
        var start = 0, result = [String]()
        for (index, word) in words.enumerated() {
            if word.lowercased() == "and" && index == start { start += 1; continue }
            if featureHead.contains(word.lowercased().trimmingCharacters(in: .punctuationCharacters)) && result.count < expected-1 {
                result.append(words[start...index].joined(separator: " "))
                start = index + 1
            }
        }
        if start < words.count { result.append(words[start...].joined(separator: " ")) }
        return result
    }
}

