import Foundation

/// Narrow English constructions whose context disambiguates a recognition
/// error. The entire joined take is available here. A possible homophone on
/// its own, a transcript mentioning the word, or a weak cue is insufficient.
enum Proofreading {
    private static let signals: Set<String> = [
        "right","vitamin","vite","vitation","contacts","your","you","there","their","its","needs","look",
        "send","show","tell","give","let","review","check","read","what","how","suppose","alot","loose","weather","meat","invite","pack","bring","buy","grab","carry"
    ]
    private static let subjects: Set<String> = ["files","issues","tasks","results","reports","changes","slides","items","documents"]
    private static let repetition: Set<String> = ["send","tell","show","give","let","review","check","read"]
    private static let write = #"\b(to|please|should|could|would|can|must|will|might|(?:i|you|we|he|she|they)['’]ll|(?:can|could|would|will) you|let me|help me|i|we) (right)(?= (?:down (?:the|these|my|your|his|her|their|a|what)|(?:(?:you|me|him|her|them|us) )?(?:(?:a|an|the|my|our|your|some|another|that|this) )?(?:(?:short|long|quick|new|formal|better|clean|simple|unit|brief|thank you|cover|first|final) ){0,2}(?:emails?|e-mails?|letters?|messages?|memos?|reports?|code|programs?|scripts?|essays?|papers?|tests?|methods?|functions?|posts?|drafts?|proposals?|poems?|paragraphs?|sentences?|stories|story|summar(?:y|ies)|notes?|repl(?:y|ies)|responses?|prompts?|documentation|software|articles?|assignments?|applications?))\b)"#
    private static let ownership = #"\b(to|for|from|with|about|in|on|at|by|through|read|review|check|update|share|send|ask|show|email|tell|see|open|close|save) (you['’]re|there) (?=(?:(?:updated|new|current|first|last|confirmation|latest|old|second|third|most recent) )?(?:manager|team|inbox|email|file|name|number|address|parents?|mother|father|professor|teacher|friends?|family|report|work|draft|message|proposal|account|computer|preferences|settings|advice|response|project|directory|profile|application|code|notes?|paper|documents?|schedule|calendar|website|office|home|house|room|school|group|company|request)\b)"#
    private static let pronouns = #"\b(?:your (?:right about|going to|supposed to|welcome(?=$|[.,!?]| to\b)|not (?:going|able|ready|sure)|doing (?:great|well)|able to|working on)|their going to (?:be|have|meet|send|try|start|take|use|work on|check)|its (?:going to|time to|important to|not (?:ready|possible|working)|been (?:a|an|two|three)|supposed to))\b"#
    private static let independent = #"\b((?:the |my |our |your )?(?:test|tests|build|update|changes|file|files|code|draft|review|installation|download|meeting) (?:is |are |has |have )?(?:passed|finished|ready|done|complete|completed|failed|arrived|working|broke)|(?:(?:make|book|schedule|set up|reschedule|arrange) (?:a|an|the|our) (?:meeting|call|appointment|visit|reservation))|(?:i|we) (?:finished|sent|updated|checked|reviewed|uploaded|downloaded) (?:the|my|our|your) (?:report|file|draft|project|proposal|message|code|logs)|(?:that|it) (?:worked|looks good|sounds good|makes sense)) (can you|could you|would you|what time|what do|how do) (?=\p{L})"#
    private static let emphasis = #"\b(?:word|phrase|say|saying|spell|spelling|homophone|pronounce|entitled|literally|called|named) (?:is |it )?(?:right|there|their|your|its|contacts|vitamin)\b"#

    static func apply(_ input: String, policy: WritingOptions) -> String {
        guard policy.mode == .intelligent, policy.strength != .gentle,
              policy.output != .programming, !policy.terminal else { return input }
        var text = input
        if policy.style == .messaging {
            text = text.changing(#"^(nah|yep|yeah|nope) (?=(?:i|i['’]m|we|he|she|that|it|you)\b)"#) { $0[1] + ", " }
            if text.hasCleanupMatch(#"^(?:bro|dude|yo|man|bruh|omg|wow|haha|lol)\b"#) {
                text = text.changing(AdaptiveFormatting.conversation) { $0[1] + " " + $0[2] + ", " + $0[3] + " " }
            }
        }
        let words = CleanupWords(text)
        let agreement = words.has("is") && (words.has("there") || words.any(subjects))
        guard words.any(signals) || agreement, !text.hasCleanupMatch(emphasis) else { return text }
        let lower = text.lowercased()
        if words.has("right") {
            text = text.changing(write) { $0[1] + " write" }
        }
        if words.has("vitamin") || words.has("vite") || words.has("vitation") {
            text = text.changing(#"\b((?:meeting|calendar|conference|interview|event|zoom|call|appointment|wedding|party|session) )in (vite|vitation|vitamin)(?=$|[.,?!;:]| (?:please|with|for|from|to|by|before|after|yesterday|tomorrow|today|this|again|already|right away|when|as soon|yet|and|on|at|in my|via)\b)"#) {
                $0[1] + ($0[2].lowercased() == "vite" ? "invite" : "invitation")
            }
        }
        if words.has("pack") || words.has("bring") || words.has("buy") || words.has("grab") || words.has("carry") {
            // A mass noun followed by two determiner phrases is a prose
            // enumeration. Preserve the wording and avoid imposing a list.
            text = text.changing(#"\b((?:pack|bring|buy|grab|carry) (?:food|snacks|water|sunscreen|sunglasses|shampoo|clothes|boots|shoes|coffee|bread|milk|fruit|rice|money|cash|soap|paper|towels|batteries|groceries|gear)) (?=(?:a|an|my|your|the) [\p{L}-]+(?: [\p{L}-]+)? and (?:a|an|my|your|the) [\p{L}-]+\b)"#) { $0[1] + ", " }
        }
        if words.has("invite") {
            text = text.changing(#"\b((?:send|resend|forward|share|accept|decline|find|open) (?:me |us |them )?(?:(?:a|the|my|your|our) )?(?:meeting|calendar|conference|event|interview|appointment|wedding) )(?-i:invite asian)(?=$|[.?!]$)"#) {
                $0[1] + "invitation"
            }
        }
        if words.has("weather") {
            text = text.changing(#"\b((?:check|confirm|verify|determine|decide|know|ask|see|wonder|find out|tell (?:me|us)) )weather (?=(?:i|we|you|she|he|they|it|there|(?:the|this|that|my|your|our) [\p{L}-]+(?: [\p{L}-]+)?) (?:can|could|will|should|must|would|is|are|was|were|works|has|have|had|needs|did|does|do)\b)"#) {
                $0[1] + "whether "
            }
        }
        if words.has("meat") {
            text = text.changing(#"\b((?:i|we|they|he|she|you)(?:['’]ll| will| can| could| should| want to| need to)|let['’]s|can we|can you) meat (?=(?:me|us|you|them|him|her|there|again|at|on|in|tomorrow|today|tonight|after|before|next|for lunch)\b)"#) {
                $0[1] + " meet "
            }
        }
        if words.has("contacts") {
            text = text.changing(#"\bcontacts(?= of (?:this|the|my|your|that|a) (?:sentence|paragraph|passage|statement|prompt|word|phrase|discussion|conversation|text|question|document|request)\b)"#) { _ in "context" }
            if lower.hasCleanupMatch(#"\b(?:model|llm|gpt|tokenizer|token|prompt|language|attention|transformer|inference|chatgpt|ai)\b"#),
               !lower.hasCleanupMatch(#"\b(?:open|close|address book|sync|phone|import|your|my) (?:the |my )?contacts\b"#) {
                text = text.changing(#"\bcontacts (window|length|limit|size)\b"#) { "context " + $0[1] }
            }
            text = text.changing(#"\b(more|enough|some|sufficient) contacts (?=to (?:better )?(?:understand|interpret|explain|clarify|read|answer) (?:this|that|the|my|your) (?:sentence|text|word|passage|phrase|question|prompt|statement|paragraph)\b)"#) { $0[1] + " context " }
        }
        if !policy.keepRepetitions && words.any(repetition) {
            text = text.changing(#"\b((?:send|tell|show|give|let) (?:me|us)|(?:review|check|read) (?:the|my|this) [\p{L}]{3,26}) +\1\b(?= [\p{L}])"#) { $0[1] }
        }
        if words.has("there") || words.has("you") {
            text = text.changing(ownership) { $0[1] + ($0[2].lowercased() == "there" ? " their " : " your ") }
        }
        if words.has("your") || words.has("their") || words.has("its") {
            if words.has("your") {
                text = text.changing(#"\b(if|when|whether|while|unless|hope|think|know) your (?=(?:available|free|ready|busy|able|still available|still free|still working)(?:[.!?,]|$| (?:to|for|on|at|today|now|this|after|before|later|tomorrow|tonight|next|then|and)\b))"#) {
                    $0[1] + " you're "
                }
            }
            text = text.changing(pronouns) { m in
                let pair = m[0].split(separator: " ", maxSplits: 1)
                guard pair.count == 2 else { return m[0] }
                let word = pair[0].lowercased()
                let replacement = word == "your" ? "you're" : word == "their" ? "they're" : "it's"
                return replacement + " " + pair[1]
            }
        }
        if policy.style != .messaging {
            if agreement {
                text = text.changing(#"\b(there) is (?=(?:[2-9]|[1-9][0-9]|two|three|four|five|six|seven|eight|nine|ten|several|many|multiple) (?:items|things|changes|people|reasons|files|points|steps|issues|problems|options|questions|tasks|ways|errors|cases)\b)"#) { $0[1] + " are " }
                    .changing(#"\b(the|these|my|our|your|those) (files|issues|tasks|results|reports|changes|slides|items|documents) is (?=(?:(?:already|now|still|currently|almost) )?(?:ready|available|finished|complete|in|on|attached|working|wrong|correct|saved|missing|updated|listed)\b)"#) { $0[1] + " " + $0[2] + " are " }
            }
            if words.has("needs") {
                text = text.changing(#"\b(we|they|you|i) needs to\b"#) { $0[1] + " need to" }
            }
            if words.has("you") {
                text = text.changing(#"\b(i|we) (need|want|would like) you (?=(?:send|tell|show|make|give|check|verify|test|start|review|fix|complete|take|create|build|explain|write|look|do|help|call|update|format|read|run|use|finish|keep|implement|improve|ensure|find|change|add|remove|summarize|bring)\b)"#) { $0[1] + " " + $0[2] + " you to " }
            }
            if words.has("look") || words.has("if") {
                text = text.changing(#"\b(look forward to) (hear|meet|work|speak|talk|see|learn|read|discuss|connect)\b"#) { $0[1] + " " + $0[2] + "ing" }
                    .changing(#"\b(let (?:me|us) know if) have (?=(?:any|a|more|other|questions)\b)"#) { $0[1] + " you have " }
            }
            if words.has("suppose") || words.has("alot") || words.has("loose") {
                text = text.changing(#"\b(am|is|are|was|were) suppose to\b"#) { $0[1] + " supposed to" }
                    .changing(#"\balot of\b"#) { _ in "a lot of" }
                    .changing(#"\b(to|will|could|might) loose (?=(?:the game|access|weight|money|time|data|my job)\b)"#) { $0[1] + " lose " }
            }
        }
        if words.has("you") || words.has("what") || words.has("how") {
            text = text.changing(independent) { $0[1] + ". " + $0[2].prefix(1).uppercased() + $0[2].dropFirst() + " " }
        }
        return text
    }
}

