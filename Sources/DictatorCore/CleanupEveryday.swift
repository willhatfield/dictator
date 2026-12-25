import Foundation

extension Cleanup {
    private static let emojiNames = [
        "smile": "😊", "smiley": "😊", "smiley face": "😊", "smiling face": "😊", "slight smile": "🙂",
        "grinning face": "😀", "laughing": "😂", "laughing crying": "😂", "tears of joy": "😂",
        "face with tears of joy": "😂", "laughing face": "😂", "rolling on the floor laughing": "🤣",
        "wink": "😉", "winking face": "😉", "heart eyes": "😍", "kiss": "😘", "blush": "😊",
        "sunglasses": "😎", "crying": "😢", "crying face": "😢", "sad face": "😢",
        "loudly crying": "😭", "thinking": "🤔", "thinking face": "🤔", "eye roll": "🙄",
        "shrug": "🤷", "face palm": "🤦", "mind blown": "🤯", "skull": "💀", "eyes": "👀",
        "thumbs up": "👍", "thumbs down": "👎", "clap": "👏", "clapping": "👏", "wave": "👋",
        "waving hand": "👋", "praying hands": "🙏", "folded hands": "🙏", "raised hands": "🙌",
        "fingers crossed": "🤞", "ok hand": "👌", "muscle": "💪", "handshake": "🤝",
        "heart": "❤️", "red heart": "❤️", "blue heart": "💙", "green heart": "💚", "white heart": "🤍",
        "yellow heart": "💛", "purple heart": "💜", "broken heart": "💔", "heart hands": "🫶",
        "fire": "🔥", "sparkles": "✨", "rocket": "🚀", "party popper": "🎉", "party": "🎉",
        "celebration": "🎉", "confetti": "🎉", "trophy": "🏆", "soccer ball": "⚽", "star": "⭐",
        "hundred": "💯", "one hundred": "💯", "green check": "✅", "check mark": "✅",
        "checkmark": "✅", "cross mark": "❌", "red flag": "🚩", "light bulb": "💡"
    ]
    private static let emojiPattern: String = {
        let names = emojiNames.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        return #"\b(?:(?:insert |add )?(?:("# + names + #") emoji|emoji (?:of )?("# + names + #")))\b(?! (?:means?|is|are|was|looks?|represents?|in|for|on|from)\b)"#
    }()

    static func spokenEmoji(_ input: String) -> String {
        guard input.localizedCaseInsensitiveContains("emoji") else { return input }
        if input.hasCleanupMatch(#"^(?:what|why|how|where|does|which|when|explain|describe|spell|say|the)\b.*\bemoji\b"#) { return input }
        return input.changing(emojiPattern) { m in
            emojiNames[(m[1].isEmpty ? m[2] : m[1]).lowercased()] ?? m[0]
        }
    }

    private static let regionPairs = [
        "color": "colour", "colors": "colours", "favorite": "favourite", "favorites": "favourites",
        "behavior": "behaviour", "labor": "labour", "center": "centre", "centers": "centres",
        "organization": "organisation", "organize": "organise", "organized": "organised",
        "recognize": "recognise", "analyze": "analyse", "analyzed": "analysed", "traveling": "travelling",
        "canceled": "cancelled", "gray": "grey", "defense": "defence", "optimize": "optimise",
        "optimization": "optimisation", "neighbor": "neighbour", "honor": "honour", "familiarize": "familiarise"
    ]
    private static let regionPattern = #"(?<![\w/@.-])("# + (Array(regionPairs.keys) + Array(regionPairs.values)).joined(separator: "|") + #")(?![\w/@-]|\.\w)"#
    static func applySpelling(_ text: String, british: Bool) -> String {
        text.changing(regionPattern) { m in
            let key = m[0].lowercased()
            guard let replacement = british ? regionPairs[key] : regionPairs.first(where: { $0.value == key })?.key else { return m[0] }
            if m[0] == m[0].uppercased() { return replacement.uppercased() }
            return m[0].first?.isUppercase == true ? replacement.capitalized : replacement
        }
    }

    /// Require a spoken dot and a known file extension. Ordinary phrases
    /// such as "dot product" and prose containing "dash" stay untouched.
    static func spokenFiles(_ input: String) -> String {
        guard input.localizedCaseInsensitiveContains(" dot ") else { return input }
        let extensionName = #"(?:swift|m|cpp|h|hpp|go|rs|py|json|md|txt|js|ts|jsx|tsx|html|csv|css|pdf|yml|yaml|sh|java|kt|sql|toml|xml|log|ini|env|zip|docx?|xlsx?|pptx?|png|jpe?g|mov|mp4|wav|c s v|p d f|p y|t x t|j s o n|p n g|m d|h t m l|j s|t s|c p p)"#
        let stem = #"([\p{L}\d_][\w-]{0,60}(?: (?:dot|dash|underscore|hyphen) +[\w-]+){0,5})"#
        return input.changing(#"(?<![\w./@-])"# + stem + " +dot +(" + extensionName + #")\b(?! +dot\b)"#) { parts in
            let stem = parts[1].changing(#" +(dot|dash|underscore|hyphen) +"#) {
                ["dot": ".", "dash": "-", "underscore": "_", "hyphen": "-"][$0[1].lowercased()] ?? $0[0]
            }
            return stem + "." + parts[2].lowercased().replacingOccurrences(of: " ", with: "")
        }
    }

    static func formatIdentifiers(_ text: String) -> String {
        guard text.hasCleanupMatch(#"\b(?:camel|pascal|snake) ?case\b"#) else { return text }
        let word = #"(?!(?:is|was|means|uses?|for|in|and|with|or|to|style|convention|naming|equals?|plus|minus|open|close|dot|comma|end|then|as)\b)[\p{L}\d]+"#
        return text.changing(#"\b(camel|pascal|snake) ?case[:,]? +("# + word + "(?: +" + word + #"){0,7})(?: end (?:case|identifier))?(?=[,.;:!?\n]|$| (?:equals?|plus|minus|open|close|dot|comma|end|then|as|(?:and|or) +(?:camel|pascal|snake) ?case)\b)"#) { m in
            let words = m[2].lowercased().split(separator: " ").map(String.init)
            if m[1].lowercased() == "snake" { return words.joined(separator: "_") }
            let camel = m[1].lowercased() == "camel"
            return words.enumerated().map { index, word in
                if index == 0 && camel { return word }
                if ["id","url","ui","uuid","html","api","http","json","sql"].contains(word) { return word.uppercased() }
                return word.capitalized
            }.joined()
        }
    }

    private static let days = [
        "first","second","third","fourth","fifth","sixth","seventh","eighth","ninth","tenth","eleventh","twelfth",
        "thirteenth","fourteenth","fifteenth","sixteenth","seventeenth","eighteenth","nineteenth","twentieth",
        "twenty first","twenty second","twenty third","twenty fourth","twenty fifth","twenty sixth",
        "twenty seventh","twenty eighth","twenty ninth","thirtieth","thirty first"
    ]
    private static let dayWords = days.sorted { $0.count > $1.count }.joined(separator: "|").replacingOccurrences(of: " ", with: "[ -]")
    private static let monthPattern = #"(January|February|March|April|May|June|July|August|September|October|November|December)"#
    private static let timeHour = #"(1[0-2]|0?[1-9]|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"#
    private static let minutes = #"(?:oh |zero )?(?:"# + pair + #"|[0-5]\d)"#
    private static let phoneDigit = #"(?:[0-9]{1,4}|oh|zero|one|two|three|four|five|six|seven|eight|nine)"#

    static let revisionMarker = #"[, .—–-]+(?:(?:actually|sorry|no|i mean)[, .—–-]+)?(?:actually|sorry|i mean|make (?:that|it)|rather|no)[, .—–-]+"#

    private static func removeRedundantCurrency(_ input: String) -> String {
        guard input.contains(where: { "$€£¥".contains($0) }) else { return input }
        return input.changing(#"([$€£¥])(\d+(?:\.\d{1,2})?) (dollars?|euros?|pounds? sterling|yen)\b"#) { parts in
            let matching = ["$":"dollar", "€":"euro", "£":"pound", "¥":"yen"]
            guard let name = matching[parts[1]], parts[3].lowercased().hasPrefix(name) else { return parts[0] }
            return parts[1] + parts[2]
        }
    }

    static func correctCalendarAlternatives(_ input: String) -> String {
        let marker = revisionMarker
        var text = removeRedundantCurrency(input)
        let weekday = #"(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today|yesterday)"#
        let modifier = #"(?:(?:this|next|last) )?"#
        // Only collapse repeated scheduling frames when both alternatives
        // are dates, not unrelated phrases after "actually".
        text = text.changing(#"\b((?:let['’]s|we (?:can|should|will)) (?:meet|go|leave|start)(?: on)? )"# +
                             modifier + weekday + marker + #"\1("# + modifier + weekday + ")" + SpeechRevision.dayBoundary) { $0[1] + $0[2] }
        text = text.changing(#"\b"# + modifier + weekday + marker + #"(?:on )?((?:this|next|last) "# + weekday + ")" + SpeechRevision.dayBoundary) { $0[1] }
        text = text.changing(#"\b"# + weekday + marker + #"(?:on )?("# + weekday + ")" + SpeechRevision.dayBoundary) { $0[1] }
        let amount = #"(?:\d+(?:\.\d+)?|"# + integer + #"(?: point "# + pair + #")?)"#
        let units = #"(dollar|euro|hour|minute|day|week|kilogram|mile|meter|gram|pound|percent)"#
        text = text.changing(#"\b"# + amount + " " + units + "s?" + marker + "(" + amount + #" \1s?)\b"#) { $0[2] }
        // A unit may be elided from the correction only at a hard stop.
        // "Five miles, actually six hours" must never become six miles.
        text = text.changing(#"\b"# + amount + " " + units + "s?" + marker + "(" + amount + #")(?=[.!?]?(?:$| +(?-i:[A-Z])))"#) {
            let plural = value($0[2]) == "1" || $0[1].lowercased() == "percent" ? "" : "s"
            return $0[2] + " " + $0[1] + plural
        }
        text = text.changing(#"(?<!\w)([$€£¥])\d+(?:\.\d{1,2})?"# + marker + #"(\1\d+(?:\.\d{1,2})?)(?!\d)"#) { $0[2] }
        let meridian = #"(?: ?[ap]\.? ?m\.?)"#
        text = text.changing(#"\b"# + timeHour + meridian + marker + "(?:at )?(" + timeHour + meridian + #")(?=[.,?! ]|$)"#) { $0[2] }
        if text.hasCleanupMatch(#"\b"# + monthPattern + #"\b"#) {
            let date = monthPattern + #"(?: the)? (?:"# + dayWords + #"|\d{1,2}(?:st|nd|rd|th)?)"#
            text = text.changing(#"\b"# + date + marker + "(?:on )?(" + date + #")\b"#) { $0[2] }
        }
        let time = timeHour + #"(?: +|:)"# + minutes + #"(?: ?[ap]\.? ?m\.?)?"#
        text = text.changing(#"\b"# + time + marker + "(?:at )?(" + time + #")\b"#) { $0[2] }
        return text
    }

    private static func largeQuantities(_ text: String) -> String {
        guard text.hasCleanupMatch(#"\b(?:thousand|million|billion)\b"#) else { return text }
        let pattern = #"\b("# + integer + #") (thousand|million|billion)(?: (?:and )?("# + integer + #") (thousand|million))?(?: (?:and )?("# + integer + #") (thousand))?(?: (?:and )?("# + integer + #"))?\b"#
        let factor = ["thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000]
        return text.changing(pattern) { m in
            var total = 0, previous = Int.max
            for index in [1, 3, 5, 7] where !m[index].isEmpty {
                let scale = index == 7 ? 1 : factor[m[index+1].lowercased()] ?? 1
                guard let chunk = Int(value(m[index])), (0...999).contains(chunk), scale < previous else { return m[0] }
                previous = scale
                total += chunk * scale
            }
            return String(total)
        }
    }

    static func moneyAmounts(_ input: String) -> String {
        guard input.hasCleanupMatch(#"\b(?:dollars?|euros?|pounds? sterling|yen|cents?)\b"#) else { return input }
        return removeRedundantCurrency(input).changing(#"(?<![\w,.$€£¥])(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?|"# + integer + #") (dollars?|euros?|pounds? sterling|yen)(?: (?:and )?("# + pair + #"|\d{1,2}) cents?)?\b"#) { m in
            let unit = m[2].lowercased()
            let currency = unit.hasPrefix("dollar") ? "$" : unit.hasPrefix("euro") ? "€" : unit.hasPrefix("pound") ? "£" : "¥"
            if !m[3].isEmpty && (m[1].contains(".") || currency == "¥") { return m[0] }
            let cents = m[3].isEmpty ? "" : String(format: ".%02d", Int(value(m[3])) ?? 0)
            let amount = value(m[1])
            let parts = amount.split(separator: ".")
            guard let whole = parts.first else { return m[0] }
            var grouped = ""
            if whole.count >= 4 && whole.allSatisfy(\.isNumber) {
                for (i, digit) in whole.enumerated() {
                    if i > 0 && (whole.count - i).isMultiple(of: 3) { grouped += "," }
                    grouped.append(digit)
                }
            } else { grouped = String(whole) }
            let fraction = parts.count == 2 ? "." + parts[1] + (parts[1].count == 1 ? "0" : "") : ""
            return currency + grouped + fraction + cents
        }
    }

    /// Keep every digit of explicitly international phone numbers. Use
    /// familiar grouping only for known country and length combinations.
    private static func internationalPhones(_ input: String) -> String {
        guard input.contains("+") || input.localizedCaseInsensitiveContains("plus ") else { return input }
        let intro = #"\b((?:(?:my|our|your|his|her|their) number (?:is )?|(?:phone|mobile|cell|fax) (?:number )?(?:is |at |: )?|(?:call|text|reach) (?:me )?(?:at )?))"#
        let country = #"(?:forty[ -]four|thirty[ -]three|forty[ -]nine|sixty[ -]one|ninety[ -]one|\d{1,15}|"# + phoneDigit + ")"
        let pattern = intro + #"(?:plus +|\+)("# + country + #"(?:[ ,.-]+"# + phoneDigit + #"){0,14})(?![\w-])"#
        return input.changing(pattern) { parts in
            var number = parts[2].lowercased()
            if let first = number.cleanupMatches(#"^(?:forty[ -]four|thirty[ -]three|forty[ -]nine|sixty[ -]one|ninety[ -]one)\b"#).first {
                let phrase = (number as NSString).substring(with: first.range)
                number = value(phrase) + String(number.dropFirst(phrase.count))
            }
            let digits = number.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map { $0 == "oh" ? "0" : value(String($0)) }.joined()
            guard (8...15).contains(digits.count), digits.first != "0", digits.allSatisfy(\.isNumber) else { return parts[0] }
            if digits.first == "1" {
                guard digits.count == 11 else { return parts[0] }
                let local = digits.suffix(10)
                return parts[1] + "+1 (" + local.prefix(3) + ") " + local.dropFirst(3).prefix(3) + "-" + local.suffix(4)
            }
            if digits.hasPrefix("4420") && digits.count == 12 {
                return parts[1] + "+44 20 " + digits.dropFirst(4).prefix(4) + " " + digits.suffix(4)
            }
            return parts[1] + "+" + digits
        }
    }

    private static func validDay(_ spoken: String, month: String) -> Int? {
        let day = spoken.lowercased().replacingOccurrences(of: "-", with: " ")
        guard let count = days.firstIndex(of: day).map({ $0 + 1 }) ?? Int(day.prefix(while: \.isNumber)) else { return nil }
        let month = month.capitalized
        let maximum = month == "February" ? 29 : ["April","June","September","November"].contains(month) ? 30 : 31
        return (1...maximum).contains(count) ? count : nil
    }

    static func everydayNumbers(_ text: String) -> String {
        var result = largeQuantities(text)
        if result.hasCleanupMatch(#"\b(?:phone|number|call|text|reach|mobile|cell|fax)\b"#) {
            result = internationalPhones(result)
            result = result.changing(#"\b((?:(?:my|our|your|his|her|their) number (?:is )?|(?:phone|mobile|cell|fax) (?:number )?(?:is |at |: )?|(?:call|text|reach) (?:me )?(?:at )?))((?:\+?1[ -])?\d{10}|\+?"# + phoneDigit + #"(?:[ ,.-]+"# + phoneDigit + #"){2,14})(?![\w-])"#) { m in
                let digits = m[2].lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                    .map { $0 == "oh" ? "0" : value(String($0)) }.joined()
                let country = digits.count == 11 && digits.first == "1"
                guard country || digits.count == 10 else { return m[0] }
                let local = digits.suffix(10)
                return m[1] + (country ? "+1 " : "") + "(" + local.prefix(3) + ") " + local.dropFirst(3).prefix(3) + "-" + local.suffix(4)
            }
        }
        if result.hasCleanupMatch(#"\b"# + monthPattern + #"\b"#) {
            result = result.changing(#"\b(?:the )?("# + dayWords + #"|\d{1,2}(?:st|nd|rd|th)?) +of +"# + monthPattern + #"\b"#) {
                validDay($0[1], month: $0[2]) == nil ? $0[0] : $0[2] + " " + $0[1]
            }
            result = result.changing(#"\b"# + monthPattern + #"(?: the)? +("# + dayWords + #"|\d{1,2}(?:st|nd|rd|th)?)(?! (?:place|prize|round|time|person)\b)(?:,? +((?:19|20)\d{2}|(?:nineteen|twenty) (?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[ -](?:one|two|three|four|five|six|seven|eight|nine))?))?\b"#) { m in
                guard let n = validDay(m[2], month: m[1]) else { return m[0] }
                let month = m[1].capitalized
                let year = m[3].split(separator: " ", maxSplits: 1).map(String.init)
                let suffix = year.isEmpty ? "" : ", " + year.map(value).joined()
                return month + " " + String(n) + suffix
            }
        }
        if result.hasCleanupMatch(#"\b(?:[ap]\.? ?m\.?|o['’]?clock)\b"#) {
            result = result.changing(#"(?<![\w:/.-])"# + timeHour + #"(?:(?: +|:)("# + minutes + #"))? *(?:o['’]?clock )?([ap])\.? ?m\b(?:\.(?= +(?-i:[a-z])))?(?=\s|[.,;!?]|$)"#) { m in
                let minutes = m[2].lowercased().replacingOccurrences(of: "oh ", with: "")
                guard let minute = Int(value(minutes)), minute < 60 else { return m[0] }
                let formatted = m[2].isEmpty ? "" : String(format: ":%02d", minute)
                return value(m[1]) + formatted + " " + m[3].uppercased() + "M"
            }
        }
        if result.hasCleanupMatch(#"\b(?:at|by|around|until|before|after)\b"#) {
            let clearMinute = #"(?:oh [a-z]+|zero [a-z]+|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|(?:twenty|thirty|forty|fifty)(?:[ -](?:one|two|three|four|five|six|seven|eight|nine))?|[0-5]\d)"#
            result = result.changing(#"\b(at|by|around|until|before|after) +"# + timeHour + " +(" + clearMinute + #")\b(?! (?:dollars?|euros?|pounds?|percent|times|miles?|minutes?|hours?|seconds?|degrees?)\b)"#) { m in
                let minute = m[3].lowercased().replacingOccurrences(of: "oh ", with: "")
                guard let n = Int(value(minute)), (1...59).contains(n) else { return m[0] }
                return m[1] + " " + value(m[2]) + String(format: ":%02d", n)
            }
        }
        return result
    }
}
