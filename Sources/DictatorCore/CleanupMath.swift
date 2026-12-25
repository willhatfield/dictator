import Foundation

extension Cleanup {
    private static let digits = ["zero","one","two","three","four","five","six","seven","eight","nine"]
    private static let teens = ["ten","eleven","twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen","nineteen"]
    private static let tens = ["twenty","thirty","forty","fifty","sixty","seventy","eighty","ninety"]

    private static let digit = "(?:" + digits.joined(separator: "|") + ")"
    static let pair = "(?:" + digit + "|" + teens.joined(separator: "|") + "|(?:" +
        tens.joined(separator: "|") + ")(?:[ -]" + digit + ")?)"
    static let integer = "(?:" + digit + " hundred(?: (?:and )?" + pair + ")?|" + pair + #"|\d+)"#

    static func value(_ phrase: String) -> String {
        if phrase.first?.isNumber == true { return phrase }
        var value = 0
        for word in phrase.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init) {
            if let d = digits.firstIndex(of: word) { value += d }
            if let t = teens.firstIndex(of: word) { value += 10 + t }
            if let t = tens.firstIndex(of: word) { value += 20 + t * 10 }
            if word == "hundred" { value *= 100 }
        }
        return String(value)
    }

    private static let numberWords = Set(digits + tens + teens + ["oh", "hundred", "thousand", "million", "billion"])
    private static let months: Set<String> = ["january","february","march","april","may","june","july",
        "august","september","october","november","december"]
    private static let currency: Set<String> = ["dollar","dollars","pound","pounds","euro","euros","yen","cents","cent"]
    private static let expressions = Set(greek.keys).union(["partial","delta","squared","cubed","power","equals","equal",
        "plus","minus","times","divided","degree","degrees","meter","meters","metre","metres","mole","moles",
        "pascal","pascals","kilopascal","kilopascals","kilogram","kilograms"])

    static func mathematicalPasses(_ input: String, policy: WritingOptions) -> String {
        let words = CleanupWords(input)
        let number = words.hasDigit || words.any(numberWords)
        let everyday = policy.smartQuantities && policy.output != .programming
        var result = input
        if everyday && (number || words.any(months)) { result = everydayNumbers(result) }
        if number { result = formatNumbers(result) }
        if everyday && number && words.any(currency) { result = moneyAmounts(result) }
        if policy.output == .programming || number && words.has("to") || words.any(expressions) {
            result = formatExpressions(result, mode: policy.output, commands: policy.commands)
        }
        return result
    }

    static func formatNumbers(_ input: String) -> String {
        var text = input
        if text.hasCleanupMatch(#"\bpoint\b"#) {
            let fraction = "(?:" + digit + #"(?: "# + digit + #"){0,11}|"# + pair + #"|\d+)"#
            text = text.changing(#"\b((?:negative |minus )?)("# + integer + ") point (" + fraction + #")\b"#) { m in
                let sign = m[1].isEmpty ? "" : "-"
                let words = m[3].split(separator: " ").map(String.init)
                let decimal = words.allSatisfy { digits.contains($0.lowercased()) } ?
                    words.map(value).joined() : value(m[3])
                return sign + value(m[2]) + "." + decimal
            }
        }
        // Restrict isolated number words to quantities. A sentence such as
        // "that was one of my favorites" should retain its natural phrasing.
        let unit = #"(?:miles?|kilomet(?:er|re)s?|met(?:er|re)s?|feet|foot|yards?|inch(?:es)?|grams?|kilograms?|pounds?|lit(?:er|re)s?|moles?|degrees?|kelvin|seconds?|minutes?|hours?|dollars?|percent|pascals?|kilopascals?|newtons?|joules?|watts?|millilit(?:er|re)s?|millimet(?:er|re)s?|centimet(?:er|re)s?|mph|kg|km|kpa|cm|mm|pm|am)\b"#
        text = text.changing(#"\b((?:negative |minus )?)("# + integer + ")(?= " + unit + ")") { m in
            (m[1].isEmpty ? "" : "-") + value(m[2])
        }
        text = text.changing(#"\b("# + integer + #")\b"#) {
            $0[1].contains(" ") || $0[1].contains("-") ? value($0[1]) : $0[0]
        }
        return text.changing(#"(\d) percent\b"#) { $0[1] + "%" }
    }

    private static let greek = [
        "alpha": "α", "beta": "β", "gamma": "γ", "theta": "θ", "lambda": "λ",
        "mu": "μ", "rho": "ρ", "sigma": "σ", "tau": "τ", "omega": "ω", "epsilon": "ε",
        "phi": "φ", "eta": "η", "pi": "π"
    ]

    private static let superscript: [Character: Character] = [
        "-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵",
        "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"
    ]

    static func formatExpressions(_ input: String, mode: OutputMode, commands: Bool) -> String {
        guard mode != .plain else { return input }
        let latex = mode == .latex
        let code = mode == .programming
        func power(_ base: String, _ exponent: String) -> String {
            if code { return base + "**" + exponent }
            if latex { return base + "^{" + exponent + "}" }
            return base + String(exponent.map { superscript[$0] ?? $0 })
        }

        var text = input
        if text.hasCleanupMatch(#"\bpartial\b"#) {
            text = text.changing(#"\bpartial derivative of ([a-z]) with respect to ([a-z])\b"#) { m in
                if code { return "d\(m[1])_d\(m[2])" }
                if latex { return #"\frac{\partial "# + m[1] + #"}{\partial "# + m[2] + "}" }
                return "∂" + m[1] + "/∂" + m[2]
            }
        }
        if text.hasCleanupMatch(#"\b(?:squared|cubed)\b"#) {
            text = text.changing(#"\b([a-z]|"# + integer + #") (squared|cubed)\b"#) { m in
                let base = m[1].count == 1 ? m[1] : value(m[1])
                return power(base, m[2].lowercased() == "squared" ? "2" : "3")
            }
        }
        if text.hasCleanupMatch(#"\bto the (?:power of|negative|minus|-?\d|zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)"#) {
            text = text.changing(#"\b([a-z]|"# + integer + #") to the (?:power of )?((?:negative |minus |-)?)("# + pair + #"|\d{1,3})\b"#) { m in
                let base = m[1].count == 1 ? m[1] : value(m[1])
                let sign = m[2].isEmpty ? "" : "-"
                return power(base, sign + value(m[3]))
            }
        }
        text = text.changing(#"\bdelta ([tpxvghs])\b"#) { m in
            let variable = m[1].lowercased() == "x" ? "x" : m[1].uppercased()
            return (code ? "delta_" : latex ? #"\Delta "# : "Δ") + variable
        }

        let names = greekPattern
        if text.hasCleanupMatch(#"\b"# + names + #"\b"#) {
            let symbol: ([String]) -> String = { m in
                let key = m[1].lowercased()
                if code { return key }
                if latex { return "\\" + key }
                return greek[key] ?? key
            }
            // Prefer neighboring mathematical cues, even in Unicode mode.
            // "alpha release" and "pi day" should stay conversational.
            text = text.changing(#"(?m)^"# + names + #"(?=[.!?]?$)"#, symbol)
            if (mode == .unicode || latex),
               text.hasCleanupMatch("^" + names + "(?:,? (?:and )?" + names + ")+[.]?$") {
                text = text.changing(#"\b"# + names + #"\b"#, symbol)
            }
            text = text.changing(#"\b"# + names + #"(?= (?:equals?|squared|cubed|plus|minus|times|divided by|over|subscript|coefficient|angle|is (?:equal to|(?:the )?(?:density|viscosity)|\d))\b| *[=+×÷²³])"#, symbol)
            text = text.changing(#"(?:\b(?:density|viscosity|symbol|variable|coefficient|angle|equals?|times|plus|minus) |[=×+÷] *)"# + names + #"\b"#) { m in
                String(m[0].dropLast(m[1].count)) + symbol(m)
            }
            text = text.changing(#"([α-ω]|\\[a-z]+) (squared|cubed)\b"#) { power($0[1], $0[2].lowercased() == "squared" ? "2" : "3") }
        }

        if code { return formatCode(text, commands: commands) }
        if text.hasCleanupMatch(#"\b(?:equals?|plus|minus|times|divided by)\b"#) {
            let spoken = "(?:" + operand + "|" + integer + ")"
            // Frequency is prose unless both operands are present. In
            // "the three times I called", I is a pronoun, not a variable.
            let operation = #" (equals?|plus|minus|times|divided by) (?!i(?:['’]| +(?!(?:plus|minus|times|equals?|divided|squared|cubed|over|to the)\b)\p{L}))"#
            text = text.changing(#"\b("# + integer + ")(?=" + operation + spoken + #"(?!\w))"#) { value($0[1]) }
            text = text.changing(#"(?<!\w)("# + operand + ")" + operation + #"((?!\d)"# + integer + #")\b"#) {
                $0[1] + " " + $0[2] + " " + value($0[3])
            }
            text = text.changing(#"(?<!\w)("# + operand + ")" + operation + "(?=" + operand + #"(?!\w))"#) { m in
                let operation = ["equals": "=", "equal": "=", "plus": "+", "minus": "-",
                                 "times": latex ? #"\times"# : "×", "divided by": latex ? #"\div"# : "÷"]
                return m[1] + " " + (operation[m[2].lowercased()] ?? m[2]) + " "
            }
        }
        if text.hasCleanupMatch(#"\b(?:kilograms?|degrees?|met(?:er|re)s?|moles?|pascals?|kilopascals?)\b"#) {
            text = text
                .changing(#"\bkilograms? per cubic met(?:er|re)s?\b"#) { _ in latex ? #"\mathrm{kg/m^{3}}"# : "kg/m³" }
                .changing(#"\bmet(?:er|re)s? per second( squared)?\b"#) {
                    let exponent = $0[1].isEmpty ? "" : latex ? "^{2}" : "²"
                    return latex ? #"\mathrm{m/s"# + exponent + "}" : "m/s" + exponent
                }
                .changing(#"\bmoles? per lit(?:er|re)s?\b"#) { _ in latex ? #"\mathrm{mol/L}"# : "mol/L" }
                .changing(#"\bdegrees? (celsius|fahrenheit)\b"#) {
                    let scale = $0[1].lowercased() == "celsius" ? "C" : "F"
                    return latex ? #"^{\circ}\mathrm{"# + scale + "}" : "°" + scale
                }
                .changing(#"(\d) (kilograms?|kilopascals?|pascals?)\b"#) {
                    let key = $0[2].lowercased()
                    let unit = key.hasPrefix("kilog") ? "kg" : key.hasPrefix("kilop") ? "kPa" : "Pa"
                    return $0[1] + (latex ? #"\,\mathrm{"# + unit + "}" : " " + unit)
                }
        }
        return text
    }

    private static let greekPattern = "(" + greek.keys.sorted().joined(separator: "|") + ")"
    private static let operand = #"(?:[b-zα-ω]|Δ[a-z]|\\[a-z]+|-?\d+(?:\.\d+)?)(?:[⁻⁰¹²³⁴⁵⁶⁷⁸⁹]+|\^\{-?\d+\})?"#

    private static let codeTokens = [
        "double equals": " == ", "equals": " = ", "not equal to": " != ",
        "plus": " + ", "minus": " - ", "times": " * ", "divided by": " / ",
        "open parenthesis": "(", "close parenthesis": ")", "open paren": "(", "close paren": ")",
        "open bracket": "[", "close bracket": "]", "underscore": "_", "dot": ".",
        "comma": ", ", "semicolon": ";", "colon": ": "
    ]
    private static let codePattern = #"\b("# + codeTokens.keys.sorted { $0.count > $1.count }.joined(separator: "|") + #")\b"#

    private static func formatCode(_ input: String, commands: Bool) -> String {
        let body = input.last == "." ? String(input.dropLast()) : input
        return body.changing(#"\b("# + integer + #")\b"#) { value($0[1]) }
            .changing(codePattern) {
                let word = $0[1].lowercased()
                if !commands && ["comma", "colon", "semicolon"].contains(word) { return $0[0] }
                return codeTokens[word] ?? $0[0]
            }
            .changing(#" {2,}"#) { _ in " " }
            .changing(#" ?([._\[\]()]) ?"#) { $0[1] }
            .changing(#" +([,;:])"#) { $0[1] }
    }

    static func isStandaloneExpression(_ text: String) -> Bool {
        text.hasCleanupMatch("^" + operand + #"(?: (?:[=+×÷-]|\\times|\\div) "# + operand + ")+$") ||
            text.hasCleanupMatch(#"^(?:[α-ω]|Δ[a-z]|∂[a-z]/∂[a-z]|(?:[a-zα-ω]|\d+)[⁻⁰¹²³⁴⁵⁶⁷⁸⁹]+|(?:-?\d+(?:\.\d+)? ?)?(?:kg(?:/m³)?|m/s²?|mol/L|k?Pa|°[CF]|%)|-?\d+(?:\.\d+)?)$"#) ||
            text.hasCleanupMatch(#"^(?:\\(?:[a-z]+)|[a-z\d]+\^\{-?\d+\}|\\Delta [a-z]|\\frac\{\\partial [a-z]\}\{\\partial [a-z]\}|(?:-?\d+(?:\.\d+)?(?: |\\,)?)?(?:\^\{\\circ\})?\\mathrm\{[^ ]+\})$"#)
    }
}
