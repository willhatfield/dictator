import Foundation
import Synchronization

// Patterns are fixed by the app. No transcript, user-provided pattern, or
// correction context is retained in this cache.
private let cleanupPatterns = Mutex<[String: NSRegularExpression]>([:])

extension String {
    private func expression(_ pattern: String) -> NSRegularExpression? {
        if let existing = cleanupPatterns.withLock({ $0[pattern] }) { return existing }
        do {
            let compiled = try NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            cleanupPatterns.withLock { $0[pattern] = compiled }
            return compiled
        } catch {
            assertionFailure("Invalid built-in cleanup pattern: \(error)")
            return nil
        }
    }

    func hasCleanupMatch(_ pattern: String) -> Bool {
        expression(pattern)?.firstMatch(in: self, range: NSRange(location: 0, length: utf16.count)) != nil
    }

    func cleanupMatches(_ pattern: String) -> [NSTextCheckingResult] {
        expression(pattern)?.matches(in: self, range: NSRange(location: 0, length: utf16.count)) ?? []
    }

    /// Build the replacement in one forward pass. Captures are literal strings,
    /// including symbols with special meanings to ICU such as $ and backslash.
    func changing(_ pattern: String, _ replacement: ([String]) -> String) -> String {
        let matches = cleanupMatches(pattern)
        guard !matches.isEmpty else { return self }
        let source = self as NSString
        var output = ""
        var cursor = 0
        for hit in matches {
            output += source.substring(with: NSRange(location: cursor, length: hit.range.location - cursor))
            output += replacement((0..<hit.numberOfRanges).map {
                let range = hit.range(at: $0)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            })
            cursor = NSMaxRange(hit.range)
        }
        output += source.substring(from: cursor)
        return output
    }

    var trimmedForCleanup: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    fileprivate var trimmed: String { trimmedForCleanup }
}

public enum Cleanup {
    /// Exercise lazy Foundation and on-device language model initialization
    /// off the main thread before the user's first press. No saved words,
    /// recordings, nearby text or journal entries participate in warm-up.
    public static func prewarm() {
        _ = LanguagePass.preserve("Bonjour tout le monde.")
        _ = TopicVectors.available
        let sample = "We should review the draft before sending it to the group. Each person can send comments by Friday. Meanwhile, the next experiment needs a new filter and a longer test run. The results will be ready tomorrow."
        _ = apply(sample, options: WritingPreferences().resolve())
        _ = apply("Hi team, please review the draft. Thanks, Sam.", options: WritingPreferences().resolve(email: true))
    }

    public static func apply(
        _ text: String, mode: OutputMode = .automatic,
        dictionary: [VocabularyEntry] = VocabularyEntry.defaults,
        learned: [LearnedCorrection] = [],
        emailContext: Bool = false, commands: Bool = true, formatEmail: Bool = true,
        options: WritingOptions? = nil, cues: [SpeechCue] = [], guidance: CleanupGuidance? = nil
    ) -> String {
        let raw = text.trimmed
        guard !raw.isEmpty, raw.utf8.count < 131_072 else { return raw }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.18
        var policy = options ?? WritingOptions()
        if options == nil {
            policy.output = mode
            policy.commands = commands
            policy.emailContext = emailContext
            policy.formatEmail = formatEmail
            policy.smartQuantities = false
        }
        if policy.commands, let literal = literalSpeech(raw) { return literal }
        if policy.commands, case let .literal(value) = standaloneCommand(raw) {
            return policy.output == .plain && value == "• " ? "- " : policy.typography(value)
        }
        if policy.mode == .verbatim {
            if policy.terminal && raw.hasSuffix(".") && !raw.hasSuffix("..") { return String(raw.dropLast()) }
            return raw
        }
        let standard = policy.instructionTerms.isEmpty && !learned.contains(where: \.active) &&
            dictionary.elementsEqual(VocabularyEntry.defaults) { $0.phrase == $1.phrase && $0.aliases == $1.aliases }
        let matcher = standard ? VocabularyMatcher.standard : VocabularyMatcher(policy.instructionTerms.reversed() + dictionary, learned)
        let pauses = PauseIndex(raw: raw, cues: cues)
        let groups = policy.output == .programming ? [(text: raw, preserve: false)] :
            LanguagePass.segments(raw, email: policy.formatEmail && policy.mode == .intelligent)
        var output = ""
        var english = policy
        if groups.count > 1 { english.autoLayout = false }
        for group in groups {
            let prefix = group.text.prefix(while: \.isWhitespace)
            let body = group.text.trimmed
            let result = group.preserve ? body : processEnglish(body, policy: english, matcher: matcher, pauses: pauses, guidance: guidance)
            if !result.isEmpty {
                if !output.isEmpty && !output.hasSuffix("\n") { output += prefix }
                output += result
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { guidance?.invalidate(); return raw }
        }
        if groups.count > 1 || groups.first?.preserve == true {
            output = ContextualLayout(options: policy, pauses: pauses).apply(output)
        }
        if policy.output != .programming { output = policy.typography(output) }
        guard ProcessInfo.processInfo.systemUptime < deadline else { guidance?.invalidate(); return raw }
        return output
    }

    private static func processEnglish(_ raw: String, policy: WritingOptions, matcher: VocabularyMatcher,
                                       pauses: PauseIndex, guidance: CleanupGuidance?) -> String {
        let commands = policy.commands, mode = policy.output
        let spokenPeriod = commands && raw.hasCleanupMatch(#"(?:^|\s)(?:period|full stop)[.,!?]*$"#)
        let quoted = mode == .programming ? nil : QuotedSpeech(raw)
        var result = joinAddresses(quoted?.masked ?? raw).changing(#"\be[ -]mail(?= address\b)"#) { _ in "email" }
        if mode != .programming { result = removeDisfluencies(result, policy: policy) }
        var leadingBreaks = "", trailingBreaks = ""
        if commands {
            result = spokenFormatting(result, mode: mode)
            leadingBreaks = String(result.prefix { $0 == "\n" })
            if !leadingBreaks.isEmpty, leadingBreaks == result { return result }
            trailingBreaks = String(result.reversed().prefix { $0 == "\n" })
            result = result.trimmed
        }
        if mode != .programming {
            result = Proofreading.apply(result, policy: policy)
            if let guidance { result = guidance.format(result) }
            result = structure(result, mode: mode, lists: policy.autoLayout && policy.lists && policy.mode == .intelligent,
                               bullets: policy.bullets)
        }
        if commands {
            result = formatIdentifiers(spokenFiles(result))
            let technical = #"\b(?:code|use|using|learn|learning|write|written in|programming|program|application|software|language|compiler|framework|develop|swift|python|java|developer|debug|install|server|database)\b"#
            if mode == .programming || result.hasCleanupMatch(technical) && !result.hasCleanupMatch(#"\b(?:music|musical|note|piano|chord|minor|major|key of|scale)\b"#) {
                result = result.changing(#"\bC sharp\b"#) { _ in "C#" }
                    .changing(#"\bx code\b"#) { _ in "Xcode" }
                    .changing(#"\bswift (?:u i|ui)\b"#) { _ in "SwiftUI" }
                    .changing(#"\b(?:s d k|h t m l|c s s|g p u|c p u|u r l|u i|u x)\b"#) {
                        $0[0].uppercased().replacingOccurrences(of: " ", with: "")
                    }
            }
        }
        result = matcher.applying(to: result, guidance: guidance)
        if mode != .programming {
            if policy.mode == .intelligent {
                result = Initialisms.normalize(result, preserveNumbers: policy.preserveNumbers)
            }
            if policy.emoji && commands { result = spokenEmoji(result) }
            if let british = policy.britishEnglish { result = applySpelling(result, british: british) }
        }
        if !policy.preserveNumbers {
            result = mathematicalPasses(result, policy: policy)
        }
        if mode != .programming {
            if let quoted { result = quoted.restore(result) }
            let mail = policy.formatEmail && policy.mode == .intelligent
                ? emailLayout(result, emailContext: policy.emailContext) : (opening: "", body: result, closing: "")
            if trailingBreaks.isEmpty {
                if !mail.opening.isEmpty, mail.body.isEmpty, mail.closing.isEmpty {
                    trailingBreaks = "\n\n"
                } else if mail.closing.hasSuffix(",") {
                    trailingBreaks = "\n"
                }
            }
            let lines = mail.body.components(separatedBy: "\n")
            let terms = guidance.map { matcher.terms.union($0.terms) } ?? matcher.terms
            let body = lines.enumerated().map { index, line in
                finish(line.trimmed, terms: terms, explicitPeriod: spokenPeriod && index == lines.count - 1)
            }.joined(separator: "\n")
            var layout = policy
            if !mail.opening.isEmpty || !mail.closing.isEmpty {
                layout.style = .email
                layout.markdown = false
            }
            result = mail.opening + ContextualLayout(options: layout, pauses: pauses).apply(body) + mail.closing
            if policy.dropFinalPeriod && !spokenPeriod && result.hasSuffix(".") && !result.hasSuffix("..") { result.removeLast() }
            if let guidance, !spokenPeriod { result = guidance.format(result, final: true) }
            if policy.lowercase { result = result.lowercased() }
        }
        return leadingBreaks + result.trimmed + trailingBreaks
    }

    private static func joinAddresses(_ input: String) -> String {
        guard input.hasCleanupMatch(#"\b(?:dot|slash)\b|\.[a-z]{2,4}\b"#) else { return input }
        let domain = #"([\w-]+(?:(?:[ ]+dot[ ]+|\.)[\w-]+){0,4}(?:[ ]+dot[ ]+|\.)(?:com|edu|net|org|gov|mil|io|ai|dev|co|us|uk|app|me|ca|de|tech)\b)"#
        let user = #"(?!(?:me|us|them|you|look|see|go|visit|available|find|more|online|page|site) at )([\w-]+(?:(?:[ ]+(?:dot|dash|underscore|plus)[ ]+|\.)[\w-]+){0,5})[ ]+(?:at|@)[ ]+"#
        let scheme = #"((?:https?|h t t p(?: s)?)(?:[ ]+colon)?[ ]+slash[ ]+slash[ ]+)"#
        let path = #"((?:[ ]+slash[ ]+[\w-]+){0,6})"#
        return input.changing(#"(?<![\w.@/])(?:"# + user + "|" + scheme + ")?" + domain + path) { m in
            guard m[0].contains(" ") else { return m[0] }
            var prefix = ""
            if !m[1].isEmpty {
                prefix = m[1].lowercased().changing(#" +(dot|dash|underscore|plus) +"#) {
                    ["dot": ".", "dash": "-", "underscore": "_", "plus": "+"][$0[1]] ?? $0[0]
                } + "@"
            } else if !m[2].isEmpty {
                prefix = m[2].lowercased().replacingOccurrences(of: " ", with: "").hasPrefix("https") ? "https://" : "http://"
            }
            return prefix + m[3].lowercased().changing(#" +dot +"#) { _ in "." } +
                m[4].changing(#" +slash +"#) { _ in "/" }
        }
    }

    private static func removeDisfluencies(_ input: String, policy: WritingOptions) -> String {
        var text = input
        if !policy.keepFillers {
            if text.contains(",") {
                text = text.changing(#"\b(should|can|could|would|will|might|must|to), +(?:u+m+|u+h+|erm+), +(?=\p{L})"#) { $0[1] + " " }
            }
            text = text.changing(#"(?<![\w.@/])(?:u+m+|u+h+|erm+|uhm+|er+m+|uhhuhm)(?=[\s,!.?]|$)[,.!?]*[ \t]*"#) { _ in "" }
            if policy.strength != .gentle {
                // Between an infinitive marker or modal and a verb this is
                // hesitation. Preserve "you know the answer" and "I know".
                text = text.changing(#"\b(to|should|could|would|might|can|will)[, ]+you know[, ]+(?=(?:take|try|check|look|send|use|review|find|see|go|make|do|give|build|add|change|update|start|finish|keep|put|write|set|figure|run|help|create|get|test)\b)"#) { $0[1] + " " }
            }
            if policy.strength == .thorough {
                text = text.changing(#"(^|, +)(?:you know|like|i mean), +(?=(?:i|we|it|that|this|they|he|she|you|the)\b)"#) { $0[1] }
            }
        }
        let emphaticEcho = text.last.map { "!?".contains($0) } == true &&
            text.hasCleanupMatch(#"^([\p{L}'’]+(?: +[\p{L}'’]+){1,7})[,—–-] +\1[!?]+$"#)
        if !policy.keepRepetitions && !emphaticEcho {
            // Partial syllables followed immediately by the whole word. A
            // hyphenated term without the same prefix is left alone.
            text = text.changing(#"(?<![\w-])([a-z]{1,3})(?:[-–—] *\1){1,4}([a-z]{2,})\b"#) {
                ["re", "co", "ex", "non", "pre", "pro"].contains($0[1].lowercased()) ? $0[0] : $0[1] + $0[2]
            }
            .changing(#"\b(i|we|you|he|she|it|they|the|a|an|and|to|in|for|my|our|this|can|is)(?:[,—-]?[ \t]+\1\b)+"#) { $0[1] }
            .changing(#"\b((?:i|we|you|they|he|she|the|it) [\p{L}’']{1,16})(?:[,—-]? +\1\b)+"#) { $0[1] }
            if policy.strength != .gentle {
                text = text.changing(#"\b((?:i|we|you|they|he|she|it|the|let['’]s|can|could|please)(?: +[\p{L}'’]{1,18}){1,5})[,—–-] +\1\b"#) { $0[1] }
                    .changing(#"\b(i|we|you|they) (?:want|need|have|was|were|think|would like|am going)(?: to)? *[,—–-] *\1\b"#) { $0[1] }
            }
        }
        if policy.strength != .gentle {
            text = text
            .changing(#"\b(should|would|could|might|must) of (?=been\b|done\b|gone\b|had\b|seen\b|sent\b|written\b|kept\b|told\b|given\b|taken\b|made\b|brought\b|known\b|left\b|said\b|heard\b|read\b|found\b|won\b|\p{L}{2,16}ed\b)"#) { $0[1] + " have " }
            .changing(#"(?<![\w.@/])i(?=\b|['’](?:m|ll|ve|d)\b)(?![.@/])"#) { _ in "I" }
            .changing(#"(^|[.!?] +)I (?:is|are)\b"#) { $0[1] + "I am" }
            .changing(#"(^|[.!?] +)(they|we|you) is\b"#) { $0[1] + $0[2] + " are" }
            .changing(#"(^|[.!?] +)(he|she|it) are\b"#) { $0[1] + $0[2] + " is" }
            .changing(#"(^|[.!?] +)(he|she|it) don(['’])t\b"#) { $0[1] + $0[2] + " doesn" + $0[3] + "t" }
            .changing(#"(^|[.!?] +)(we|they|you|i) doesn(['’])t\b"#) { $0[1] + $0[2] + " don" + $0[3] + "t" }
        }
        if policy.mode == .intelligent && policy.strength != .gentle { text = SpeechRevision.resolve(text, policy: policy) }
        // Require compatible alternatives, so "I actually like it" and
        // "I mean it" don't delete words neighboring the discourse marker.
        if policy.strength != .gentle, text.hasCleanupMatch(#"\b(?:actually|sorry|i mean|make that|make it|rather|no)\b"#) {
            if policy.commands {
                text = text.changing(#"\bcomma +(?=actually\b|sorry\b|i mean\b|make that\b)"#) { _ in ", " }
            }
            text = correctCalendarAlternatives(text)
            let weekday = #"(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|today|tomorrow|yesterday)"#
            let month = #"(?:January|February|March|April|May|June|July|August|September|October|November|December)"#
            let number = #"(?:\d{1,4}(?::\d{2})?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?: ?[ap]\.?m\.?)?"#
            let color = #"(?:red|green|blue|yellow|black|white|orange|purple|pink|brown|gray|grey|silver|gold)"#
            let ordinal = #"(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|\d{1,2}(?:st|nd|rd|th))"#
            let quantity = #"(?:\d+(?:\.\d+)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred)"#
            text = text.changing(#"\b("# + quantity + #") (dollars?|euros?|hours?|minutes?|days?|weeks?|kilograms?|percent|miles?)[, .—-]+(?:actually|sorry|i mean|make that|no)[, .—-]+("# + quantity + #") \2\b"#) { $0[3] + " " + $0[2] }
            text = text.changing(#"\b(at|on|for) ("# + number + "|" + weekday + #")[, .—-]+(?:actually|sorry|i mean|make that|no)[, .—-]+\1 ("# + number + "|" + weekday + ")" + SpeechRevision.dayBoundary) { $0[1] + " " + $0[3] }
            // Intelligent mode already resolved name repairs with clause
            // guards. A second, less selective pass could erase an apology.
            if policy.mode != .intelligent {
                text = text.changing(#"\b((?:send|forward|give|address) (?:it|this|that) to|(?:meet|call|email|text) with|email|call|text) (?-i:[A-Z][a-z]{1,24}), (?:sorry|i mean|make that),? ((?-i:[A-Z][a-z]{1,24}))\b(?! (?:needs|said|wants|is|has|was|can|will)\b)"#) { $0[1] + " " + $0[2] }
            }
            for choice in [weekday, month, number, color, ordinal, quantity] {
                let pattern = #"\b"# + choice + revisionMarker + "(" + choice + ")" + SpeechRevision.dayBoundary
                // A successful pair reduction can expose the next alternative.
                // Repeat only a changed category, with a strict bound.
                for _ in 0..<5 {
                    let next = text.changing(pattern) { $0[1] }
                    if next == text { break }
                    text = next
                }
            }
        }
        return text
            .changing(#"(?<![\w.@/])(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)\b(?![@/]|\.\w)"#) {
                $0[0].capitalized
            }
            .changing(#"[ \t]{2,}"#) { _ in " " }
            .changing(#" +([.,!?;:])(?=\s|$)"#) { $0[1] }
            .changing(#",+(?=[.!?]|$)"#) { _ in "" }
            .trimmed
    }

    private static func structure(_ input: String, mode: OutputMode, lists: Bool, bullets: Bool) -> String {
        var text = input
            .changing(#"\b(bro|dude|hey|yo) +(?=(?:what|why|how|when|where|who|can|are|do)\b)"#) { $0[1] + ", " }
            .changing(#"(^|[.!?\n] *)(actually|honestly|personally|unfortunately|fortunately|technically|yes|no) +(?=(?:i|we|you|he|she|they|it|that|this|there)\b)"#) {
                $0[1] + $0[2] + ", "
            }
        if lists {
            text = enumerated(text, bullet: bullets ? (mode == .plain ? "- " : "• ") : nil)
        }
        return text.trimmed
    }

    private static let question = #"^(?:(?:bro|hey|yo|dude|so|okay|ok|wait),? +)?(?:what|who|why|where|whose|which|when|how|is|are|was|were|am|can|could|does|did|should|would|will|has|shall|(?:do|have) (?:i|we|you|they|these|those|the|people|any|all))\b"#

    private static func finish(_ input: String, terms: Set<String>, explicitPeriod: Bool) -> String {
        guard !input.isEmpty else { return "" }
        let head = input.cleanupMatches(#"^(?:\d{1,2}\. |[-•] )"#).first
        let prefix = head.map { (input as NSString).substring(with: $0.range) } ?? ""
        let body = String(input.dropFirst(prefix.count))
        guard !body.isEmpty else { return input }
        let unpunctuated = body.last == "." ? String(body.dropLast()) : body
        if terms.contains(unpunctuated) || Initialisms.standalone(unpunctuated) || unpunctuated.hasCleanupMatch(#"^(?:(?-i:(?:[A-Z][a-z0-9]+|[a-z][a-z0-9]*)[A-Z]\w*)|\w+_\w+|\p{L}+\.(?:swift|tsx?|jsx?|py|rs|go|cpp|java|json|yml|yaml|txt|md)|[$€£¥]\d[\d,.]*|(?:\+?1 )?\(\d{3}\) \d{3}-\d{4}|\d{1,2}(?::\d\d)? [AP]M)$"#) {
            return prefix + unpunctuated
        }
        if unpunctuated.hasCleanupMatch(#"^(?:(?:https?://|www\.)\S+|[\w._+%-]+@[\w.-]+|[\w-]+(?:\.[\w-]+)*\.[a-z]{2,12}(?:/\S*)?)$"#) ||
            isStandaloneExpression(unpunctuated) {
            return prefix + unpunctuated
        }
        let end = body.last
        var output = body.changing(#"(^|(?<!\b(?-i:[A-Z]))[.?!] +)([a-z])(?=(?:[a-z]{1,}|\b))"#) { m in
            guard m[2].first?.isASCII == true else { return m[0] }
            if m[1].isEmpty {
                if body.dropFirst().first?.isUppercase == true || body.hasCleanupMatch(#"^[a-z](?:[²³^]| +[=+*/-])"#) {
                    return m[0]
                }
            }
            return m[1] + m[2].uppercased()
        }
        // Decide punctuation from the last sentence, even in a long utterance
        // that begins with a question. Preserve explicit punctuation.
        let last = body.cleanupMatches(#"[.?!] +"#).last.map {
            (body as NSString).substring(from: NSMaxRange($0.range))
        } ?? body
        if let end, ",:;".contains(end) { return prefix + output }
        if let last = unpunctuated.last, last.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }) {
            if output.hasSuffix(".") { output.removeLast() }
            return prefix + output
        }
        let declarative = #"^(?:do (?:the|this|that|it|your|my)|when (?:you|we|i) .+, |when (?:you['’]re|we['’]re|i['’]m|you are|we are|i am) (?:done|finished|free|ready|available|back)[, ]+(?:please |let |test |make |run |send |call |check |give |remember |tell |take |review |write |start |finish |try |go |i |we |you )|will do|would (?:love|like|prefer|be happy) to|(?:what|how) (?:we|you|i) (?:want|need|mean|did) (?:is|was)|how (?:it|this|that) works)\b"#
        if !explicitPeriod, last.trimmingCharacters(in: .punctuationCharacters).lowercased() != "will",
           last.hasCleanupMatch(question), !last.hasCleanupMatch(declarative) {
            if end == "." { output.removeLast() }
            if end == "." || end.map({ !"?!”\"'…".contains($0) }) == true { output += "?" }
        } else if let end, !".!?…:;”\"".contains(end) {
            output += "."
        }
        return prefix + output
    }
}
