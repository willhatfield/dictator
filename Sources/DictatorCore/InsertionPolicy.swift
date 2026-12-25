import AppKit

enum InsertionPolicy {
    static func textRole(_ role: String) -> Bool {
        [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
    }

    /// Editor policy can mature once, from an Electron window to its actual
    /// responder. Only role information is retained, never field contents.
    struct Editor {
        let intent: FieldKind
        let site: FieldKind?
        let terminal: Bool
        let singleLine: Bool
        let isText: Bool
        let spacingAllowed: Bool
        let email: Bool
        let windowOnly: Bool
        let preferPaste: Bool
        let copyOnly: Bool
        var learningField: FieldKind? {
            isText && !terminal && !windowOnly && intent.allowsLearning ? intent : nil
        }

        init(bundle: String, metadata: [String], role: String, electron: Bool, site: FieldKind? = nil,
             web: WebFocus.Kind? = nil) {
            self.site = site
            intent = FieldKind.detect(bundle: bundle, metadata: metadata, site: site)
            terminal = InsertionPolicy.isTerminal(bundle: bundle, metadata: metadata)
            let restricted = intent.restrictsLayout || intent == .source || InsertionPolicy.isAddressOrCode(metadata: metadata)
            email = !terminal && intent == .emailBody
            singleLine = restricted || (!electron && role == kAXTextFieldRole && !email)
            isText = !terminal && InsertionPolicy.textRole(role) && web != .editable
            windowOnly = web == .waiting || (electron && !isText)
            preferPaste = electron || InsertionPolicy.webEditor(bundle: bundle)
            copyOnly = web == .waiting || (!isText && !terminal && !preferPaste &&
                [kAXWindowRole, kAXApplicationRole, kAXStaticTextRole, kAXGroupRole, kAXListRole, kAXTableRole].contains(role))
            spacingAllowed = !terminal && !restricted
        }

        func resolving(bundle: String, metadata: [String], role: String) throws -> Editor? {
            guard !InsertionPolicy.isSensitive(bundle: bundle, metadata: metadata) else { throw InsertionError.unsafe }
            guard terminal || !InsertionPolicy.isTerminal(bundle: bundle, metadata: metadata) else { throw InsertionError.focus }
            if learningField != nil {
                // Web views sometimes reuse an AX element while changing
                // its purpose. A retained element is not a privacy grant.
                let current = FieldKind.detect(bundle: bundle, metadata: metadata, site: site)
                guard current.allowsLearning, InsertionPolicy.textRole(role)
                else { throw InsertionError.focus }
            }
            guard windowOnly, !terminal else { return nil }
            let editor = Editor(bundle: bundle, metadata: metadata, role: role, electron: true, site: site)
            return editor.isText ? editor : nil
        }
    }

    // Short markers need word boundaries. Test both labels and camel-case
    // identifiers without matching words such as "shopping" or "opinion".
    private static let credentialMarkers = ["pin", "otp", "cvv", "cvc", "pwd", "2fa", "mfa", "ssn"]
    private static func hasCredentialMarker(_ label: String, compact: String) -> Bool {
        guard credentialMarkers.contains(where: compact.contains) else { return false }
        let words = label.changing(#"(?-i:(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z]))"#) { _ in " " }
        return words.hasCleanupMatch(#"(?<![\p{L}\p{N}])(?:enter|confirm|reset|old|new|current|card|user|verify)?(?:pin|otp|totp|cvv|cvc|pwd|2fa|mfa|ssn)(?:code|number|value|input|entry|digit|digits|box|textbox|textfield|field|edit)?\d*(?![\p{L}\p{N}])"#)
    }

    static func isSensitive(bundle: String, metadata: [String]) -> Bool {
        let bundle = bundle.lowercased()
        if ["1password", "bitwarden", "keychainaccess", "apple.passwords", "securityagent",
            "loginwindow", "authenticator", "keepass", "lastpass"].contains(where: bundle.contains) {
            return true
        }
        return metadata.contains { item in
            let name = item.lowercased().filter { $0.isLetter || $0.isNumber }
            return ["axsecuretextfield", "password", "passphrase", "passcode", "onetimecode",
                    "twofactor", "verificationcode", "recoverycode", "securitycode", "authcode",
                    "creditcard", "cardnumber", "apikey", "accesstoken", "secretkey",
                    "privatekey", "pincode", "otpcode", "authenticator"].contains(where: name.contains)
                || name == "token" || hasCredentialMarker(item, compact: name)
        }
    }

    static func isTerminal(bundle: String, metadata: [String]) -> Bool {
        ["com.apple.terminal", "iterm", "alacritty", "ghostty", "wezterm", "kitty", "warp-terminal",
         "hyperterm", "dev.warp"].contains(where: bundle.lowercased().contains)
            || metadata.contains { $0.localizedCaseInsensitiveContains("terminal") || $0.localizedCaseInsensitiveContains("xterm") }
    }

    static func electron(bundle: String) -> Bool {
        let id = bundle.lowercased()
        // The current ChatGPT desktop app ships with a renamed Codex Framework.
        return ["com.openai.codex", "com.openai.chat", "com.microsoft.vscode", "com.todesktop.",
                "com.cursor.", "com.tinyspeck.slackmacgap", "com.anthropic.claude", "com.electron."]
            .contains(where: id.hasPrefix)
    }

    static func accepts(role: String, electron: Bool, initialProbe: Bool = false) -> Bool {
        if [kAXMenuRole, kAXMenuItemRole, kAXToolbarRole, kAXCheckBoxRole,
            kAXRadioButtonRole, kAXSliderRole].contains(role) { return false }
        // Electron may report a stale child when its accessibility tree first
        // loads. Give it the duration of the recording to resolve the editor.
        if [kAXButtonRole, "AXLink", kAXImageRole].contains(role) {
            return electron && initialProbe
        }
        return electron || !role.isEmpty
    }

    static func webEditor(bundle: String) -> Bool {
        let id = bundle.lowercased()
        if FieldKind.browser(id) { return true }
        return ["safari", "chrome", "firefox", "microsoft", "slack", "chatgpt", "claude",
                "brave", "chromium", "arc.browser", "thebrowser"].contains(where: id.contains)
    }

    static func isMail(bundle: String, metadata: [String]) -> Bool {
        let names = metadata.map { $0.lowercased().filter(\.isLetter) }
        if names.contains(where: { ["subject", "subjectfield", "to", "cc", "bcc", "search", "emailaddress",
                                     "axsearchfield", "recipients"].contains($0) }) { return false }
        let id = bundle.lowercased()
        if ["com.apple.mail", "com.microsoft.outlook", "org.mozilla.thunderbird", "com.readdle.smartemail",
            "com.mimestream.", "com.superhuman.", "it.bloop.airmail"].contains(where: id.hasPrefix) { return true }
        return names.contains { name in
            ["gmail", "mailcompose", "composebody", "emailbody", "messagebody", "protonmail",
             "outlookcompose", "composeemail"].contains(where: name.contains)
        }
    }

    static func isAddressOrCode(metadata: [String]) -> Bool {
        metadata.contains { value in
            let key = value.lowercased().filter(\.isLetter)
            return ["url", "email", "emailaddress", "address", "recipients", "subject", "subjectfield", "to", "cc", "bcc",
                    "axsearchfield", "search"].contains(key)
                || ["monacoeditor", "codemirror", "addressbar", "omnibox", "emailaddress"].contains(where: key.contains)
        }
    }

    static let punctuation = ".,!?;:…"

    private static func standaloneAddressOrCode(_ text: String) -> Bool {
        if text.hasPrefix("`") || text.contains(" => ") || text.hasPrefix("let ") && text.contains(" = ") {
            return true
        }
        guard !text.contains(where: \.isWhitespace) else { return false }
        let core = text.dropLast(text.last.map { punctuation.contains($0) } == true ? 1 : 0)
        return core.contains("@") || core.contains("://") || core.contains("/") || core.contains(".")
            || core.contains("`") || core.contains("()")
    }

    static func prepare(_ text: String, terminal: Bool, left: Character?, right: Character?,
                        commandLiteral: Bool = false, sentenceSpacing: Bool = true, preserveWhitespace: Bool = false,
                        atEnd: Bool = true,
                        appendMailSignature: Bool = false) -> String {
        // Newlines pasted to a shell can execute commands. Never synthesize Return.
        let clean = String(text.unicodeScalars.filter {
            $0.properties.generalCategory != .control || $0 == "\n" || $0 == "\t"
        })
        if terminal {
            if commandLiteral && text.contains(where: \.isNewline) { return "" }
            return clean.split(whereSeparator: { $0.isNewline || $0 == "\t" })
                .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        }
        if preserveWhitespace { return clean }
        if commandLiteral {
            guard clean.count == 1, let symbol = clean.first, punctuation.contains(symbol) else { return clean }
            if sentenceSpacing && (right.map { $0.isNumber || $0.isLetter } ?? atEnd) { return clean + " " }
            return clean
        }
        // Edge breaks are intentional in "new paragraph please review" and
        // "please review new line". Keep them even with automatic spacing off.
        var result = clean.trimmingCharacters(in: .whitespaces)
        if appendMailSignature, atEnd, right == nil, let left, !left.isNewline, Cleanup.isEmailSignature(result) {
            result = "\n\n" + result
        }
        guard let first = result.first, let last = result.last else { return "" }
        guard sentenceSpacing, !standaloneAddressOrCode(result.trimmingCharacters(in: .newlines)) else { return result }
        if let right, punctuation.contains(right), last == "." || last == right { result.removeLast() }
        if let left, left.isLetter || left.isNumber || ".,!?:;)]}”".contains(left),
           first.isLetter || first.isNumber || "([{“".contains(first) {
            result.insert(" ", at: result.startIndex)
        }
        if let right {
            if right.isLetter || right.isNumber, last.isLetter || last.isNumber || ".,!?:;)]}”".contains(last) {
                result.append(" ")
            }
        } else if atEnd, let end = result.reversed().first(where: { !"”’\"')]}".contains($0) }),
                  punctuation.contains(end) {
            result.append(" ")
        }
        return result
    }

    /// Number of trailing UTF-16 units a command can replace, *after* verifying
    /// ownership of the complete preceding insertion, its caret and its editor.
    static func commandSuffix(_ command: String, previous: String, automaticSpace: Bool) -> Int {
        let newline = command.first?.isNewline == true
        let punctuate = command.count == 1 && command.first.map { punctuation.contains($0) } == true
        guard newline || punctuate else { return 0 }
        var remove = automaticSpace && previous.hasSuffix(" ") ? 1 : 0
        let body = previous.dropLast(remove)
        if punctuate, let last = body.last, last == command.first || (last == "." && !body.hasSuffix("..")) {
            remove += 1
        }
        return remove
    }
}
