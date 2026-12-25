import XCTest
@testable import DictatorCore

final class FieldIntentTests: XCTestCase {
    private let browser = "com.apple.Safari"

    func testPrecedenceAndMetadata() {
        // An allowlisted web area can expose different controls on one page.
        let destinations: [(String, String?, FieldKind)] = [
            ("Subject", "mail.google.com", .subject),
            ("AXSubjectField", "outlook.office.com", .subject),
            ("subjectbox", "mail.google.com", .subject),
            ("Add a subject", "outlook.live.com", .subject),
            ("Search mail", "mail.google.com", .search),
            ("Search chats", "chatgpt.com", .search),
            ("AXSearchField", "notion.so", .search),
            ("Find in page", "chatgpt.com", .search),
            ("Recipients", "mail.google.com", .address),
            ("Cc", "mail.proton.me", .address),
            ("Email Address", "claude.ai", .address),
            ("URL", "mail.google.com", .address),
            ("Address Bar", "docs.google.com", .search),
            ("Message Body", "chatgpt.com", .emailBody),
            ("Mail Compose", nil, .emailBody),
            ("Prompt Textarea", "mail.google.com", .request),
            ("Message Claude", nil, .request),
            ("Ask Anything", nil, .request),
            ("Reply in thread", "mail.google.com", .conversation),
            ("iMessage", nil, .conversation),
            ("Type a message", "chatgpt.com", .request),
            ("Monaco Editor", "chatgpt.com", .source),
            ("CodeMirror", "docs.google.com", .source),
            ("XTerm", "claude.ai", .shell),
            ("AXSecureTextField", "mail.google.com", .protected),
            ("Enter verification code", "chatgpt.com", .protected),
            ("One Time Code", nil, .protected),
            ("AXTextArea", "discord.com", .conversation),
            ("AXTextArea", "app.slack.com", .conversation),
            ("AXTextArea", "web.whatsapp.com", .conversation),
            ("AXTextArea", "docs.google.com", .notes),
            ("Research notes", "keep.google.com", .notes),
            ("AXTextArea", "mail.google.com", .emailBody),
            ("AXTextArea", "outlook.office365.com", .emailBody),
            ("AXTextArea", "mail.proton.me", .emailBody),
            ("AXTextArea", "chatgpt.com", .request),
            ("AXTextArea", "claude.ai", .request),
            ("AXTextArea", "gemini.google.com", .request),
            ("AXTextArea", "accounts.google.com", .protected),
            ("AXTextArea", "docs.google.com.invalid", .unknown),
            ("AXTextArea", "random.invalid", .unknown),
            ("AXTextArea", nil, .unknown)
        ]
        for (label, host, expected) in destinations {
            let site = FieldKind.website(host.map { "https://\($0)/compose?foo=bar" })
            XCTAssertEqual(FieldKind.detect(bundle: browser, metadata: [label], site: site), expected, "\(label) \(host ?? "")")
        }
    }

    func testHostnameBoundaries() {
        for url in ["file:///tmp/mail.google.com", "https://example.org/?chatgpt.com", "http://user@mail.google.com",
                    "https://chatgpt.com.example.org/", "data:,mail.google.com", "https://localhost/claude.ai"] {
            XCTAssertNil(FieldKind.website(url), url)
        }
        XCTAssertEqual(FieldKind.website("https://MAIL.GOOGLE.COM:443/u/123"), .emailBody)
        XCTAssertFalse(FieldKind.browser("com.apple.safarifake"))
        XCTAssertTrue(FieldKind.browser("com.google.Chrome"))
    }

    func testMetadataOverridesApplication() {
        let field = InsertionPolicy.Editor(bundle: "com.microsoft.Outlook", metadata: ["Ask Copilot"],
                                           role: "AXTextArea", electron: true)
        XCTAssertEqual(field.intent, .request)
        XCTAssertFalse(field.email)
        XCTAssertEqual(WritingPreferences().resolve(bundle: "com.microsoft.Outlook", field: field.intent).style, .prompt)
    }

    func testActualSubjectSafety() {
        let field = InsertionPolicy.Editor(bundle: "com.apple.mail", metadata: ["AXSubjectField"],
                                           role: "AXTextField", electron: false)
        let policy = WritingPreferences().resolve(bundle: "com.apple.mail", email: field.email,
                                                  singleLine: field.singleLine, field: field.intent)
        XCTAssertTrue(field.singleLine)
        XCTAssertFalse(field.spacingAllowed)
        XCTAssertFalse(policy.sentenceSpacing)
        XCTAssertFalse(policy.autoLayout)
        XCTAssertEqual(Cleanup.apply("Budget for next year.", options: policy), "Budget for next year")
        XCTAssertEqual(Cleanup.apply("What time works for you?", options: policy), "What time works for you?")
    }

    func testExplicitAssignmentWins() {
        var preferences = WritingPreferences()
        preferences.assignments[browser.lowercased()] = WritingProfile.preset(.document).id
        for field: FieldKind in [.request,.emailBody,.conversation,.notes,.unknown] {
            XCTAssertEqual(preferences.resolve(bundle: browser, field: field).style, .document)
        }
    }

    func testFallbackModeIsPreserved() {
        var preferences = WritingPreferences()
        preferences.mode = .clean
        preferences.fallback = WritingProfile.preset(.document).id
        preferences.automaticProfiles = false
        for field: FieldKind in [.request,.emailBody,.conversation,.notes,.unknown] {
            let p = preferences.resolve(bundle: browser, field: field)
            XCTAssertEqual(p.style, .document)
            XCTAssertEqual(p.mode, .clean)
            XCTAssertFalse(p.emailContext)
        }
        preferences.automaticProfiles = true
        XCTAssertEqual(preferences.resolve(bundle: "unknown.app").style, .document)
        XCTAssertEqual(preferences.resolve(bundle: browser, field: .conversation).style, .messaging)
    }

    func testContextOffForAccountsAndSource() {
        var preferences = WritingPreferences()
        preferences.useContext = true
        for kind: FieldKind in [.address,.search,.shell,.protected,.source] {
            XCTAssertFalse(preferences.resolve(field: kind).useContext)
        }
        XCTAssertTrue(preferences.resolve(field: .notes).useContext)
    }
}

