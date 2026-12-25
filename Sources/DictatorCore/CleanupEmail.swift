import Foundation

extension Cleanup {
    // Only inspect the edges of the dictation. No document or mailbox access.
    private static let greeting = #"^(to whom (?:it|this) may concern|to(?= the (?:[\p{L}-]+ ){0,4}(?:committee|panel|board|team|department|office|staff|school|college|institute|center|centre|division|council)\b)|dear|respected|good morning|good afternoon|good evening|good day|morning|afternoon|evening|(?:hi|hello|hey)(?: there| again)?|howdy|greetings|happy (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|holidays|new year))(?=$|[\s,.:;!—–-])([ \t,.:;!\n—–-]*)"#
    private static let title = #"(?:(?:dr|mr|ms|mrs|mx|prof)\.?|professor|doctor|coach|dean|director|president|judge|captain|reverend|drs\.?|professors|chancellor|chair|officer|counselor|pastor)"#
    private static let nameWord = #"[\p{L}][\p{L}\p{M}’'\-]{0,39}"#
    private static let nameToken = #"(?:\p{L}\.(?= )|"# + nameWord + ")"
    private static let bodyStart = #"(?:i|we|you|your|how|could|can|just|do|did|does|thanks|thank|attached|please|would|will (?:you|we|this(?! (?:is|will|needs|has|should|would)\b)|there)|hope (?:you|all|this|things|everything|the)|following up|here|this|the|let|my|our|sorry|are|as|is|it|when|what|where|why|wanted|quick question|checking in|reaching out|looking forward|per your|regarding|apologies|congratulations|great to|nice to|happy to|sending|see attached|a quick|below|there is|there are)\b"#
    // Prefer the first credible body boundary. Dots in titles and initials
    // belong to the addressee. A comma-list can end in "and" or "&".
    private static let recipient: String = {
        let person = "(?:" + title + " +)?" + nameToken + "(?: +" + nameToken + "){0,2}?"
        let shared = title + " +(?:and|&) +" + title + " +" + nameToken + "(?: +" + nameToken + "){0,2}?"
        let group = "(?:(?:" + person + #", +){0,3}"# + person + #",? +(?:and|&) +"# + person + ")"
        let single = "(?:" + title + " +)?" + nameToken + "(?: +" + nameToken + "){0,5}?"
        return "^(sir/madam|" + shared + "|" + group + "|" + single + #")(?:(?: *[,.!:;\n—–]+[ \n]*)| +(?="# + bodyStart + ")|$)"
    }()
    private static let mailLead = #"^(?:i (?:hope|wanted to|am writing|am reaching out|am following up|have attached|was wondering|just wanted|would like to)|i['’](?:m (?:writing|reaching out|following up|checking in)|ve attached)|we (?:are writing|wanted to|have attached)|please (?:find|review|see attached|let me know)|attached|thank you for|thanks for (?:your|getting back)|hope (?:you|this|all)|following up|as discussed|per our|regarding)\b"#

    // More distinctive phrases also work in editors that supply no mail hint.
    private static let formalClosings: Set<String> = [
        "best regards", "kind regards", "warm regards", "warmest regards", "kindest regards",
        "with regards", "with kind regards", "with best regards", "with warm regards", "regards",
        "best wishes", "very best wishes", "with best wishes", "warmest wishes", "warm wishes",
        "all the best", "all my best", "my best", "very best", "best of luck",
        "sincerely", "yours sincerely", "sincerely yours", "yours faithfully", "faithfully yours",
        "yours truly", "very truly yours", "yours very truly", "truly yours", "yours",
        "respectfully", "respectfully yours", "yours respectfully", "very respectfully",
        "respectfully submitted", "with respect", "cordially", "cordially yours", "warmly",
        "with thanks", "with many thanks", "with gratitude", "with appreciation",
        "with sincere thanks", "with sincere gratitude", "gratefully", "gratefully yours",
        "thanks and regards", "thank you and best regards", "thanks and best regards",
        "with love", "lots of love", "much love", "lovingly", "fondly", "with affection",
        "all the very best", "with all best wishes", "best always", "best to you", "my very best",
        "with warmest regards", "with kindest regards", "with best wishes and thanks", "with deep appreciation",
        "with sincere appreciation", "with heartfelt thanks", "with many thanks and best wishes",
        "thanks and best wishes", "thank you and regards", "thanks and kind regards", "thank you and kind regards",
        "yours cordially", "yours gratefully", "yours in service", "sincerest regards", "in gratitude",
        "with profound respect", "with much appreciation", "yours with thanks", "appreciatively",
        "with every good wish", "with warm wishes", "with warmest wishes", "with my best regards",
        "all the best wishes", "best wishes always", "with great appreciation", "with my sincere thanks",
        "with my thanks", "with much gratitude", "with sincere regards", "my sincerest thanks",
        "yours in solidarity", "in solidarity", "yours in appreciation", "yours in friendship", "with kind thoughts"
    ]
    private static let casualClosings: Set<String> = [
        "best", "cheers", "take care", "talk soon", "talk to you soon", "speak soon",
        "speak to you soon", "see you soon", "see you then", "until next time", "love",
        "thanks", "thank you", "thank you again", "thanks again", "many thanks",
        "thanks a lot", "thanks so much", "thank you so much", "thanks very much",
        "thank you very much", "thanks in advance", "thank you in advance", "much appreciated",
        "thanks a bunch", "thanks a ton", "appreciate it", "have a good day", "have a great day",
        "have a nice day", "have a great weekend", "have a good weekend", "enjoy your weekend",
        "have a good evening", "have a great week", "have a nice weekend", "have a wonderful weekend",
        "have a great evening", "have a wonderful day", "have a good week", "have a good one",
        "have a great rest of your day", "have a great rest of the day", "enjoy the rest of your day",
        "enjoy the rest of your week", "enjoy the weekend", "enjoy your day", "thanks and take care",
        "take care and stay safe", "stay safe", "be well", "until then", "until we meet again",
        "talk later", "talk to you later", "catch you later", "see you tomorrow", "see you next week",
        "thanks again and take care", "many thanks in advance", "many thanks again", "all my thanks",
        "thanks and have a great day", "thanks and have a good day", "thank you and have a great day",
        "thanks and have a great weekend", "thank you and have a great weekend", "thank you once again",
        "thanks so much again", "thank you so much again", "thanks a million", "cheers and thanks",
        "stay well", "take good care", "all the best for now", "see you around", "see you later",
        "have a lovely day", "have a lovely weekend", "have a wonderful week", "have a good night",
        "have a great night", "enjoy the rest of your weekend", "thanks for now", "cheers for now",
        "thanks and cheers", "best for now", "thanks again and best regards", "bye for now"
    ]
    // Without a following signature these are usually part of the actual message.
    private static let signedSentences: Set<String> = [
        "thank you for your time", "thank you for your help", "thank you for your consideration",
        "thanks for your time", "thanks for your help", "thanks for your consideration",
        "thank you for your time and consideration", "looking forward to hearing from you",
        "i look forward to hearing from you", "i look forward to hearing back from you",
        "looking forward to hearing back from you", "i look forward to your response",
        "looking forward to your response", "looking forward to meeting you", "looking forward to speaking with you",
        "thank you again for your time", "thank you again for your help", "thank you again for your consideration",
        "thanks again for your time", "thanks again for your help", "thanks again for everything",
        "thanks in advance for your help", "thank you in advance for your help", "thanks for your support",
        "thank you for your support", "thank you for your assistance", "thank you for your attention",
        "thank you for your understanding", "thanks for your understanding", "thanks so much for your help",
        "thank you so much for your help", "thanks for everything", "thank you for everything",
        "thanks for your patience", "thank you for your patience", "i appreciate your help", "i appreciate your time",
        "peace", "best of luck to you", "happy holidays", "happy new year"
    ]
    // Longer courtesies only signal a closing when followed by a signature.
    // Keep qualifiers as spoken instead of folding them into a generic "Thanks".
    private static let courtesy: String = {
        let topic = #"(?:time|help|feedback|attention|consideration|assistance|support|patience|understanding|guidance|advice|input|effort|flexibility|kindness|cooperation|hard work|quick response|prompt reply|response|work)"#
        let object = #"(?:(?:all (?:of )?)?(?:your|the) )?"# + topic + "(?: and (?:your )?" + topic + ")?"
        let modifier = #"(?: again| in advance| so much| very much| once again| both| all)?"#
        let thanks = "(?:thank you|thanks|many thanks)" + modifier + " for (?:" + object +
            "|everything|considering my request|considering my application|reading|checking in|following up|getting back to me|taking the time)"
        let appreciate = "(?:i |we )?(?:really |greatly )?appreciate " + object
        return "(?:" + thanks + "|" + appreciate + "|thank you both|thanks both|(?:thank you|thanks) again in advance|you have my sincerest thanks)"
    }()
    private static func signedOnly(_ key: String) -> Bool {
        signedSentences.contains(key) || key.hasCleanupMatch("^" + courtesy + "$")
    }

    // Composable wishes cover "Have a nice rest of your week" without
    // letting arbitrary phrases after "have" consume the end of a message.
    private static let wish = #"(?:have (?:a (?:good|great|nice|wonderful|lovely|relaxing|fantastic|safe|pleasant|productive)|an (?:enjoyable|amazing|excellent)) (?:rest of (?:your|the) )?(?:day|week|weekend|evening|morning|afternoon|night|holiday|break|semester|summer|trip)|enjoy (?:the rest of )?(?:your|the) (?:day|week|weekend|evening|afternoon|holiday|break|semester|summer|trip))"#

    private static let signoff: String = {
        let choices = formalClosings.union(casualClosings).union(signedSentences)
            .sorted { $0.count > $1.count }.joined(separator: "|")
        let signature = "(?:" + title + " +)?" + nameToken + "(?: +" + nameToken + "){0,3}"
        let suffix = #"(, +(?:ph\.? ?d\.?|m\.?d\.?|j\.?d\.?|m\.?b\.?a\.?|r\.?n\.?|esq\.?|p\.?e\.?|jr\.?|sr\.?))?"#
        return #"(?:^|(?<=[\s—–]))("# + courtesy + "|" + choices + #"|(?:thanks|thank you) and "# + wish + "|" + wish + #")(?:([,.!:\s—–-]+)(?:("# + signature + ")" + suffix + #")?)?[.!]*$"#
    }()

    private static let groupTitle: String = {
        let entity = #"(?:committees?|boards?|panel|team|office|department|council|staff|faculty|class|association|society|unit|group|community|members|school|college|institute|center|centre|division)"#
        let descriptor = "(?: (?:of|for) (?!" + bodyStart + ")" + nameWord + "(?: +(?!" + bodyStart + ")" + nameWord + "){0,4})?"
        return #"(?:the )?(?:[\p{L}'’-]+ ){0,4}?"# + entity + descriptor
    }()
    private static let groupRecipient = #"^((?:members of (?:the )?|the )"# + groupTitle + #"|to (?:everyone|all|everybody)(?: (?:on|in) (?:the |our )?[\p{L}-]+(?: [\p{L}-]+){0,2}?)?)(?:[,.!:;\n—–]+[ \n]*| +(?="# + bodyStart + ")|$)"
    private static let nonNames: Set<String> = [
        "for", "from", "to", "you", "your", "again", "so", "in", "with", "of", "on", "the",
        "if", "it", "well", "a", "an", "very", "more", "time", "at", "is", "was", "one",
        "can", "could", "i", "me", "ever", "this", "my", "that", "part", "option", "choice", "way",
        "as", "gesture", "too", "always", "not", "work", "should", "would", "have", "has", "help",
        "do", "be", "take", "get", "send", "let", "try", "keep", "see", "by", "about",
        "we", "they", "he", "she", "all", "team", "solution", "plan", "thing", "results", "possible",
        "today", "tomorrow", "now", "later", "soon", "everyone", "but", "please", "how", "sounds",
        "great", "much", "go", "there", "really", "also", "back", "then", "up", "out",
        "both", "mate", "buddy", "folks", "guys", "friends", "everybody", "colleagues", "y’all", "y'all"
    ]
    // A leading clause or time adjunct can be followed by exactly the
    // same comma and pronoun as a name. Save capitalization for real names.
    private static let discourse: Set<String> = [
        "yes", "no", "okay", "ok", "actually", "unfortunately", "however", "also", "well", "sure",
        "finally", "first", "second", "honestly", "sorry", "instead", "meanwhile", "fortunately",
        "apparently", "personally", "similarly", "earlier", "yesterday", "previously", "recently", "lately",
        "initially", "alternatively", "otherwise", "therefore", "currently", "most", "perhaps", "last", "next",
        "later", "on", "after", "before", "during", "since", "despite", "as", "when", "once", "regardless",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"
    ]

    private static let collective: Set<String> = [
        "all", "team", "everyone", "there", "folks", "guys", "everybody", "friends",
        "class", "both", "colleagues", "students", "staff", "y'all", "y’all", "group", "family", "faculty", "mate"
    ]

    private static func initialCapital(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func nameCase(_ name: String, recipient: Bool = false) -> String {
        let parts = name.split(separator: " ")
        return parts.enumerated().map { offset, word in
            let text = String(word)
            let key = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if key == "sir/madam" { return "Sir/Madam" }
            if ["and", "or"].contains(key) || (recipient && collective.contains(key) &&
                (offset == 0 || parts[offset - 1].lowercased() == "and")) ||
                (offset > 0 && ["de", "del", "la", "van", "von", "der", "den", "da", "of", "for", "the"].contains(key)) {
                return text.lowercased()
            }
            return initialCapital(text)
        }.joined(separator: " ")
    }

    private struct Opening {
        let line: String
        let remainder: String
        let strong: Bool
    }

    private static func emailOpening(_ text: String, inMail: Bool) -> Opening? {
        let head = String(text.prefix(240))
        let source = head as NSString
        let hello = head.cleanupMatches(greeting).first
        let phrase = hello.map { source.substring(with: $0.range(at: 1)) } ?? ""
        let gap = hello.map { source.substring(with: $0.range(at: 2)) } ?? ""
        let start = hello.map { NSMaxRange($0.range) } ?? 0
        let rest = source.substring(from: start)
        if hello != nil, gap.trimmedForCleanup.isEmpty, !gap.contains("\n"),
           rest.hasCleanupMatch(#"^(?:is|was|means|sounds|has|can be|isn['’]t|wasn['’]t) (?:a |an |the |my |our |your |not |how |what |like |used |often )"#) {
            // The greeting is the subject being discussed, not a salutation.
            return nil
        }
        if ["morning", "afternoon", "evening"].contains(phrase.lowercased()),
           gap.trimmedForCleanup.isEmpty, !gap.contains("\n"),
           rest.hasCleanupMatch(#"^(?:meetings?|sessions?|classes|traffic|tea|light|trains?|flights?|calls?|lessons?|practices?|workouts?|lectures?|appointments?|hours?|shifts?|events?|walks?|runs?|plans?|activities|sunlight|weather|routines?)\b"#) {
            return nil
        }
        let formal = phrase.lowercased().hasPrefix("to whom ")
        let titled = rest.hasCleanupMatch("^" + title + #"(?=[ ,:!\n]|$)"#)
        guard hello != nil || titled || inMail else { return nil }
        let startsBody = rest.hasCleanupMatch("^" + bodyStart)
        var length = start
        var addressee = ""
        var directAddress = false
        if hello != nil, !gap.contains("\n"), let hit = rest.cleanupMatches(groupRecipient).first {
            let candidate = (rest as NSString).substring(with: hit.range(at: 1))
            if candidate.lowercased().hasPrefix("to ") { addressee = candidate }
            else if candidate.lowercased().hasPrefix("the ") {
                addressee = "the " + nameCase(String(candidate.dropFirst(4)))
            } else { addressee = nameCase(candidate, recipient: true) }
            length += NSMaxRange(hit.range)
        } else if titled, hello != nil,
           let role = rest.cleanupMatches("^(" + title + #")[.,:! ]+(?="# + bodyStart + ")").first {
            addressee = initialCapital((rest as NSString).substring(with: role.range(at: 1)))
            length += NSMaxRange(role.range)
        } else if !formal, !gap.contains("\n"), !startsBody, let hit = rest.cleanupMatches(recipient).first {
            let candidate = (rest as NSString).substring(with: hit.range(at: 1))
            let words = candidate.lowercased().split(separator: " ").map(String.init)
            guard let first = words.first else { return nil }
            if ["hi", "hey", "hello"].contains(first) && first == phrase.lowercased() { return nil }
            let general = collective.contains(first)
            let standalone = hello == nil && !titled
            directAddress = rest.hasPrefix(candidate + ",") || rest.hasPrefix(candidate + ":")
            if standalone {
                // A bare first name is ambiguous. Require a mail field, an
                // explicit comma and a clear start to the following message.
                let tail = (rest as NSString).substring(from: NSMaxRange(hit.range))
                guard inMail, words.count <= 2, candidate.first?.isUppercase == true,
                      directAddress, tail.hasCleanupMatch("^" + bodyStart),
                      !discourse.contains(first)
                else { return nil }
            }
            guard general || !nonNames.contains(first), !["wait", "check", "let’s", "let's", "there's", "there’s"].contains(first),
                  !words.dropFirst().contains(where: { ["i", "you", "are", "is", "we", "was", "have", "can", "please",
                                                       "said", "told", "asked", "called"].contains($0) })
            else { return nil }
            length += NSMaxRange(hit.range)
            addressee = nameCase(candidate, recipient: true)
        } else if hello == nil || ["dear", "respected", "to"].contains(phrase.lowercased()) { return nil }

        let remainder = (text as NSString).substring(from: length).trimmedForCleanup
        let lead = String(remainder.prefix(100)).hasCleanupMatch(mailLead)
        if hello == nil && titled && !lead && !directAddress && !(inMail && remainder.isEmpty) { return nil }
        let strong = formal || titled || ["dear", "respected", "to"].contains(phrase.lowercased()) || lead
        if addressee.isEmpty && !formal {
            // "Hey, how are you?" and "Hello world" are ordinary conversation.
            if rest.hasCleanupMatch(#"^(?:how are you|what['’]s up|how['’]s it going)\??$"#) { return nil }
            if !rest.isEmpty && !startsBody && gap.trimmedForCleanup.isEmpty && !gap.contains("\n") { return nil }
        }
        let line = [initialCapital(phrase), addressee].filter { !$0.isEmpty }.joined(separator: " ")
        return Opening(line: initialCapital(line) + ",", remainder: remainder, strong: strong)
    }

    private static func emailClosing(_ body: String, inMail: Bool, hasOpening: Bool) -> (body: String, line: String)? {
        var tail = String(body.suffix(192))
        var source = tail as NSString
        guard var hit = tail.cleanupMatches(signoff).first,
              hit.range.location > 0 || body.utf16.count == source.length else { return nil }
        // A courtesy followed by a separate closing often has no recognized
        // comma. Prefer that complete closing over a name like "Kind Regards Will".
        let firstKey = source.substring(with: hit.range(at: 1)).lowercased()
        let candidate = hit.range(at: 3)
        if candidate.location != NSNotFound, !formalClosings.contains(firstKey),
           signedOnly(firstKey) || firstKey.hasCleanupMatch(#"^(?:thank you|thanks|many thanks|have |enjoy )"#) {
            let last = source.substring(from: candidate.location)
            if let next = last.cleanupMatches(signoff).first, next.range.location == 0 {
                let nextKey = (last as NSString).substring(with: next.range(at: 1)).lowercased()
                let hasName = next.range(at: 3).location != NSNotFound
                if formalClosings.contains(nextKey) || (hasName && ["best", "cheers", "take care"].contains(nextKey)) {
                    tail = last
                    source = tail as NSString
                    hit = next
                }
            }
        }
        func part(_ index: Int) -> String {
            let range = hit.range(at: index)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }
        let phrase = part(1)
        let key = phrase.lowercased()
        let separator = part(2)
        let signature = part(3)
        let signed = !signature.isEmpty
        let formal = formalClosings.contains(key)
        let explicit = separator.contains(where: { ",\n—–-".contains($0) })
        if !signed && signedOnly(key) { return nil }
        if signed && !formal && signature.hasCleanupMatch("^" + title + "$") { return nil }
        let words = signature.lowercased().split(separator: " ").map(String.init)
        let group = explicit && signature.hasCleanupMatch("^the (?:[\\p{L}'’-]+ ){1,2}(?:team|committee|staff|group|department|office|council|board)$")
        guard group || (!words.contains(where: nonNames.contains) && words.first != "and" && words.last != "and") else { return nil }

        let start = body.utf16.count - source.length + hit.range.location
        let preceding = (body as NSString).substring(to: start)
        var before = preceding.trimmedForCleanup
        let onNewLine = preceding.reversed().prefix(while: \.isWhitespace).contains(where: \.isNewline)
        let boundary = before.isEmpty || before.last.map { ".!?—–".contains($0) } == true || onNewLine
        let context = inMail || hasOpening
        guard context || (signed && (formal || (explicit && !before.isEmpty && boundary))) else { return nil }
        if !boundary {
            // Avoid turning "I love Sam", "the best solution", or "we should
            // talk soon" into a closing. Formal or signed endings are stronger.
            let previous = before.suffix(32).split(whereSeparator: \.isWhitespace).last?.lowercased() ?? ""
            let implicit = hasOpening && ["thanks", "thank you", "thanks again", "best regards",
                                          "kind regards", "warm regards", "thanks in advance", "cheers",
                                          "best wishes", "thank you very much", "thank you so much"].contains(key)
            guard signed || implicit,
                  !["the", "your", "our", "my", "his", "her", "their", "say", "saying", "send",
                    "give", "many", "with", "owe", "a", "of", "and", "i", "we", "sincere", "sincerest", "deepest", "special"].contains(previous),
                  !["love", "yours"].contains(key) || explicit else { return nil }
            if before.last == "," { before.removeLast() }
        }
        if signed && !explicit && !formal && !hasOpening && signature.first?.isUppercase != true && words.first != "will" {
            return nil
        }
        if let last = before.last, "—–".contains(last) { before.removeLast(); before = before.trimmedForCleanup }
        let line = initialCapital(phrase)
        if signed {
            var suffix = part(4)
            // Keep the last dot in "Ph.D." or "Jr.", strip a sentence
            // stop added by the recognizer to bare initials like "PhD".
            if suffix.hasSuffix("."), !suffix.dropLast().contains("."),
               !suffix.hasCleanupMatch(#"(?:jr|sr|esq)\.$"#) { suffix.removeLast() }
            let finalInitial = suffix.isEmpty && words.count > 1 && tail.hasSuffix(".") &&
                (words.last?.count == 1 || ["jr", "sr"].contains(words.last ?? ""))
            let name = nameCase(signature) + (finalInitial ? "." : "")
            return (before, line + ",\n" + name + suffix)
        }
        if formal || key == "best" || separator.contains(",") { return (before, line + ",") }
        return (before, line + (separator.contains("!") ? "!" : "."))
    }

    /// A name with diacritics can make a short English sign-off look like
    /// a language switch. Require a recognized salutation or complete signature.
    static func englishMailEdge(_ text: String) -> Bool {
        if text.utf16.count <= 240, text.hasCleanupMatch(greeting),
           let parsed = emailOpening(text, inMail: false), parsed.remainder.isEmpty {
            return true
        }
        guard text.utf16.count <= 192, let parsed = emailClosing(text, inMail: true, hasOpening: true)
        else { return false }
        return parsed.body.isEmpty && parsed.line.contains("\n")
    }

    /// A signature dictated separately can follow an existing message. Match
    /// only the two-line format emitted above, never an arbitrary line break.
    static func isEmailSignature(_ text: String) -> Bool {
        guard text.utf8.count <= 256, let separator = text.firstIndex(of: "\n"),
              separator > text.startIndex, text[text.index(before: separator)] == ",",
              !text[text.index(after: separator)...].contains("\n") else { return false }
        let phrase = text[..<text.index(before: separator)].lowercased()
        return formalClosings.contains(phrase) || casualClosings.contains(phrase) || signedOnly(String(phrase))
    }

    static func emailLayout(_ text: String, emailContext: Bool) -> (opening: String, body: String, closing: String) {
        let untouched = ("", text, "")
        guard !text.isEmpty else { return untouched }
        let greeting = emailOpening(text, inMail: emailContext)
        let body = greeting?.remainder ?? text
        var ending = emailClosing(body, inMail: emailContext, hasOpening: greeting != nil)
        // A postscript follows a signed closing. Never split at an isolated
        // "PS" inside the message or in a filename or URL.
        if ending == nil, let post = body.cleanupMatches(#"\s+(?:p\.? *s\.?|postscript)[:,.-]* +(?=\p{L})"#).last {
            let source = body as NSString
            let before = source.substring(to: post.range.location).trimmedForCleanup
            let postscript = source.substring(from: NSMaxRange(post.range)).trimmedForCleanup
            if let signed = emailClosing(before, inMail: emailContext, hasOpening: greeting != nil),
               signed.line.contains("\n"), !postscript.isEmpty {
                let punctuation = postscript.last?.isLetter == true ? "." : ""
                ending = (signed.body, signed.line + "\n\nP.S. " + initialCapital(postscript) + punctuation)
            }
        }
        guard emailContext || greeting?.strong == true || ending != nil else { return untouched }
        var opening = greeting?.line ?? ""
        var closing = ending?.line ?? ""
        var message = ending?.body ?? body
        if greeting != nil || ending != nil || emailContext {
            // These courtesy fragments are complete only with a clear
            // following clause. Keep "Thanks for your email about..." intact.
            message = message.changing(#"^((?:(?:many )?thanks|thank you)(?: so much| very much| again)? for (?:your (?:e-?mail|message|reply|response|quick reply|quick response|patience)|getting back to me|getting in touch|reaching out|following up|letting me know|taking the time to (?:reply|respond|write)|sending (?:this|that|it) (?:over|through)|(?:sharing|sending) (?:the|these|those|your) (?:updates?|details|files|slides|notes|documents?|reports?|information|materials)|the update)|(?:i['’]m |i am |we['’]re |we are )?sorry for (?:the |my |our )?(?:delay|late (?:response|reply)|delayed (?:response|reply))|(?:my |our )?apologies for (?:the |my |our )?(?:delay|late (?:response|reply)|delayed (?:response|reply)))[, ]+((?:i|we) (?:just |wanted |would |was |am |have |are |will |can |should |plan |need |hope |appreciate )|(?:i|we)['’](?:m|ll|ve|re|d) |please |(?:can|could|would) you )"#) { part in
                part[1] + ". " + initialCapital(part[2])
            }
        }
        if greeting != nil || ending != nil {
            // A spoken self-introduction often runs directly into the request.
            message = message.changing(#"^((?:this is|my name is|i['’]m) (?-i:\p{Lu}[\p{L}’'-]+)(?: (?-i:\p{Lu}[\p{L}’'-]+)){0,2}(?: (?:from|with|in) (?:[\p{L}-]+ ){0,5}[\p{L}-]+)?)[, ]+((?:i|we) (?:just |wanted |would |was |am |have |are )|i['’]m |please |could you |would you )"#) { part in
                part[1] + ". " + initialCapital(part[2])
            }
            // Dictation often omits the first stop between a courtesy opener
            // and the actual request. Require two independent clauses.
            message = message.changing(#"^((?:i |we )?hope (?:you(?: are|['’]re) (?:doing )?well|you (?:had|have had|are having) a (?:great|nice|good|wonderful|lovely|relaxing) (?:day|week|weekend|holiday|break)|your (?:day|week|weekend|semester) is going well|you['’]re having a (?:great|good|nice) (?:day|week|weekend)|(?:all|everything) is (?:going )?well|this (?:note|message|email) finds you well))[, ]+((?:i|we) (?:just |wanted |would |was |am |have |are )|i['’]m |please |could you |would you )"#) { part in
                part[1] + ". " + initialCapital(part[2])
            }
        }
        if !opening.isEmpty && !message.isEmpty { opening += "\n\n" }
        if !closing.isEmpty && (!opening.isEmpty || !message.isEmpty) { closing = "\n\n" + closing }
        return (opening, message, closing)
    }
}
