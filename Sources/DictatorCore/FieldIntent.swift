import Foundation

/// Field metadata has priority over the site, then the application. Persist
/// neither a page identifier nor the labels used to arrive at a category.
public enum FieldKind: String, Sendable, Equatable, CaseIterable {
    case unknown, subject, address, search, emailBody, conversation, request, notes, source, shell, protected

    public var title: String {
        switch self {
        case .unknown: "Default"
        case .subject: "Subject"
        case .address: "Address"
        case .search: "Search"
        case .emailBody: "Email body"
        case .conversation: "Message"
        case .request: "AI prompt"
        case .notes: "Document"
        case .source: "Code"
        case .shell: "Terminal"
        case .protected: "Private"
        }
    }

    var style: WritingStyle? {
        switch self {
        case .emailBody, .subject: .email
        case .conversation: .messaging
        case .request: .prompt
        case .notes: .document
        case .source: .code
        case .shell: .terminal
        case .address, .search: .general
        default: nil
        }
    }

    public var restrictsLayout: Bool { self == .subject || self == .address || self == .search }
    public var allowsLearning: Bool {
        ![.address, .search, .source, .shell, .protected].contains(self)
    }

    static func browser(_ bundle: String) -> Bool {
        let id = bundle.lowercased()
        return ["com.apple.safari", "com.google.chrome", "org.mozilla.firefox", "com.brave.browser",
                "company.thebrowser.browser", "com.microsoft.edgemac", "org.chromium.chromium",
                "com.vivaldi.vivaldi", "company.thebrowser.dia", "org.mozilla.nightly", "com.operasoftware.opera",
                "com.openai.atlas", "app.zen-browser.zen", "com.duckduckgo.macos.browser"]
            .contains { id == $0 || id.hasPrefix($0 + ".") || id.hasPrefix($0 + "-") }
    }

    static func website(_ location: String?) -> Self? {
        guard let location, location.utf8.count <= 8192, let url = URLComponents(string: location),
              ["http", "https"].contains(url.scheme?.lowercased()), url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return nil }
        switch host {
        case "mail.google.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com",
             "mail.proton.me", "mail.yahoo.com", "app.fastmail.com", "app.superhuman.com": return .emailBody
        case "chat.openai.com", "chatgpt.com", "www.chatgpt.com", "claude.ai", "gemini.google.com",
             "perplexity.ai", "www.perplexity.ai", "copilot.microsoft.com", "chat.mistral.ai",
             "grok.com", "aistudio.google.com", "chat.deepseek.com": return .request
        case "web.whatsapp.com", "discord.com", "app.slack.com", "web.telegram.org", "messenger.com",
             "www.messenger.com", "messages.google.com", "teams.microsoft.com", "teams.live.com": return .conversation
        case "docs.google.com", "keep.google.com", "notion.so", "www.notion.so", "word.cloud.microsoft",
             "onedrive.live.com", "www.overleaf.com", "paper.dropbox.com": return .notes
        case "accounts.google.com", "login.live.com", "login.microsoftonline.com", "vault.bitwarden.com",
             "my.1password.com", "account.apple.com", "id.apple.com": return .protected
        default: return nil
        }
    }

    static func focusedSite(frame: Self?, window: Self?) -> Self? {
        if frame == .protected || window == .protected { return .protected }
        return frame ?? window
    }

    static func detect(bundle: String, metadata: [String], site: Self? = nil) -> Self {
        if site == .protected || InsertionPolicy.isSensitive(bundle: bundle, metadata: metadata) { return .protected }
        if InsertionPolicy.isTerminal(bundle: bundle, metadata: metadata) { return .shell }
        let keys = metadata.prefix(32).map { String($0.prefix(200)).lowercased().filter(\.isLetter) }
        func contains(_ labels: [String]) -> Bool { keys.contains { key in labels.contains(where: key.contains) } }
        func equals(_ labels: [String]) -> Bool { keys.contains(where: labels.contains) }
        if keys.contains(where: { $0.hasPrefix("search") || $0.hasSuffix("search") && !$0.hasSuffix("research") || $0.hasPrefix("axsearch") }) ||
           contains(["searchfield", "searchbox", "omnibox", "addressbar", "urlbar", "findinpage", "findandreplace"]) { return .search }
        if equals(["to", "cc", "bcc", "email", "address", "url", "link", "username", "recipient", "fromfield"]) ||
            contains(["recipients", "emailaddress", "recipientfield", "addressfield", "phonenumber", "usernamefield"]) { return .address }
        if contains(["subjectfield", "subjectline", "messagesubject", "composesubject", "subjectbox", "mailsubject", "addasubject"]) ||
            equals(["subject", "subjectinput", "subjecttextbox", "subjecttext", "subjectlabel", "objet", "asunto", "betreff"]) { return .subject }
        if contains(["monacoeditor", "codemirror", "codeeditor", "sourceeditor", "sourcecode"]) { return .source }
        if contains(["mailcompose", "composebody", "emailbody", "messagebody", "outlookcompose", "composeemail", "writeanemail", "mailbody"]) { return .emailBody }
        if contains(["chatgpt", "prompttextarea", "askcodex", "messageclaude", "askclaude", "askgemini",
                     "askanything", "askcopilot", "aiprompt", "askchat", "chatinputprompt", "askperplexity",
                     "askafollowup", "describeyourtask", "givecodexatask"]) { return .request }
        if contains(["imessage", "directmessage", "textmessage", "replyinthread", "sendachat", "discordmessage", "slackmessage"]) { return .conversation }
        if contains(["noteeditor", "notebody", "documentbody", "documenteditor", "writenotes"]) { return .notes }
        if let site { return site }
        if InsertionPolicy.isMail(bundle: bundle, metadata: metadata) { return .emailBody }
        if WritingStyle.detect(bundle: bundle, email: false, terminal: false) != .prompt,
           equals(["sendamessage", "typeamessage", "writeamessage", "chatinput"]) { return .conversation }
        return .unknown
    }
}

