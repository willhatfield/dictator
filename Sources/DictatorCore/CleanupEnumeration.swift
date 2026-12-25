import Foundation

extension Cleanup {
    private static let order = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
    private static let labels = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    private static let markerPattern = {
        let ordinals = order.joined(separator: "|")
        let digits = labels.joined(separator: "|")
        return #"(?<!\S)(?:and )?((?:"# + ordinals + #")(?:ly)?|(?:number |step )?(?:"# + digits +
            #"|10|[1-9])|finally|lastly)([,.:)]?)[ \t]+(?=[\p{L}\d])"#
    }()
    private static let ordinalNouns: Set<String> = [
        "place", "round", "prize", "draft", "year", "half", "time", "semester", "class", "language", "floor",
        "name", "person", "chance", "impression", "option", "grade", "degree", "question", "choice", "child",
        "day", "week", "month", "priority", "attempt", "version", "of", "thing", "word", "sentence", "problem",
        "step", "line", "page", "paragraph", "section", "point", "law", "base", "goal", "example", "reason",
        "game", "one", "and", "or", "is", "was", "would", "second", "third", "comes"
    ]

    // A sequence of commands can use "then" or "after that" instead
    // of explicit numbers. Only infer a list from at least three ordered
    // requests with an opening and a closing marker, never a short narrative.
    private static let direction = #"(?:please )?(?:(?:i (?:want|need|would like) you to|you (?:should|need to)|we (?:should|need to)|go ahead and) )?(?:read|review|check|make|create|build|write|take|test|run|install|look|fix|find|add|remove|update|open|close|set|select|choose|change|explain|compare|implement|verify|measure|summarize|send|include|return|give|identify|inspect|start|finish|save|format|provide|perform|evaluate|design|analyze|analyse|outline|move|import|export|mix|heat|cool|stir|pour|place|wash|rinse|dry|peel|chop|slice|dice|drain|fold|whisk|blend|bake|boil|simmer|serve|weigh|label|filter|seal|dilute|transfer|put|turn|let|bring|prepare|record|calculate|compute|solve|simulate|plot|draw|derive|substitute|document|describe|report|print|download|upload|copy|paste|replace|rename|extract|restart|rebuild|repeat|summarise|submit|log in|sign in|sign up|confirm|pay|join|tap|click|drag|pack|email|visit|register|attach|connect|disconnect|type|enter|unlock|lock|unplug|reconnect|edit|share|publish|deploy|post|present|check in|back up|restore|resize|rotate|crop|preview|scan|render|validate|apply|browse|refresh|reload|reopen|delete|sign|approve|adjust|plug in|switch|enable|disable)\b"#
    static func isListInstruction(_ sentence: String) -> Bool {
        !sentence.hasCleanupMatch(#"\b(?:unless|otherwise|either)\b"#) &&
            sentence.hasCleanupMatch("^" + direction)
    }

    private static let sequenceMarker = #"(?<!\S)(?:and )?(first(?:ly)?|then|next|after that|finally|lastly)[,.:]?[ \t]+(?="# + direction + ")"
    private static let resumption = #"^(?:once (?:this|that|you|we|all)|when (?:you['’]re|you are|we['’]re|we are) (?:done|finished)|let me know|that['’]s (?:all|it)|if you have (?:any )?questions|on (?:a (?:separate|different|new|unrelated)|another) (?:note|topic|subject)|(?:now )?(?:switching|changing) (?:topics|gears|subjects)|by the way|separately|in conclusion|to sum up)\b"#

    private static func sequence(_ input: String, bullet: String?) -> String? {
        guard input.hasCleanupMatch(#"^first(?:ly)?[,.:]?\s"#), input.hasCleanupMatch(#"\b(?:finally|lastly)\b"#),
              !input.hasCleanupMatch(#"\b(?:if|unless|whenever|either|otherwise)\b"#) else { return nil }
        let hits = input.cleanupMatches(sequenceMarker)
        let source = input as NSString
        guard (3...10).contains(hits.count), hits[0].range.location == 0,
              let end = hits.last, source.substring(with: end.range(at: 1)).hasCleanupMatch(#"^(?:finally|lastly)$"#),
              hits.dropFirst().dropLast().allSatisfy({
                  source.substring(with: $0.range(at: 1)).hasCleanupMatch(#"^(?:then|next|after that)$"#)
              }) else { return nil }
        return renderList(input, markers: hits.map(\.range), bullet: bullet)
    }

    static func enumerated(_ input: String, bullet: String?, depth: Int = 0) -> String {
        guard input.hasCleanupMatch(#"\b(?:first(?:ly)?|one|1)\b"#),
              !input.contains("`"), !input.contains("“"), !input.contains("\"") else { return input }
        if let ordered = sequence(input, bullet: bullet) { return ordered }
        guard input.hasCleanupMatch(#"\b(?:second(?:ly)?|two|2)\b"#) else { return input }
        if depth < 8, input.utf8.count < 12_000,
           let split = input.cleanupMatches(#"[.!?] +(?=(?:first(?:ly)?|number (?:one|1)|step (?:one|1))[,.:]? )"#)
                .first(where: { (input as NSString).substring(to: $0.range.location).hasCleanupMatch(#"\b(?:second|step (?:two|2)|number (?:two|2))\b"#) }) {
            let s = input as NSString
            let first = s.substring(to: split.range.upperBound).trimmedForCleanup
            let second = s.substring(from: split.range.upperBound)
            let a = enumerated(first, bullet: bullet, depth: depth + 1), b = enumerated(second, bullet: bullet, depth: depth + 1)
            if a != first && b != second { return a + "\n\n" + b }
        }
        let source = input as NSString
        var markers = [NSRange]()
        var explicit = 0
        var family = -1
        for hit in input.cleanupMatches(markerPattern) {
            let word = source.substring(with: hit.range(at: 1)).lowercased()
            let separator = source.substring(with: hit.range(at: 2))
            let label = word.hasSuffix("ly") && word != "finally" && word != "lastly" ? String(word.dropLast(2)) : word
            let finish = word == "finally" || word == "lastly"
            let ordinal = order.firstIndex(of: label)
            let short = word.components(separatedBy: " ").last ?? ""
            let number = labels.firstIndex(of: short) ?? Int(short).map { $0 - 1 }
            let kind = ordinal != nil ? 0 : word.hasPrefix("number ") ? 1 : word.hasPrefix("step ") ? 2 : 3
            let position = hit.range.location
            let gap = min(90, position)
            let prior = source.substring(with: NSRange(location: position - gap, length: gap)).trimmedForCleanup
            let boundary = prior.isEmpty || prior.last.map { ",:;.!?".contains($0) } == true
            let introduced = NaturalLists.orderedLead(prior) || prior.hasCleanupMatch(#"\b(?:the following|these|(?:two|three|four|five|\d) (?:things|steps|items|points|tasks|requirements|features|changes|reasons|priorities))[:,.]?$"#)
            let after = NSMaxRange(hit.range)
            let next = source.substring(with: NSRange(location: after, length: min(32, source.length - after)))
                .lowercased().prefix(while: \.isLetter)
            if finish {
                guard markers.count >= 2, boundary || isListInstruction(String(source.substring(from: after).prefix(100))) else { continue }
            } else {
                guard let index = ordinal ?? number, index == markers.count else { continue }
                if index == 0 {
                    guard boundary || introduced else { continue }
                    family = kind
                } else if kind != family { continue }
                if kind == 3 && (separator.isEmpty || !boundary && !introduced) { continue }
                if kind == 0 && separator.isEmpty && ordinalNouns.contains(String(next)) { continue }
                if kind == 0 && prior.hasCleanupMatch(#"\b(?:my|the|his|our|her|your)[:,]?$"#) { continue }
            }
            if !separator.isEmpty || word.hasSuffix("ly") || kind == 1 || kind == 2 || introduced { explicit += 1 }
            markers.append(hit.range)
            if finish || markers.count == 10 { break }
        }
        guard markers.count >= 2, explicit >= 1 || markers.count >= 3 || input.hasCleanupMatch(#"\bsub[ -]?item\b"#) else { return input }
        return renderList(input, markers: markers, bullet: bullet)
    }

    private static func renderList(_ input: String, markers: [NSRange], bullet: String?) -> String {
        let source = input as NSString
        var lead = source.substring(to: markers[0].location).trimmedForCleanup
        if lead.hasSuffix(",") || lead.hasSuffix(";") { lead.removeLast(); lead += ":" }
        let announced = !lead.hasSuffix(".") && NaturalLists.orderedLead(lead)
        if announced && !lead.hasSuffix(":") {
            lead += ":"
        }
        let prose = lead.last.map { ".?!".contains($0) } == true && !NaturalLists.orderedLead(lead)
        var output: [String] = lead.isEmpty ? [] : (announced || prose ? [lead,""] : [lead])
        var afterList: String?
        for (index, marker) in markers.enumerated() {
            let start = NSMaxRange(marker)
            let finish = index + 1 == markers.count ? source.length : markers[index+1].location
            guard finish > start else { return input }
            var text = source.substring(with: NSRange(location: start, length: finish - start)).trimmedForCleanup
            if index + 1 < markers.count, text.last == "," || text.last == ";" { text.removeLast() }
            if index == markers.count - 1 {
                if let tail = text.cleanupMatches(#"[,; ]+(?=(?:also[,]? (?:make sure|please|ensure|remember|keep|note that|check|don't|do not)|let me know (?:when|if|once)|once (?:you['’]re|you are|we are|that['’]s) (?:finished|done)|when you['’]re done|that['’]s (?:it|all)(?:[.!]| for)|on a (?:separate|different) note)\b)"#).first {
                    let original = text as NSString
                    let suffix = original.substring(from: tail.range.upperBound)
                    let item = original.substring(to: tail.range.location).trimmedForCleanup
                    if !item.isEmpty && !(item.last.map { ".?!".contains($0) } ?? false) &&
                        !item.hasCleanupMatch(#"\b(?:and|or|then|to|please|just)$"#) {
                        text = item
                        afterList = suffix.changing(#"^also "#) { _ in "Also, " }
                    }
                }
                let parts = SentenceUnits.parts(text)
                if let split = parts.indices.dropFirst().first(where: { parts[$0].hasCleanupMatch(resumption) }) {
                    text = parts[..<split].joined(separator: " ")
                    afterList = parts[split...].joined(separator: " ")
                }
            }
            guard !text.isEmpty else { return input }
            output.append((bullet ?? "\(index+1). ") + text)
        }
        if let afterList { output.append(""); output.append(afterList) }
        return output.joined(separator: "\n")
    }
}
