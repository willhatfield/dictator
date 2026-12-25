import Foundation

struct RuleProposal: Sendable, Equatable {
    let definition: RuleDefinition
    let category: ErrorCategory
    var evidence: Set<Evidence>
    var weakSignal = false
    var manual: Bool { evidence.contains(.manual) }
}

/// Input is strictly the range confirmed at delivery. No text outside that
/// range, keyboard events, clipboard content or AX values participate.
enum EditLearning {
    private struct Token {
        let value: String
        let span: NSRange
    }

    private static func tokens(_ text: String) -> [Token] {
        let value = text as NSString
        return text.cleanupMatches(#"[\p{L}\p{M}\d]+(?:['’\-–][\p{L}\p{M}\d]+)*|\S|\n+"#).map {
            Token(value: value.substring(with: $0.range), span: $0.range)
        }
    }

    struct Delta: Equatable, Sendable {
        let before: String
        let after: String
        var changedBefore: String?
        var changedAfter: String?
    }

    /// A bounded longest-common-subsequence alignment isolates disjoint edits.
    /// Deltas are local, transient candidates, never persisted as a transcript.
    static func deltas(_ text: String, _ edited: String) -> [Delta] {
        guard text != edited, LearningPrivacy.allows(text), LearningPrivacy.allows(edited),
              !LearningPrivacy.protected(text), !LearningPrivacy.protected(edited) else { return [] }
        let a = tokens(text), b = tokens(edited)
        guard (1...400).contains(a.count), (1...400).contains(b.count),
              abs(a.count - b.count) <= 16 else { return [] }
        // Identical leading and trailing tokens account for most of a long take.
        var start = 0, endA = a.count, endB = b.count
        while start < min(endA, endB), a[start].value == b[start].value { start += 1 }
        while min(endA, endB) > start, a[endA-1].value == b[endB-1].value { endA -= 1; endB -= 1 }
        let width = endB - start + 1
        var lcs = [UInt16](repeating: 0, count: (endA - start + 1) * width)
        func index(_ i: Int, _ j: Int) -> Int { (i - start) * width + j - start }
        for i in (start..<endA).reversed() {
            for j in (start..<endB).reversed() {
                lcs[index(i,j)] = a[i].value == b[j].value ? lcs[index(i+1,j+1)] + 1 :
                    max(lcs[index(i+1,j)], lcs[index(i,j+1)])
            }
        }
        var i = start, j = start, changes = [Delta]()
        func phrase(_ array: [Token], _ range: Range<Int>, _ string: String) -> String {
            guard !range.isEmpty else { return "" }
            let low = array[range.lowerBound].span.location
            let high = array[range.upperBound-1].span.upperBound
            return (string as NSString).substring(with: NSRange(location: low, length: high-low))
        }
        while i < endA || j < endB {
            if i < endA && j < endB && a[i].value == b[j].value { i += 1; j += 1; continue }
            let from = i, to = j
            while i < endA || j < endB {
                if i < endA && j < endB && a[i].value == b[j].value { break }
                if j == endB || (i < endA && lcs[index(i+1,j)] >= lcs[index(i,j+1)]) { i += 1 }
                else { j += 1 }
            }
            if i == from || j == to { continue } // pure insertion or deletion
            guard changes.count < 5 else { return [] }
            guard i - from <= 8 && j - to <= 8 else { continue }
            // Include a shared technical head, so "Render Studio" doesn't
            // become a rule for the everyday verb "render".
            let attach = i < a.count && j < b.count && a[i].value == b[j].value &&
                ["number", "law", "laws", "notation", "equilibrium", "flow", "madison", "studio", "labs", "technologies"]
                    .contains(a[i].value.lowercased()) ? 1 : 0
            let before = phrase(a, from..<(i+attach), text)
            let after = phrase(b, to..<(j+attach), edited)
            if from == 0 && before.first?.isLowercase == true && after.first?.isUppercase == true &&
                before.dropFirst() == after.dropFirst() { continue }
            // Keep the exact edit as well. Shared technical heads constrain
            // a new proposal but must not hide a reversal of a single name.
            changes.append(Delta(before: before, after: after,
                                 changedBefore: attach == 0 ? nil : phrase(a, from..<i, text),
                                 changedAfter: attach == 0 ? nil : phrase(b, to..<j, edited)))
        }
        return changes
    }

    private static let unsafeWords: Set<String> = [
        "i", "he", "she", "we", "my", "his", "her", "their", "your", "ours", "you", "they", "them", "the", "a", "an", "and",
        "or", "so", "but", "of", "if", "can", "can't", "cant", "could", "should", "will", "won't", "would", "did", "didn't",
        "it", "is", "it's", "are", "with", "in", "for", "on", "to", "not", "never", "no", "yes", "that", "this", "was", "were",
        "here", "there", "we're", "were", "always", "maybe", "today", "tomorrow", "yesterday", "monday", "tuesday", "wednesday",
        "thursday", "friday", "saturday", "sunday", "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december", "morning", "night", "afternoon", "evening", "later", "earlier", "next",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "first", "second", "third", "left", "right",
        "more", "less", "most", "least", "best", "worst", "good", "bad", "nice", "great", "like", "love", "dislike", "hate",
        "approve", "approved", "accept", "accepted", "disagree", "agree", "increase", "decrease", "include", "exclude", "cancelled",
        "possible", "impossible", "safe", "unsafe", "fine", "true", "false", "important", "please", "thanks", "thank", "before", "after",
        "cannot", "must", "mustn't", "shouldn't", "couldn't", "wouldn't", "shan't", "don't", "doesn't", "isn't",
        "wasn't", "weren't", "aren't", "hasn't", "haven't", "hadn't", "without", "except", "unless", "excluding",
        "only", "required", "strictly", "optional", "lower", "higher", "maximum", "minimum", "neither", "nor",
        "never", "nobody", "nothing", "nobody's", "none", "nothing's", "allow", "allowed", "deny", "denied",
        "reject", "rejected", "forbid", "forbidden", "prohibited", "positive", "negative", "compatible", "incompatible",
        "purchase", "agreeing", "refuse", "refused", "publish", "published", "private", "public", "unavailable", "available"
    ]

    static func qualifies(_ definition: RuleDefinition) -> Bool {
        guard definition.safe else { return false }
        if definition.kind != .vocabulary { return true }
        let previous = definition.original, preferred = definition.replacement
        if previous.lowercased() == "wisconsin madison" {
            return definition.topic == .campus && ["uw–madison", "uw-madison", "uw madison"].contains(preferred.lowercased())
        }
        let old = previous.lowercased().filter(\.isLetter), new = preferred.lowercased().filter(\.isLetter)
        guard min(old.count, new.count) >= 3 else { return false }
        let words = (previous + " " + preferred).lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard unsafeWords.isDisjoint(with: words) else { return false }
        if definition.compoundName { return true }
        if old == new {
            // Reject casual emphasis. A change in emphasis isn't a new acronym.
            if preferred.allSatisfy(\.isUppercase) && !previous.contains(" ") && old.count > 4 { return false }
            return true
        }
        if VocabularyEntry.defaults.contains(where: { $0.phrase == preferred && $0.aliases.contains(previous.lowercased()) }) {
            return true
        }
        guard min(old.count, new.count) >= 4,
              !old.hasPrefix(new), !new.hasPrefix(old),
              !old.hasSuffix(new), !new.hasSuffix(old),
              old.first == new.first || old.dropFirst() == new.dropFirst(),
              Cleanup.editDistance(old, new) <= min(3, max(1, max(old.count, new.count) / 3))
        else { return false }
        // A short, ordinary word swap ("boat" → "coat") is ambiguous.
        if min(old.count, new.count) < 6 && !preferred.contains(where: \.isUppercase) { return false }
        return true
    }

    /// A learned personal spelling can also be the first (or last) word of
    /// an unrelated product. Only the exact joined form of the original words
    /// proves the narrower preference. Never learn a second-pass rewrite.
    static func joinedOriginal(_ delta: Delta, using name: RuleDefinition) -> RuleDefinition? {
        guard name.kind == .vocabulary, name.topic == .any, !name.lettersEqual,
              name.original.first?.isUppercase == true, name.original.allSatisfy(\.isLetter),
              name.replacement.first?.isUppercase == true, name.replacement.allSatisfy(\.isLetter) else { return nil }
        let before = delta.changedBefore ?? delta.before, after = delta.changedAfter ?? delta.after
        var parts = before.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard (2...3).contains(parts.count), let offset = parts.firstIndex(of: name.replacement),
              parts.allSatisfy({ $0.first?.isUppercase == true && $0.allSatisfy(\.isLetter) }) else { return nil }
        parts[offset] = name.original
        guard parts.joined() == after else { return nil }
        let joined = RuleDefinition(original: parts.joined(separator: " "), replacement: after,
                                    style: name.style, app: name.app)
        return qualifies(joined) ? joined : nil
    }

    static func proposals(_ inserted: String, _ edited: String, in context: LearningContext) -> [RuleProposal] {
        guard context.eligible, inserted != edited, LearningPrivacy.allows(inserted), LearningPrivacy.allows(edited),
              !LearningPrivacy.protected(inserted), !LearningPrivacy.protected(edited) else { return [] }
        var results = [RuleProposal]()
        if context.storeApplication, context.style == .messaging, inserted.hasSuffix("."), inserted.dropLast() == edited[...],
           AdaptiveFormatting.shortMessage(inserted) == edited {
            results.append(RuleProposal(definition: .init(.shortMessage, style: .messaging, app: context.appScope),
                                        category: .style, evidence: [.manual]))
        }
        if context.storeApplication, let first = inserted.split(separator: " ").first, RuleDefinition.openers.contains(first.lowercased()),
           edited == first + "," + inserted.dropFirst(first.count) {
            let item = RuleDefinition(.punctuation, original: String(first), replacement: String(first) + ",",
                                      style: context.style, app: context.appScope)
            results.append(RuleProposal(definition: item, category: .formatting, evidence: [.manual]))
        }
        for kind: ImprovementKind in [.timeRevision, .paragraph, .instructions, .tone, .echo] {
            if !context.storeApplication || kind == .tone && context.style != .messaging { continue }
            if AdaptiveFormatting.transform(inserted, using: RuleDefinition(kind, style: context.style)) == edited {
                results.append(RuleProposal(definition: .init(kind, style: context.style, app: context.appScope),
                                            category: kind == .timeRevision ? .revisions : .formatting, evidence: [.manual]))
                return results
            }
        }
        for change in deltas(inserted, edited) {
            let source = change.before, target = change.after
            let definition: RuleDefinition
            let letters = source.split(separator: " ")
            if source.lowercased() == "contacts", target.lowercased() == "context" {
                guard LearningTopic.language.matches(inserted) else { continue }
                definition = RuleDefinition(.context, original: source, replacement: target, topic: .language)
            } else if source.lowercased() == "wisconsin madison" {
                guard LearningTopic.campus.matches(inserted) else { continue }
                definition = RuleDefinition(original: source, replacement: target, topic: .campus)
            } else if letters.count >= 2 && letters.allSatisfy({ $0.count == 1 }) && target.allSatisfy(\.isUppercase) {
                definition = RuleDefinition(.initialism, original: source, replacement: target)
            } else {
                definition = RuleDefinition(original: source, replacement: target)
            }
            guard qualifies(definition) else { continue }
            var evidence: Set<Evidence> = [.manual]
            if definition.lettersEqual { evidence.insert(.equivalent) }
            results.append(RuleProposal(definition: definition,
                category: definition.kind == .initialism ? .acronym : .vocabulary, evidence: evidence))
        }
        return results
    }
}

