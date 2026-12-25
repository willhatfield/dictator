import AppKit
import XCTest
@testable import DictatorCore

/// Replays browser focus changes using opaque integer handles. Never opens a
/// browser, requests permissions, touches the clipboard or posts input.
final class WebEditorTests: XCTestCase {
    private typealias Node = WebFocus.Node<Int>
    private typealias Pin = WebFocus.Pin<Int>
    private typealias Editor = InsertionPolicy.Editor
    private let browsers = ["com.google.Chrome", "com.apple.Safari"]
    private let chat = FieldKind.website("https://chatgpt.com/c/example")

    private func node(_ id: Int, _ role: String, parent: Int? = nil, extra: [String: Any] = [:],
                      focused: Bool? = true, writable: Bool = false) throws -> Node {
        var data = extra
        data[kAXRoleAttribute] = role
        data[kAXFocusedAttribute] = focused
        return try Node(id, attributes: data as [String: AnyObject], parent: parent) { writable }
    }

    private func composer(_ id: Int, role: String = "AXTextArea", focused: Bool? = true) throws -> Node {
        try node(id, role, parent: 90, extra: [
            "AXDOMIdentifier": "prompt-textarea", "AXDOMClassList": ["ProseMirror", "text-token-text-primary"],
            kAXPlaceholderValueAttribute: "Ask anything"
        ], focused: focused)
    }

    private func resolve(_ primary: Int?, _ nodes: [Node], pinned: Int? = nil, other: Int? = nil) throws -> Node? {
        try WebFocus.resolve(primary: primary, pinned: pinned, fallback: { other },
                             read: { id in nodes.first { $0.handle == id } })
    }

    private func update(_ pin: inout Pin, _ n: Node?, _ prior: Editor? = nil, frame: Int? = 90,
                        site: FieldKind? = .request, browser: String = "com.google.Chrome",
                        profiles: Bool = true, count: Int = 0, cursor: Int = 0, selected: Int = 0) throws -> Editor {
        try pin.update(n, frame: frame, site: site, bundle: browser, detectSites: profiles, prior: prior,
                       same: ==, bounds: { _ in InsertionBounds(count: count,
                                       selection: NSRange(location: cursor, length: selected)) })
    }

    private func fails<T>(_ error: InsertionError, _ expression: @autoclosure () throws -> T,
                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line) {
            XCTAssertEqual($0 as? InsertionError, error, file: file, line: line)
        }
    }

    func testChatGPTFromColdBrowserToNestedCaretAndChangingParagraph() throws {
        for bundle in browsers {
            var pin = Pin()
            var editor = try update(&pin, nil, frame: nil, site: nil, browser: bundle)
            XCTAssertTrue(editor.copyOnly)
            XCTAssertNil(editor.learningField)
            let page = try node(90, "AXWebArea")
            editor = try update(&pin, page, editor, site: chat, browser: bundle)
            XCTAssertTrue(editor.copyOnly)
            let root = try composer(1)
            let paragraph = try node(2, "AXParagraph", parent: 1)
            let first = try resolve(3, [root, paragraph, node(3, "AXStaticText", parent: 2)])
            editor = try update(&pin, first, editor, site: chat, browser: bundle)
            XCTAssertTrue(editor.isText)
            XCTAssertEqual(editor.intent, .request)
            XCTAssertTrue(editor.preferPaste)
            XCTAssertFalse(editor.copyOnly)
            XCTAssertEqual(pin.root, 1)
            let refreshed = try resolve(4, [root, node(4, "AXGroup", parent: 1)], pinned: 1)
            editor = try update(&pin, refreshed, editor, site: chat, browser: bundle)
            XCTAssertEqual(pin.root, 1)
            XCTAssertFalse(editor.windowOnly)
            XCTAssertEqual(editor.learningField, .request)
        }
    }

    func testSystemFocusOnlyUsedWhenApplicationCannotNameItsEditor() throws {
        let root = try composer(1)
        let page = try node(90, "AXWebArea")
        XCTAssertEqual(try resolve(nil, [root], other: 1)?.handle, 1)
        XCTAssertEqual(try resolve(90, [page, root], other: 1)?.handle, 1)
        let result = try WebFocus.resolve(primary: 1, pinned: nil, fallback: {
            XCTFail("An ordinary text box needs no secondary lookup")
            return nil
        }, read: { _ in root })
        XCTAssertEqual(result?.handle, 1)
    }

    func testPageOrMissingFocusOnlyReusesExplicitlyFocusedComposer() throws {
        let page = try node(90, "AXWebArea")
        let root = try composer(1)
        XCTAssertEqual(try resolve(90, [page, root], pinned: 1)?.handle, 1)
        XCTAssertEqual(try resolve(nil, [root], pinned: 1)?.handle, 1)
        for stale in [try composer(1, focused: false), try composer(1, focused: nil)] {
            var pin = Pin()
            let editor = try update(&pin, root)
            let current = try resolve(90, [page, stale], pinned: 1)
            fails(.focus, try update(&pin, current, editor))
            XCTAssertEqual(pin.root, 1)
        }
    }

    func testEditableGroupsArePasteOnly() throws {
        for attrs: [String: Any] in [["AXDOMIdentifier": "prompt-textarea"],
                                   ["AXDOMClassList": ["ProseMirror"]], ["AXARIARole": "textbox"],
                                   ["AXEditable": true], [kAXSubroleAttribute: "AXContentEditable"]] {
            var pin = Pin()
            let root = try node(1, "AXGroup", extra: attrs)
            let editor = try update(&pin, root)
            XCTAssertFalse(editor.isText)
            XCTAssertTrue(editor.preferPaste)
            XCTAssertNil(editor.learningField)
            XCTAssertFalse(editor.windowOnly)
            XCTAssertFalse(editor.copyOnly)
            XCTAssertEqual(pin.root, 1)
            let later = try update(&pin, composer(1), editor)
            XCTAssertNil(later.learningField)
        }
        XCTAssertEqual(try node(1, "AXGroup", writable: true).kind, .editable)
        XCTAssertEqual(try node(1, "AXGroup", focused: false, writable: true).kind, .waiting)
    }

    func testUnresolvedPageNeverReceivesBlindPasteOrLearning() throws {
        for role in ["", "AXUnknown", "AXLayoutArea", "AXSplitGroup", "AXWindow", "AXApplication",
                     "AXWebArea", "AXStaticText", "AXGroup", "AXParagraph"] {
            var pin = Pin()
            let editor = try update(&pin, node(3, role, extra: ["AXLabel": "Ask anything"]))
            XCTAssertTrue(editor.copyOnly, role)
            XCTAssertNil(pin.root, role)
            XCTAssertNil(editor.learningField, role)
        }
    }

    func testControlOrMenuCannotBeRescuedByAStaleComposer() throws {
        let old = try composer(1)
        for role in ["AXButton", "AXMenu", "AXMenuItem", "AXToolbar", "AXCheckBox", "AXLink", "AXImage", "AXRadioButton"] {
            let control = try node(2, role, parent: 1, extra: ["AXDOMIdentifier": "prompt-textarea"])
            fails(.noField, try resolve(2, [control, old], pinned: 1, other: 1))
        }
    }

    func testExplicitlyStaleButtonRequiresFreshFocusedTextBox() throws {
        let original = try composer(1)
        for role in ["AXButton", "AXLink", "AXImage"] {
            let stale = try node(2, role, focused: false)
            let field = try resolve(2, [stale, original], other: 1)
            XCTAssertEqual(field?.handle, 1)
            fails(.noField, try resolve(2, [stale, original], pinned: 1))
            fails(.noField, try resolve(2, [stale, composer(1, focused: nil)], other: 1))
            fails(.focus, try resolve(2, [stale, composer(1, focused: false)], other: 1))
            fails(.noField, try resolve(2, [node(2, role, focused: nil), original], other: 1))
        }
    }

    func testUnfocusedAlternateFieldCannotOverrideThePage() throws {
        let page = try node(90, "AXWebArea")
        let stale = try composer(1, focused: false)
        fails(.focus, try resolve(90, [page, stale], other: 1))
        fails(.focus, try resolve(nil, [stale], other: 1))
    }

    func testDenyProtectedAncestorChildAndNewSite() throws {
        let leaf = try node(4, "AXStaticText", parent: 1)
        for values: [String: Any] in [["AXProtectedContent": true], [kAXSubroleAttribute: "AXSecureTextField"],
                                     ["AXDOMIdentifier": "password"], ["AXLabel": "Enter your PIN"]] {
            fails(.unsafe, try WebFocus.resolve(primary: 4, pinned: nil, fallback: { nil }, read: { id in
                if id == 4 { return leaf }
                return try self.node(1, "AXTextField", extra: values)
            }))
            fails(.unsafe, try node(4, "AXStaticText", parent: 1, extra: values))
        }
        var pin = Pin()
        let first = try update(&pin, composer(1), profiles: false)
        fails(.unsafe, try update(&pin, composer(1), first, site: .protected, profiles: false))
        fails(.unsafe, try update(&pin, nil, first, frame: nil, site: .protected))
    }

    func testDifferentTabFieldOrSiteStillCancels() throws {
        var pin = Pin()
        let first = try update(&pin, composer(1))
        fails(.focus, try update(&pin, composer(1), first, frame: 91))
        fails(.focus, try update(&pin, composer(2), first, frame: 91))
        fails(.focus, try update(&pin, node(2, "AXTextArea"), first))
        fails(.focus, try update(&pin, composer(1), first, site: .emailBody))
        fails(.focus, try update(&pin, nil, first))
        XCTAssertEqual(pin.root, 1)
        XCTAssertEqual(pin.frame, 90)
        XCTAssertEqual(pin.site, .request)
    }

    func testPromptRebuiltOnlyWithSameFrameIDAndCollapsedCaret() throws {
        for bundle in browsers {
            var pin = Pin()
            let first = try update(&pin, composer(1), browser: bundle, count: 7, cursor: 2)
            fails(.focus, try update(&pin, composer(2), first, frame: nil, browser: bundle, count: 7, cursor: 2))
            fails(.focus, try update(&pin, composer(2), first, site: nil, browser: bundle, count: 7, cursor: 2))
            fails(.focus, try update(&pin, composer(2), first, browser: bundle, count: 7, cursor: 3))
            fails(.focus, try update(&pin, composer(2), first, browser: bundle, count: 8, cursor: 2))
            fails(.focus, try update(&pin, composer(2), first, browser: bundle, count: 7, cursor: 2, selected: 1))
            fails(.focus, try update(&pin, composer(2, focused: false), first, browser: bundle, count: 7, cursor: 2))
            let next = try update(&pin, composer(2), first, browser: bundle, count: 7, cursor: 2)
            XCTAssertTrue(next.preferPaste)
            XCTAssertFalse(next.copyOnly)
            XCTAssertNil(next.learningField)
            XCTAssertFalse(next.isText)
            XCTAssertEqual(pin.root, 2)
            XCTAssertEqual(pin.replacementCaret?.selection, NSRange(location: 2, length: 0))
            _ = try update(&pin, composer(2), next, browser: bundle, count: 7, cursor: 2)
            fails(.focus, try update(&pin, composer(2), next, browser: bundle, count: 7, cursor: 1))
            fails(.focus, try update(&pin, composer(2), next, browser: bundle, count: 7, cursor: 2, selected: 1))
            fails(.focus, try update(&pin, composer(2), next, browser: bundle, count: 8, cursor: 2))
            fails(.focus, try update(&pin, composer(3), next, browser: bundle, count: 7, cursor: 2))
        }
    }

    func testNeverTransferSelectionOrUseLookalikeClassAsIdentity() throws {
        var pin = Pin()
        let selected = try update(&pin, composer(1), count: 5, cursor: 3, selected: 2)
        fails(.focus, try update(&pin, composer(2), selected, count: 5, cursor: 3, selected: 2))
        var other = Pin()
        let first = try update(&other, composer(1))
        for label in ["prompt-textarea-copy", "ProseMirror", "Ask anything", "prompt_textarea"] {
            let next = try node(2, "AXTextArea", extra: ["AXDOMIdentifier": label])
            fails(.focus, try update(&other, next, first))
        }
    }

    func testColdPageCannotTurnIntoToolbarOrSearchBox() throws {
        for attrs in [["AXIdentifier": "omnibox"], ["AXSubrole": "AXSearchField"], ["AXLabel": "Search chats"]] {
            var pin = Pin()
            let first = try update(&pin, nil, frame: nil, site: nil)
            fails(.focus, try update(&pin, node(2, "AXTextField", extra: attrs), first))
            XCTAssertNil(pin.root)
        }
    }

    func testRepurposedFieldDoesNotBypassPrivacyRestrictions() throws {
        for label in ["searchField", "monaco-editor", "XTerm", "recipientField"] {
            var pin = Pin()
            let first = try update(&pin, composer(1))
            let next = try node(1, "AXTextArea", extra: ["AXIdentifier": label])
            fails(.focus, try update(&pin, next, first))
            XCTAssertEqual(pin.root, 1)
        }
    }

    func testCyclesAreBoundedAndNoPageDescendantsAreSearched() throws {
        var reads = 0
        let cyclic = try node(1, "AXGroup", parent: 1)
        let result = try WebFocus.resolve(primary: 1, pinned: nil, fallback: { nil }, read: { _ in
            reads += 1
            return cyclic
        })
        XCTAssertEqual(result?.kind, .waiting)
        XCTAssertLessThanOrEqual(reads, 7)
        XCTAssertEqual(try resolve(90, [node(90, "AXWebArea"), composer(1)])?.handle, 90)
    }

    func testBrowserProvidedEditableAncestorSkipsDeepLayout() throws {
        let leaf = try Node(8, attributes: [kAXRoleAttribute: "AXStaticText" as NSString],
                            parent: 7, editableAncestor: 1)
        let root = try composer(1)
        var reads = [Int]()
        let current = try WebFocus.resolve(primary: 8, pinned: nil, fallback: { nil }, read: { id in
            reads.append(id)
            return id == 8 ? leaf : root
        })
        XCTAssertEqual(current?.handle, 1)
        XCTAssertEqual(reads, [8, 1])
        fails(.unsafe, try WebFocus.resolve(primary: 8, pinned: nil, fallback: { nil }, read: { id in
            if id == 8 { return leaf }
            return try self.node(id, "AXTextField", extra: ["AXProtectedContent": true])
        }))
        let host = try Node(1, attributes: [kAXRoleAttribute: "AXGroup" as NSString],
                            parent: nil, isEditingHost: true)
        XCTAssertEqual(host.kind, .editable)
    }

    func testProvisionalGroupCanUseIndependentSystemFocus() throws {
        let group = try node(1, "AXGroup")
        XCTAssertEqual(try resolve(1, [group, composer(2)], other: 2)?.handle, 2)
        let button = try node(3, "AXButton")
        fails(.noField, try resolve(1, [group, button], other: 3))
    }

    func testSameComposerCanSwitchToAnExplicitRichHostWithoutObservation() throws {
        var pin = Pin()
        let original = try update(&pin, composer(1))
        let changed = try update(&pin, composer(1, role: "AXGroup"), original)
        XCTAssertFalse(changed.copyOnly)
        XCTAssertFalse(changed.isText)
        XCTAssertNil(changed.learningField)
        XCTAssertEqual(changed.intent, .request)
        XCTAssertEqual(pin.root, 1)
        fails(.focus, try update(&pin, node(1, "AXGroup"), changed))
    }

    func testSiteDetectionOptOutStillChecksFocusAndProtection() throws {
        var pin = Pin()
        let plain = try node(1, "AXTextArea")
        let original = try update(&pin, plain, profiles: false)
        XCTAssertEqual(original.intent, .unknown)
        XCTAssertNil(original.site)
        fails(.focus, try update(&pin, plain, original, frame: 4, profiles: false))
        fails(.unsafe, try update(&pin, plain, original, site: .protected, profiles: false))
    }

    func testAllKnownBrowsersPreferOneTargetedPaste() {
        for bundle in browsers + ["com.openai.atlas", "com.duckduckgo.macos.browser", "app.zen-browser.zen",
                                  "com.google.Chrome.app.example", "com.microsoft.edgemac", "org.mozilla.firefox"] {
            let editor = Editor(bundle: bundle, metadata: [], role: "AXTextArea", electron: false)
            XCTAssertTrue(editor.preferPaste, bundle)
            XCTAssertFalse(editor.copyOnly, bundle)
        }
    }
}
