import Foundation

/// Resolve the slot on either side of a repair before the older calendar,
/// currency and quantity passes. Never treat an isolated discourse marker
/// as permission to discard the preceding clause.
enum SpeechRevision {
    private static let signal = #"\b(?:wait|actually|sorry|i mean|i meant|make that|make it|rather|no|correction|scratch that|start (?:over|again)|never mind|let me rephrase)\b|[—–]"#
    private static let separators = #"[, .!?—–-]+"#
    private static let connector = separators + #"(?:(?:wait|no|sorry|actually|oops)[, .!?—–-]+){0,2}(?:no|actually|sorry|i mean[t]?|i meant to say|make (?:that|it)|change that to|or rather|correction|rather)"# + separators
    // An independent predicate after the second alternative is evidence of
    // commentary ("Monday. Actually, Tuesday is a holiday."). Every legacy
    // pass uses the same boundary so it cannot undo this decision.
    static let dayBoundary = #"\b(?![, ]+(?:is|are|was|were|aren['’]t|weren['’]t|isn['’]t|wasn['’]t|means|marks|has|had|makes|feels|looks|seems|falls|comes|starts|ends|begins|remains|will be|would be|can be)\b)"#
    private static let day = #"(?:(?:this|next|last) )?(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today|yesterday)"#
    private static let hour = #"(?:[01]?\d|2[0-3]|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"#
    private static let time = hour + #"(?::[0-5]\d| (?:fifteen|twenty|thirty|forty|forty five|fifty))?(?: ?[ap]\.? ?m\.?)?"#
    private static let period = #"(?:(?: at |,? )"# + time + #"| (?:morning|afternoon|evening|night))"#
    private static let unit = #"(?:copies|people|guests|pages|tickets|tables|seats|chairs|boxes|orders|items|reports|widgets|students|users|files|messages|meetings|rooms|requests|miles|minutes|hours|days|weeks|months|years|kilometers|percent)"#
    private static let amount = #"(?:\d{1,6}(?:\.\d+)?|zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred)"#
    private static let nameWord = #"(?-i:\p{Lu}[\p{L}'’\-]{1,30})"#
    private static let name = #"(?:(?:Dr|Mr|Ms|Mrs|Prof|Professor|Doctor|Mister|Miss|Missus|Coach|Captain|Officer)\.? )?"# + nameWord + #"(?: "# + nameWord + #"){0,2}"#
    private static let target = #"(?:\b(?:send|forward|give|address|mail|ship|assign|route|deliver|return|pass) (?:it|this|that|them|the [\p{L}-]+(?: [\p{L}-]+)?) to|\b(?:meet|meeting|lunch|dinner|call|appointment|speak|talk|check) with|\b(?:call|ask|email|text|message|invite|notify|thank|contact|visit|cc|copy|hire|tell|remind|meet|find|called|named|to|from|for|with)|\b(?:name|stop|destination|city|speaker|contact|address) is)"#
    private static let restart = #"\b(?:scratch that|(?:actually|no)[, ]+never mind|(?:sorry[, ]+)?(?:let['’]s|let me) start (?:over|again)|let me rephrase(?: that)?)[,.!?—– -]+"#
    private static let clause = #"^(?:i|i['’]m|i['’]ll|i['’]d|you|we|we['’]ll|he|she|they|it|that|this|there|let['’]s|let|can|could|should|will|would|how|what|why|when|where|which|please|schedule|cancel|book|rebook|send|go|take|buy|get|add|replace|use|make|keep|start|move|call|tell|ask|bring|open|write|finish|change|set|do|email|text|order|try|remind|leave|pick)\b"#
    // A proper or determiner-led subject can begin the replacement after
    // a recognizer commit. Require its own predicate to avoid consuming an
    // ordinary object immediately after "scratch that".
    private static let subjectClause = #"^(?:"# + name +
        #"|(?:the|my|our|your|her|his|their|a|an)(?: [\p{L}’'\-]{2,24}){1,4}) (?:is|are|was|were|has|have|had|will|would|can|could|should|needs?|wants?|said|says|asked|told|starts?|ends?|leaves|arrives|left|sent|called|agreed|confirmed|changed|moved|opens|closes)\b"#
    private static let literalScratch = #"\b(?:a|an|the|another|each|any|every|only|little|deep|large|small|visible|could|would|should|may|might|can|did|does|will|won['’]t|shouldn['’]t|couldn['’]t|didn['’]t|(?:if|when|unless|whenever|saw|watch|let) (?:you|he|she|i|we|they|him|her|us|them|me))$"#
    private static let hours = ["one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve"]

    static func resolve(_ input: String, policy: WritingOptions) -> String {
        guard input.hasCleanupMatch(signal) else { return input }
        var text = input
        if policy.commands && text.hasCleanupMatch(restart) { text = restartSentences(text) }
        if !policy.keepRepetitions, text.contains("—") || text.contains("–") {
            text = text.changing(#"\b(i|we|they|you) (?:was going to|were going to|would like to|was thinking|wanted to|was about to|need to|have to|think we should|think i should|want to|am going to|started to|just wanted to)[, ]*[—–] +\1\b"#) { $0[1] }
                .changing(#"\b((?:i|we|you|they|please|let['’]s|can you|could you)(?: [\p{L}’']{1,18}){1,7}) +[—–] +\1\b"#) { $0[1] }
                .changing(#"\b((?:send|give|forward|mail|assign) (?:the [\p{L}]+|it|this|that) to) "# + name + #" +[—–] +\1 ("# + name + #")\b"#) { $0[1] + " " + $0[2] }
        }
        if !text.hasCleanupMatch(#"\b(?:actually|sorry|mean|meant|make|rather|no|correction|change that to)\b"#) { return text }
        if text.hasCleanupMatch(#"\bno[, ]+actually\b"#) {
            // A repeated first-person future subject and an explicit
            // retraction can replace a complete, short plan.
            text = text.changing(#"(^|[.!?] +)((?:i|we)(?:['’]ll| will)) (?:\p{L}[\p{L}’'-]* ){0,10}\p{L}+[, ]+no[, ]+actually[, ]+\2 (?=\p{L})"#) {
                $0[1] + $0[2] + " "
            }
        }
        // Store no tokens or dynamic regular expressions. Re-evaluate only
        // after a successful reduction so a chain can revise the same slot.
        let dated = text.hasCleanupMatch(#"\b"# + day + #"\b"#)
        let named = text.hasCleanupMatch(#"\b"# + target + " ")
        let quantities = text.hasCleanupMatch(#"\b"# + amount + #"\b"#)
        for _ in 0..<5 {
            let previous = text
            if dated {
                text = text.changing(#"\b"# + day + period + connector + #"(?:on )?("# + day + "(?:" + period + ")?)" + dayBoundary) { $0[1] }
                    .changing(#"\b"# + day + connector + #"(?:on )?("# + day + ")" + dayBoundary) { $0[1] }
            }
            if named {
                text = text.changing(#"\b(to|from|with|for) "# + name + connector + #"\1 ("# + name + #")\b(?! (?:is|was|says|said|called|will|can|has|had|did|needs|wants|asked)\b)"#) {
                    $0[1] + " " + $0[2]
                }
                text = text.changing("(" + target + ") (" + name + ")(" + connector + ")(" + name +
                                     #")\b(?! (?:said|says|called|calls|was|will|has|had|is|does|did|can|came|likes|wants|asked|needs|wrote|sent|told|thinks|knows)\b)(?:,(?= (?:before|after|at|on|from|about|regarding|during|by|with|tomorrow|today|next|this)\b))?"#) { m in
                    let next = m[4].lowercased()
                    if ["i","you","he","she","we","they","it","this","that","there","what","the","can","sorry","actually","no"].contains(next.split(separator: " ").first.map(String.init) ?? "") { return m[0] }
                    if m[3].trimmedForCleanup.lowercased() == "actually" && !m[3].contains(",") { return m[0] }
                    return m[1] + " " + m[4]
                }
            }
            if quantities {
                text = text.changing(#"\b"# + amount + " (" + unit + ")" + connector + "(" + amount + #") \1\b"#) {
                    $0[2] + " " + $0[1]
                }
                if text.hasCleanupMatch(#"\bat\b"#) && !policy.preserveNumbers {
                    text = text.changing(#"\b(at) "# + hour + #"[, .—–-]+actually[, .—–-]+make that[, .—–-]+(?:at )?("# + hour + #")(?=[!?. ,]|$)"#) {
                        let value = hours.firstIndex(of: $0[2].lowercased()).map { String($0 + 1) } ?? $0[2]
                        return $0[1] + " " + value
                    }
                }
            }
            if text == previous { break }
        }
        if text.hasCleanupMatch(#"\b(?:the|a|an|my|our|your)\b"#) {
            let color = #"(?:red|green|blue|yellow|black|white|orange|purple|pink|brown|gray|grey|silver|gold)"#
            for _ in 0..<5 {
                let previous = text
                text = text.changing(#"\b(the|my|our|your) "# + color + connector + #"\1 ("# + color + #")\b"#) {
                    $0[1] + " " + $0[2]
                }
                text = text.changing(#"\b(the|my|our|your) [\p{L}-]{2,20} ([\p{L}-]{3,24})"# + connector + #"\1 ([\p{L}-]{2,20}) \2\b"#) {
                    $0[1] + " " + $0[3] + " " + $0[2]
                }
                if text == previous { break }
            }
        }
        return text
    }

    private static func restartSentences(_ input: String) -> String {
        var text = input
        for hit in input.cleanupMatches(restart).prefix(12).reversed() {
            let source = text as NSString
            guard hit.range.upperBound < source.length else { continue }
            let after = source.substring(from: hit.range.upperBound)
            guard after.hasCleanupMatch(clause) || after.hasCleanupMatch(subjectClause) else { continue }
            var prior = source.substring(to: hit.range.location).trimmedForCleanup
            if source.substring(with: hit.range).lowercased().hasPrefix("scratch that"),
               prior.hasCleanupMatch(literalScratch) { continue }
            guard !prior.isEmpty, !prior.hasCleanupMatch(#"\b(?:don['’]t|do not|please|say|said|type|saying|phrase|never|can you|would you|you should|must|did you|might|will you|to)$"#) else { continue }
            while let end = prior.last, ".!?,—–-".contains(end) { prior.removeLast() }
            guard let span = SentenceUnits.ranges(prior).last else { continue }
            let sentence = (prior as NSString).substring(with: span).trimmedForCleanup
            guard sentence.split(separator: " ").count >= 2, sentence.count < 700 else { continue }
            let kept = (prior as NSString).substring(to: span.location).trimmedForCleanup
            text = kept.isEmpty ? after : kept + " " + after
        }
        return text
    }
}

