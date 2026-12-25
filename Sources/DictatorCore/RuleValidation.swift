import Foundation

/// A proposal is exercised against the same retrieval and transformation
/// implementation as production before activation. These checks establish
/// scope and mechanics. They cannot establish the speaker's intent.
enum RuleValidation {
    static func passes(_ definition: RuleDefinition) -> Bool {
        guard definition.safe else { return false }
        var rule = ImprovementRule(definition, source: .review, category: .cleanup, now: .distantPast)
        rule.status = .active
        rule.validated = true
        let index = PersonalizationIndex(rules: [rule])
        var options = WritingOptions()
        options.style = definition.style ?? .general
        let destination = LearningContext(style: options.style, bundle: definition.app ?? "")
        func apply(_ text: String, context: LearningContext? = nil, policy: WritingOptions? = nil) -> String {
            guard let plan = index.select(text, context: context ?? destination, options: policy ?? options) else { return text }
            let prepared = plan.format(text)
            let value = VocabularyMatcher([], []).applying(to: prepared, guidance: plan)
            return plan.format(value, final: true)
        }
        let (input, wanted, control): (String, String, String)
        switch definition.kind {
        case .vocabulary, .initialism:
            let lead: String = switch definition.topic {
            case .any: "Check "
            case .campus: "I applied to "
            case .computing: "Use the software "
            case .athletics: "Our team chose "
            case .language: "The language model uses "
            }
            input = lead + definition.original + " today."
            wanted = lead + definition.replacement + " today."
            control = lead + definition.original + "xyz today."
        case .context:
            input = "The language model needs an understanding of contacts."
            wanted = "The language model needs an understanding of " + definition.replacement + "."
            control = "The model listed my contacts from the address book."
        case .punctuation:
            input = definition.original + " we can proceed."
            wanted = definition.original + ", we can proceed."
            control = "We said " + definition.original + " yesterday."
        case .timeRevision:
            input = "Start the meeting at 2 PM on second thought 5 PM today."
            wanted = "Start the meeting at 5 PM today."
            control = "I am leaving for lunch. The score was at 2 on second thought 3 points."
        case .shortMessage:
            input = "See you soon."
            wanted = "See you soon"
            control = "See you soon!"
        case .instructions:
            input = "To start check the log next test the app and to finish save the report."
            wanted = "1. Check the log.\n2. Test the app.\n3. Save the report."
            control = "To start a band next summer sounds like a good way to finish school."
        case .paragraph:
            let lead = "The new design looks good and the latest update resolves all the issues we discussed at the last meeting."
            input = lead + " In other news, the garden is open."
            wanted = lead + "\n\nIn other news, the garden is open."
            control = "In other news, we won."
        case .tone:
            input = "That was wild I had no idea."
            wanted = "That was wild, I had no idea."
            control = "That was wild enough."
        case .echo:
            input = "Please bring the papers bring the papers tomorrow."
            wanted = "Please bring the papers tomorrow."
            control = "Please bring the papers and bring the books tomorrow."
        }
        guard apply(input) == wanted, apply(wanted) == wanted, apply(control) == control else { return false }
        let quoted = "Spell it exactly " + input
        guard apply(quoted) == quoted else { return false }
        if definition.style != nil || definition.app != nil {
            let other = LearningContext(style: options.style == .general ? .messaging : .general, bundle: "test.unrelated")
            if apply(input, context: other) != input { return false }
        }
        if definition.topic != .any {
            let unrelated = "We drove past " + definition.original + " yesterday."
            if apply(unrelated) != unrelated { return false }
        }
        options.mode = .verbatim
        return apply(input, policy: options) == input
    }
}

