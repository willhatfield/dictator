import Foundation

/// Each supplemental action is a bounded, tested transform. Learned text is
/// always a literal operand. It cannot become a regular expression or a command.
enum AdaptiveFormatting {
    static let clock = #"\b(at|from|until|by|around|for|to) +((?:[01]?\d|2[0-3])(?::[0-5]\d)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?: *([ap]\.?m\.?))?[, —-]+(?:on second thought|change that to|let['’]s change that to|better make it|no let['’]s say|no let['’]s do)[, —-]+(?:at +)?((?:[01]?\d|2[0-3])(?::[0-5]\d)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?: *([ap]\.?m\.?))?(?=[.,!?\s]|$)"#
    private static let rescheduled = #"\b(?:reschedul(?:e|ed|ing)|postpon(?:e|ed|ing)|mov(?:e|ed|ing)|shift(?:ed|ing)?|push(?:ed|ing)?(?: back)?|delay(?:ed|ing)?)\b"#
    static let scheduled = #"\b(?:session|conversation|reschedul\w+|appointment|booking|book|start|arrive|meet(?:ing)?|call|schedule|reminder|lunch|dinner|leave|pickup|flight|see you|reservation|alarm|conference|tomorrow|today|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#
    static let transition = #"([.!?]) (in other news|a separate update|on another matter|as for the other project|turning to the other issue|one other thing|a quick side note|a different question|a quick tangent|on a more personal note)(,? )"#
    // Look through one adverb for evidence of a second clause. The match
    // stops before the adverb so contractions and word choice stay intact.
    static let conversation = #"\b(that['’]s|it['’]s|this is|that was|that is|that sounds) ((?:(?:actually|so|really|pretty|freaking|absolutely|kinda|super) )?(?:crazy|wild|insane|awesome|weird|funny|ridiculous|hilarious|unreal|nuts|brutal|sick|amazing|rough|dope|cool|incredible|hype|bonkers|fire)) (i|we|you) (?=(?:(?:still|already|really|actually|honestly|seriously|literally|almost|probably) )?(?:didn['’]t|did|had|would|was|were|never|can['’]t|cannot|couldn['’]t|don['’]t|need|have|just|got|thought|know|love|hate|hope|wish|wonder|feel|felt|laughed|expected|remember)\b)"#
    private static let repeated = #"\b((?:bring|review|check|show|print|collect|prepare|edit|call|download|upload|schedule|attach|copy|forward|finish|send|save|export|share|open|close|read|update|submit|sign|mail|publish|scan|archive) (?:the|my|your|these|our|this|that|those) [\p{L}]{3,25}) \1\b(?![!’'\-])"#
    private static let steps = #"^to (?:start|begin)[, ]+(.{3,160}?)[., ]+(?:then|next|after that)[, ]+(.{3,160}?)[., ]+(?:and )?to (?:finish|wrap up)[, ]+(.{3,160})$"#

    static func shortMessage(_ text: String) -> String {
        guard text.last == ".", text.count <= 70, !text.dropLast().contains(where: { ".?!:\n".contains($0) }),
              text.split(separator: " ").count <= 9, !text.hasCleanupMatch(#"\b(?:mr|mrs|dr|etc|vs|jr|sr|st|inc|[a-z])\.$"#)
        else { return text }
        return String(text.dropLast())
    }

    private static let quantity = #"\b(?:scores?|scored|level|price|cost|total|budget|count|percent|temperature|grade|quantity|speed|weight|distance|capacity|rate|rank|ages?|seats?|tickets?|pages?|table|players?|guests?)\b"#
    private static let unit = #"^(?:[.,]\d|[-/×%°]|\s+(?:guests?|seats?|passengers?|participants?|items?|students?|workers?|boxes|rooms?|courses?|pages?|copies|runs?|laps?|kids?|adults?|people|men|women|children|percent|per|out of|each|more|less|hundred|thousand|million|dozen|dollars?|pounds?|hours?|minutes?|seconds?|days?|weeks?|months?|years?|miles?|degrees?|times?|points?|tickets?|km|mph|am|pm)\b)"#

    struct TimeEdits {
        var text: String
        var evidence = Set<Evidence>()
        var ranges = [NSRange]()
    }

    /// Only a local scheduling cue can license a revision. Neither the verb
    /// "am" nor an unrelated number elsewhere in a take is clock evidence.
    static func reviseTimes(_ text: String) -> TimeEdits {
        var edits = TimeEdits(text: text)
        let matches = text.cleanupMatches(clock)
        guard !matches.isEmpty else { return edits }
        let source = text as NSString
        let updated = NSMutableString(string: text)
        for hit in matches.reversed() {
            func part(_ index: Int) -> String {
                let range = hit.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            let before = part(2), from = part(3), after = part(4), to = part(5)
            func plausible(_ time: String, _ marker: String) -> Bool {
                guard !marker.isEmpty, let hour = Int(time.prefix(while: \.isNumber)) else { return true }
                return (1...12).contains(hour)
            }
            guard from.isEmpty || !to.isEmpty,
                  plausible(before, from), plausible(after, to) else { continue }
            // Use a bounded UTF-16 window, then stop at a sentence, clause
            // or line boundary. String conversion repairs a cut surrogate.
            let left = max(0, hit.range.location - 140)
            let head = source.substring(with: NSRange(location: left, length: hit.range.location - left))
            let end = hit.range.upperBound
            let tail = source.substring(with: NSRange(location: end, length: min(source.length - end, 140)))
            let boundary: (Character) -> Bool = { $0.isNewline || ".!?;".contains($0) }
            let prior = head.reversed().prefix(while: { !boundary($0) }).reversed()
            let following = tail.prefix(while: { !boundary($0) })
            let prefix = String(prior).split(whereSeparator: \.isWhitespace).suffix(10).joined(separator: " ")
            let suffix = following.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
            let explicitClock = !to.isEmpty || after.contains(":")
            // "To" can refer to a limit, count or price. Require a
            // rescheduling verb and an unambiguous final clock in that case.
            let preposition = part(1).lowercased()
            if preposition == "to" && (!explicitClock || !prefix.hasCleanupMatch(rescheduled)) { continue }
            guard !tail.hasCleanupMatch(unit),
                  !prefix.hasCleanupMatch(quantity),
                  prefix.hasCleanupMatch(scheduled) || (!to.hasSuffix(".") && suffix.hasCleanupMatch(scheduled)),
                  explicitClock || preposition != "for" else { continue }
            edits.evidence.insert(.clock)
            if explicitClock { edits.evidence.insert(.meridiem) }
            edits.evidence.insert(before.first?.isNumber == true || after.first?.isNumber == true ? .numeric : .spoken)
            edits.ranges.append(hit.range)
            updated.replaceCharacters(in: hit.range, with: part(1) + " " + after + (to.isEmpty ? "" : " " + to))
        }
        edits.text = updated as String
        return edits
    }

    static func transform(_ text: String, using rule: RuleDefinition) -> String {
        switch rule.kind {
        case .timeRevision:
            return reviseTimes(text).text
        case .instructions:
            guard !text.contains("\n"), text.count <= 540 else { return text }
            return text.changing(steps) { m in
                guard m.dropFirst().allSatisfy(Cleanup.isListInstruction) else { return m[0] }
                return m.dropFirst().enumerated().map { index, body in
                    "\(index+1). " + body.prefix(1).uppercased() + body.dropFirst() +
                        (body.last.map { ".?!".contains($0) } == true ? "" : ".")
                }.joined(separator: "\n")
            }
        case .paragraph:
            guard text.split(whereSeparator: \.isWhitespace).count >= 20 else { return text }
            return text.changing(transition) { $0[1] + "\n\n" + $0[2].prefix(1).uppercased() + $0[2].dropFirst() + $0[3] }
        case .shortMessage: return shortMessage(text)
        case .tone: return text.changing(conversation) { $0[1] + " " + $0[2] + ", " + $0[3] + " " }
        case .echo:
            guard !text.hasCleanupMatch(#"\b(?:repeat(?:ed|ing)?|twice|chant(?:ed|ing)?|shout(?:ed|ing)?|slogan|emphasis|deliberately|on purpose|word for word|verbatim)\b"#) else { return text }
            return text.changing(repeated) { $0[1] }
        case .punctuation:
            guard text.lowercased().hasPrefix(rule.original.lowercased() + " ") else { return text }
            return String(text.prefix(rule.original.count)) + "," + text.dropFirst(rule.original.count)
        default: return text
        }
    }

    static func trigger(_ kind: ImprovementKind, lower: String) -> Bool {
        switch kind {
        case .timeRevision: lower.contains("second thought") || lower.contains("change that to") ||
            lower.contains("better make it") || lower.contains("no let")
        case .instructions: lower.hasPrefix("to start") || lower.hasPrefix("to begin")
        case .paragraph: lower.contains("other news") || lower.contains("separate update") ||
            lower.contains("another matter") || lower.contains("other project") || lower.contains("other issue") ||
            lower.contains("one other thing") || lower.contains("side note") || lower.contains("different question") ||
            lower.contains("quick tangent") || lower.contains("personal note")
        case .tone: lower.contains(" i ") || lower.contains(" we ") || lower.contains(" you ")
        case .shortMessage: lower.utf8.count <= 100
        case .echo: lower.hasCleanupMatch(repeated)
        default: true
        }
    }
}

