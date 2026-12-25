import AppKit
import ApplicationServices
import Carbon

public enum InsertionError: LocalizedError {
    case permissions, unsafe, focus, noField, webField, paste, clipboard, empty, noRecentInsertion, lineBreak, ambiguousEdit, undoUnavailable

    public var errorDescription: String? {
        switch self {
        case .permissions: return "Allow Accessibility in System Settings, then try again."
        case .unsafe: return "Dictation is blocked during Secure Input or in a protected field."
        case .focus: return "The active window or field changed. Use Reinsert in the intended field."
        case .noField: return "Click in a text field and try again."
        case .webField: return "The browser hasn’t identified the text box. Click inside it and use Reinsert."
        case .paste: return "Couldn’t confirm insertion. Check the field before using Reinsert."
        case .clipboard: return "Can’t preserve the clipboard. Copy plain text and use Reinsert."
        case .empty: return "No text to insert."
        case .noRecentInsertion: return "Can’t verify the previous dictation in this editor. Nothing was deleted."
        case .lineBreak: return "Line breaks are disabled in terminals."
        case .ambiguousEdit: return "No unique match in the last dictation or selection. No changes made."
        case .undoUnavailable: return "The replaced text was unavailable. Use the editor’s Undo command."
        }
    }
}

extension AXUIElement {
    fileprivate func element(_ key: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    /// Batch IPC, ignoring individual unsupported attributes (returned as AX errors).
    fileprivate func attributes(_ keys: [String]) -> [String: AnyObject] {
        var results: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, [], &results) == .success,
              let results else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(keys, results as [AnyObject]))
    }

    func text(in range: NSRange) -> String? {
        var bounds = CFRange(location: range.location, length: range.length)
        var value: CFTypeRef?
        guard let param = AXValueCreate(.cfRange, &bounds),
              AXUIElementCopyParameterizedAttributeValue(self, kAXStringForRangeParameterizedAttribute as CFString,
                                                        param, &value) == .success,
              let text = value as? String, text.utf16.count == range.length else { return nil }
        return text
    }
}

/// Positions, never the contents of the field or of an existing selection.
struct InsertionBounds {
    let count: Int
    let selection: NSRange

    init?(count: Int, selection: NSRange) {
        guard count >= 0, count <= Int(Int32.max), selection.location >= 0, selection.location <= count,
              selection.length >= 0, selection.length <= count - selection.location else { return nil }
        self.count = count
        self.selection = selection
    }

    /// Chromium can acknowledge a range change before its renderer applies
    /// it. Only the untouched original caret can justify another observation.
    /// A different range or a changed document must stop the edit immediately.
    func checkSelection(_ requested: NSRange, current: InsertionBounds?) throws -> Bool {
        guard let current, current.count == count else { throw InsertionError.noRecentInsertion }
        if current.selection == requested { return true }
        guard selection == current.selection else { throw InsertionError.noRecentInsertion }
        return false
    }

    func withoutEmptyPlaceholder(electron: Bool, character: () -> String?) -> Self {
        guard electron, count == 1, selection == NSRange(location: 0, length: 0), character() == "\n",
              let empty = Self(count: 0, selection: selection) else { return self }
        return empty
    }

    init?(_ element: AXUIElement) {
        let values = element.attributes([kAXSelectedTextRangeAttribute, kAXNumberOfCharactersAttribute])
        var range = CFRange()
        guard let count = values[kAXNumberOfCharactersAttribute] as? Int,
              let raw = values[kAXSelectedTextRangeAttribute], CFGetTypeID(raw) == AXValueGetTypeID(),
              AXValueGetValue(raw as! AXValue, .cfRange, &range) else { return nil }
        self.init(count: count, selection: NSRange(location: range.location, length: range.length))
    }
}

@MainActor
public final class Insertion {
    /// Pin the most precise destination the application exposes. A browser
    /// can start with only a page, then reveal its editor during a take.
    @MainActor public final class Target {
        let pid: pid_t
        public let bundle: String
        let app: AXUIElement
        let window: AXUIElement?
        fileprivate let electron: Bool
        private let windowID: CGWindowID?
        private(set) var field: AXUIElement
        private var editor: InsertionPolicy.Editor
        private var browser: WebFocus.Pin<AXUIElement>?
        private let detectSites: Bool
        public var terminal: Bool { editor.terminal }
        public var singleLine: Bool { editor.singleLine }
        public var intent: FieldKind { editor.intent }
        public var learningField: FieldKind? { editor.learningField }
        public var supportsObservation: Bool { learningField != nil }
        var isText: Bool { editor.isText }
        var preferPaste: Bool { editor.preferPaste }
        fileprivate var canDeliver: Bool { !editor.copyOnly }
        fileprivate var waitingForWebField: Bool { browser != nil && editor.windowOnly }
        var spacingAllowed: Bool { editor.spacingAllowed }
        public var emailContext: Bool { editor.email }
        private var pinnedSelection: InsertionBounds?
        fileprivate var contextualBounds: InsertionBounds?
        fileprivate private(set) var lostFocus = false
        private var observer: NSObjectProtocol?

        fileprivate init(_ application: NSRunningApplication, app: AXUIElement, window: AXUIElement?,
                         field: AXUIElement?, editor: InsertionPolicy.Editor, electron: Bool,
                         browser: WebFocus.Pin<AXUIElement>? = nil, detectSites: Bool = false) throws {
            let pid = application.processIdentifier
            self.pid = pid
            bundle = application.bundleIdentifier ?? ""
            self.app = app
            self.window = window
            self.electron = electron
            self.field = field ?? app
            self.editor = editor
            self.browser = browser
            self.detectSites = detectSites
            windowID = editor.windowOnly && window == nil ? Self.frontWindow(of: pid) : nil
            guard !editor.windowOnly || window != nil || windowID != nil else { throw InsertionError.noField }
            if isText, let bounds = InsertionBounds(self.field), bounds.selection.length > 0 {
                pinnedSelection = bounds
            }
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notice in
                let old = notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    if old?.processIdentifier == self?.pid { self?.lostFocus = true }
                }
            }
        }

        // No screenshots or titles. Only use a normal window number if the
        // Electron application does not expose its focused window through AX.
        private static func frontWindow(of pid: pid_t) -> CGWindowID? {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            guard let windows = list as? [[String: Any]] else { return nil }
            for info in windows where (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
                && (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 {
                if let id = info[kCGWindowNumber as String] as? NSNumber { return id.uint32Value }
            }
            return nil
        }

        deinit {
            if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        }

        /// Revisit the focused responder just before choosing the writing
        /// profile. Cold Electron renderers can first report only their window.
        public func resolveEditor() throws {
            try validate()
        }

        /// A visually empty Chromium composer can expose a single <br>
        /// after deleting the final word. Inspect only its adjacent character.
        fileprivate func positions() -> InsertionBounds? {
            guard isText, let bounds = InsertionBounds(field) else { return nil }
            return bounds.withoutEmptyPlaceholder(electron: electron || browser != nil) {
                field.text(in: NSRange(location: 0, length: 1))
            }
        }

        /// The caller resolves the opt-in policy before requesting any text.
        /// Read only the two margins of a verified, non-terminal text field.
        public func surroundingText() throws -> FieldContext? {
            guard !terminal else { return nil }
            try validate()
            guard supportsObservation else { return nil }
            guard let bounds = positions(),
                  bounds.selection.length <= FieldContext.selectionLimit else { return nil }
            try checkPosition(bounds)
            let left = min(bounds.selection.location, FieldContext.leftLimit)
            let right = min(bounds.count - bounds.selection.upperBound, FieldContext.rightLimit)
            func read(_ range: NSRange) throws -> String? {
                guard !IsSecureEventInputEnabled() else { throw InsertionError.unsafe }
                return range.length == 0 ? "" : field.text(in: range)
            }
            guard let before = try read(NSRange(location: bounds.selection.location - left, length: left)),
                  let after = try read(NSRange(location: bounds.selection.upperBound, length: right)),
                  let selection = try read(bounds.selection) else { return nil }
            try validate()
            guard let current = positions(), current.selection == bounds.selection,
                  current.count == bounds.count else { throw InsertionError.focus }
            contextualBounds = bounds
            return FieldContext(before: before, after: after, selection: selection.isEmpty ? nil : selection)
        }

        fileprivate func checkPosition(_ current: InsertionBounds?) throws {
            let current = current ?? browser?.replacementCaret
            if let original = contextualBounds ?? pinnedSelection {
                guard current?.count == original.count, current?.selection == original.selection else {
                    throw InsertionError.focus
                }
            } else if let current, current.selection.length > 0 {
                // Never overwrite text selected after recording began.
                throw InsertionError.focus
            } else if current == nil, browser != nil, isText {
                try checkWebSelection()
            }
        }

        fileprivate func checkWebSelection() throws {
            // A rich editor can expose a range without a document length.
            // Paste-only evidence can never authorize replacing a selection.
            let value = field.attributes([kAXSelectedTextRangeAttribute])[kAXSelectedTextRangeAttribute]
            var range = CFRange()
            if let value, CFGetTypeID(value) == AXValueGetTypeID(),
               AXValueGetValue(value as! AXValue, .cfRange, &range), range.length != 0 {
                throw InsertionError.focus
            }
        }

        @MainActor public func validate() throws {
            guard !IsSecureEventInputEnabled() else { throw InsertionError.unsafe }
            guard !lostFocus, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                throw InsertionError.focus
            }
            if let window {
                guard let now = app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute),
                      CFEqual(now, window) else { throw InsertionError.focus }
            } else if let windowID {
                guard Self.frontWindow(of: pid) == windowID else { throw InsertionError.focus }
            }
            if var pin = browser {
                editor = try Insertion.resolveBrowser(app: app, pid: pid, bundle: bundle, window: window,
                    pin: &pin, prior: editor, detectSites: detectSites)
                browser = pin
                field = pin.root ?? app
                if pin.pasteOnly && pin.replacementCaret == nil { try checkWebSelection() }
            } else {
                let current = app.element(kAXFocusedUIElementAttribute)
                if !editor.windowOnly {
                    guard let current, CFEqual(current, field) else { throw InsertionError.focus }
                }
                if let current {
                    AXUIElementSetMessagingTimeout(current, 0.12)
                    let (role, metadata) = try Insertion.validateField(current, bundle: bundle, fallback: editor.windowOnly)
                    if let next = try editor.resolving(bundle: bundle, metadata: metadata, role: role) {
                        // Keep the original window guard. Never assume a selection
                        // first seen after Fn-down is ours to replace.
                        field = current
                        editor = next
                    }
                }
            }
            guard !IsSecureEventInputEnabled() else { throw InsertionError.unsafe }
            guard !lostFocus, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                throw InsertionError.focus
            }
        }
    }

    private let clipboard = InsertionClipboard()
    private var learning: InsertionLearning?
    private var recent: Recent?
    private var expiry: Task<Void, Never>?
    public private(set) var lastMethod = ""

    public init() {}

    public static func prepareForEditor(_ text: String, left: Character?, right: Character?,
                                        sentenceSpacing: Bool) -> String {
        InsertionPolicy.prepare(text, terminal: false, left: left, right: right,
                                sentenceSpacing: sentenceSpacing)
    }

    /// Run only as part of handling a dictation or its bounded receipt.
    /// No desktop-wide observer and no attempt to move keyboard focus.
    private static func resolveBrowser(app: AXUIElement, pid: pid_t, bundle: String, window: AXUIElement?,
                                       pin: inout WebFocus.Pin<AXUIElement>, prior: InsertionPolicy.Editor?,
                                       detectSites: Bool) throws -> InsertionPolicy.Editor {
        let primary = app.element(kAXFocusedUIElementAttribute)
        let deadline = uptime() + 0.020
        var page: AXUIElement?
        func read(_ element: AXUIElement) throws -> WebFocus.Node<AXUIElement>? {
            let remaining = deadline - uptime()
            guard remaining > 0 else { return nil }
            AXUIElementSetMessagingTimeout(element, Float(remaining))
            defer { AXUIElementSetMessagingTimeout(element, 0.12) }
            let data = element.attributes([kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute,
                kAXPlaceholderValueAttribute, "AXDOMIdentifier", "AXDOMClassList", "AXLabel",
                "AXProtectedContent", kAXParentAttribute, kAXFocusedAttribute, "AXEditable",
                "AXEditableAncestor", "AXARIARole"])
            guard !data.isEmpty else { return nil }
            func linked(_ key: String) -> AXUIElement? {
                guard let value = data[key], CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
                return (value as! AXUIElement)
            }
            let ancestor = linked("AXEditableAncestor")
            let isHost = ancestor.map { CFEqual(element, $0) } == true
            let node = try WebFocus.Node(element, attributes: data, parent: linked(kAXParentAttribute),
                                         editableAncestor: isHost ? nil : ancestor, isEditingHost: isHost) {
                element.canSet(kAXSelectedTextAttribute)
            }
            if node.role == "AXWebArea", page == nil { page = element }
            return node
        }
        let node = try WebFocus.resolve(primary: primary, pinned: pin.root, fallback: {
            // A browser can return no application responder while the system
            // already knows its focused editor. Check ownership before reading
            // any labels. Never set a process-wide messaging timeout.
            guard let other = AXUIElementCreateSystemWide().element(kAXFocusedUIElementAttribute),
                  primary.map({ !CFEqual($0, other) }) ?? true else { return nil }
            var owner: pid_t = 0
            guard AXUIElementGetPid(other, &owner) == .success, owner == pid else { throw InsertionError.focus }
            AXUIElementSetMessagingTimeout(other, 0.02)
            if let window, let actual = other.element(kAXWindowAttribute), !CFEqual(window, actual) {
                throw InsertionError.focus
            }
            return other
        }, read: read)
        let context = webIntent(node?.handle ?? page, window: window)
        if let page, let frame = context.frame, !CFEqual(page, frame) { throw InsertionError.focus }
        return try pin.update(node, frame: context.frame ?? page, site: context.site, bundle: bundle,
                              detectSites: detectSites, prior: prior, same: { CFEqual($0, $1) },
                              bounds: { InsertionBounds($0) })
    }

    /// Inspect only the focused browsing context. Prefer the nearest frame
    /// to the enclosing site's identity. Bound each ancestor IPC as well as
    /// the entire traversal and restore the existing editor timeout.
    /// Discard paths, query strings and hosts immediately after classification.
    private static func webIntent(_ field: AXUIElement?, window: AXUIElement?) -> (frame: AXUIElement?, site: FieldKind?) {
        func classify(_ object: AnyObject?) -> FieldKind? {
            if let url = object as? URL { return FieldKind.website(url.absoluteString) }
            return FieldKind.website(object as? String)
        }
        let deadline = uptime() + 0.012
        func read(_ node: AXUIElement, _ keys: [String]) -> [String: AnyObject] {
            let remaining = deadline - uptime()
            guard remaining > 0 else { return [:] }
            AXUIElementSetMessagingTimeout(node, Float(min(0.006, remaining)))
            defer { AXUIElementSetMessagingTimeout(node, 0.12) }
            return node.attributes(keys)
        }
        var next = field
        var webArea: AXUIElement?
        var frame: FieldKind?
        for _ in 0..<15 where uptime() < deadline {
            guard let node = next else { break }
            let attributes = read(node, [kAXRoleAttribute, kAXParentAttribute, kAXDocumentAttribute, kAXURLAttribute])
            if attributes[kAXRoleAttribute] as? String == "AXWebArea" {
                webArea = node
                frame = classify(attributes[kAXDocumentAttribute]) ?? classify(attributes[kAXURLAttribute])
                if frame == .protected { return (webArea, frame) }
                break
            }
            guard let parent = attributes[kAXParentAttribute], CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            let ancestor = parent as! AXUIElement
            if let window, CFEqual(ancestor, window) { break }
            next = ancestor
        }
        let outer = window.flatMap { classify(read($0, [kAXDocumentAttribute])[kAXDocumentAttribute]) }
        return (webArea, FieldKind.focusedSite(frame: frame, window: outer))
    }

    public func capture(detectSites: Bool = true) throws -> Target {
        stopLearning()
        guard AXIsProcessTrusted() else { throw InsertionError.permissions }
        guard !IsSecureEventInputEnabled() else { throw InsertionError.unsafe }
        guard let running = NSWorkspace.shared.frontmostApplication else { throw InsertionError.noField }
        let bundle = running.bundleIdentifier ?? ""
        guard !InsertionPolicy.isSensitive(bundle: bundle, metadata: []) else { throw InsertionError.unsafe }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.12)
        if FieldKind.browser(bundle) {
            // Reading the application role initializes Chromium's accessibility
            // tree on demand. Leave the browser's global settings untouched.
            _ = app.attributes([kAXRoleAttribute])
            let window = app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute)
            var pin = WebFocus.Pin<AXUIElement>()
            let editor = try Self.resolveBrowser(app: app, pid: running.processIdentifier, bundle: bundle,
                window: window, pin: &pin, prior: nil, detectSites: detectSites)
            guard !IsSecureEventInputEnabled() else { throw InsertionError.unsafe }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == running.processIdentifier else {
                throw InsertionError.focus
            }
            return try Target(running, app: app, window: window, field: pin.root, editor: editor,
                              electron: false, browser: pin, detectSites: detectSites)
        }
        let electron = InsertionPolicy.electron(bundle: bundle)
            || running.bundleURL.map { FileManager.default.fileExists(
                atPath: $0.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
            } == true
        if electron {
            // Electron explicitly supports this attribute for assistive apps.
            _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        let focused = app.element(kAXFocusedUIElementAttribute)
        let window = app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute)
        var role = "", metadata = [String]()
        if let focused {
            AXUIElementSetMessagingTimeout(focused, 0.12)
            (role, metadata) = try Self.validateField(focused, bundle: bundle, fallback: electron, initialProbe: true)
        } else if !electron {
            throw InsertionError.noField
        }
        guard !IsSecureEventInputEnabled() else { throw InsertionError.unsafe }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == running.processIdentifier else {
            throw InsertionError.focus
        }
        let editor = InsertionPolicy.Editor(bundle: bundle, metadata: metadata, role: role, electron: electron)
        return try Target(running, app: app, window: window, field: focused, editor: editor, electron: electron)
    }

    private static func validateField(_ field: AXUIElement, bundle: String, fallback: Bool,
                                      initialProbe: Bool = false) throws -> (String, [String]) {
        guard !IsSecureEventInputEnabled() else { throw InsertionError.unsafe }
        let values = field.attributes([kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute,
                                       kAXPlaceholderValueAttribute, "AXDOMIdentifier", "AXDOMClassList", "AXLabel", "AXProtectedContent"])
        let role = values[kAXRoleAttribute] as? String ?? ""
        let metadata = values.values.compactMap { $0 as? String } + (values["AXDOMClassList"] as? [String] ?? [])
        guard values["AXProtectedContent"] as? Bool != true,
              !InsertionPolicy.isSensitive(bundle: bundle, metadata: metadata)
        else { throw InsertionError.unsafe }
        guard InsertionPolicy.accepts(role: role, electron: fallback, initialProbe: initialProbe) else {
            throw InsertionError.noField
        }
        return (role, metadata)
    }

    public func offerForManualPaste(_ text: String, target: Target) async throws {
        await clipboard.waitForPaste()
        guard !target.terminal else { throw InsertionError.noField }
        try clipboard.offer(text) {
            try Task.checkCancellation()
            try target.validate()
            guard !target.waitingForWebField else { throw InsertionError.webField }
        }
    }

    /// Both timestamps use the same monotonic clock as the hotkey. A
    /// dispatched paste is not proof that an editor accepted the text.
    public struct Delivery: Sendable {
        public let written: TimeInterval
        public let confirmed: TimeInterval?
    }

    @discardableResult
    public func insert(_ text: String, into target: Target, learn: Bool,
                       commandLiteral: Bool = false, sentenceSpacing: Bool = true,
                       formatEmail: Bool = true, selectionSnapshot: String? = nil, preserveWhitespace: Bool = false,
                       onVerified: @escaping (String) -> Void = { _ in },
                       onObservation: @escaping () -> Void = {},
                       onEdit: @escaping (String, String) -> Void) async throws -> Delivery {
        await clipboard.waitForPaste()
        try Task.checkCancellation()
        stopLearning()
        try target.validate()
        guard !target.waitingForWebField else { throw InsertionError.webField }
        guard target.canDeliver else { throw InsertionError.noField }
        let bounds = target.positions()
        try target.checkPosition(bounds)
        var left: Character?
        var right: Character?
        if let bounds {
            // Inspect just the two boundaries for spacing, never the field value.
            let range = bounds.selection
            if range.location > 0 {
                left = target.field.text(in: NSRange(location: range.location - 1, length: 1))?.last
            }
            if range.upperBound < bounds.count {
                right = target.field.text(in: NSRange(location: range.upperBound, length: 1))?.first
            }
        }
        // If Electron left its caret inside our last paragraph break,
        // it consumes that final newline when the next words arrive. Carry
        // it forward only for the exact same take, caret and responder.
        var pendingBreak = false
        if target.electron, right == "\n", let bounds, let old = recent,
           old.span.trailingBreak(by: bounds, inserted: old.inserted),
           old.target.pid == target.pid, CFEqual(old.target.field, target.field),
           (try? old.target.validate()) != nil,
           target.field.text(in: old.span.original)?.utf16.elementsEqual(old.inserted.utf16) == true {
            right = nil
            pendingBreak = true
        }
        let spacing = sentenceSpacing && target.spacingAllowed
        var input = text
        if !commandLiteral, !preserveWhitespace, let bounds, recent?.continuing == true,
           try verifiedPrevious(into: target, bounds: bounds) != nil {
            input = FieldContext.continued(text, raw: text)
        }
        var prepared = InsertionPolicy.prepare(input, terminal: target.terminal, left: left, right: right,
                                               commandLiteral: commandLiteral, sentenceSpacing: spacing && !preserveWhitespace,
                                               preserveWhitespace: preserveWhitespace,
                                               atEnd: pendingBreak || (bounds.map { $0.selection.upperBound == $0.count } ?? true),
                                               appendMailSignature: formatEmail && target.emailContext &&
                                                   bounds?.selection.length == 0)
        if target.terminal && commandLiteral && text.contains(where: \.isNewline) { throw InsertionError.lineBreak }
        guard !prepared.isEmpty else { throw InsertionError.empty }
        if pendingBreak { prepared = "\n" + prepared }
        try Task.checkCancellation()
        let beginsLine = prepared.first?.isNewline == true
        let automaticSpace = spacing && prepared.hasSuffix(" ") && !text.hasSuffix(" ")
        var recentSuffix = ""
        var replaced: InsertionBounds?
        var pasteBreak = false
        if commandLiteral || beginsLine, let bounds, let previous = try verifiedPrevious(into: target, bounds: bounds) {
            let suffix = InsertionPolicy.commandSuffix(commandLiteral ? text : prepared, previous: previous.inserted,
                                                       automaticSpace: previous.automaticSpace)
            if suffix > 0 {
                recentSuffix = String(previous.inserted.suffix(suffix))
                replaced = try await replaceVerifiedSuffix(length: suffix, with: prepared, previous: previous, bounds: bounds)
                if replaced == nil {
                    // No selection or edit has been attempted. A paste-only
                    // control can retain the old space and still start a line.
                    guard beginsLine else { throw InsertionError.noRecentInsertion }
                    pasteBreak = true
                } else if commandLiteral {
                    let combined = String(previous.inserted.dropLast(suffix)) + prepared
                    remember(target: target, before: previous.before, inserted: combined, automaticSpace: automaticSpace,
                             restore: previous.inserted, edited: previous)
                    return Delivery(written: uptime(), confirmed: nil)
                }
            }
        }
        if replaced == nil {
            if !pasteBreak, try replaceSelection(prepared, target: target, bounds: bounds, snapshot: selectionSnapshot) {
                lastMethod = "AX"
            } else {
                try clipboard.paste(prepared, pid: target.pid) {
                    try Task.checkCancellation()
                    try target.validate()
                    try confirmSelection(target, expected: bounds, snapshot: selectionSnapshot)
                }
                lastMethod = "Paste"
            }
        }
        let written = uptime()
        var confirmed: TimeInterval?
        if !commandLiteral, let before = replaced ?? bounds, prepared.utf16.count <= 16_384 {
            // Observe the owned span only. A missing receipt must never
            // cause a repeated paste, a focus change or a duplicate edit.
            do {
                confirmed = try await receipt(for: prepared, target: target, bounds: before,
                                              waitMS: lastMethod == "Paste" ? 135 : 0)
            } catch InsertionError.unsafe { throw InsertionError.unsafe }
            catch is CancellationError { throw CancellationError() }
            catch { confirmed = nil }
        }
        try Task.checkCancellation()
        // Credit only the exact text accepted by the destination. If a paste
        // settles late, the edit observer can establish the same proof below.
        let verified = confirmed != nil
        let owned = prepared
        if verified { onVerified(owned) }
        // A new paragraph with prose owns only the new insertion, so "delete
        // that" cannot erase the sentence preceding the replaced space.
        if let bounds = replaced ?? bounds {
            let restore = replaced != nil ? String(recentSuffix.prefix(bounds.selection.length)) : selectionSnapshot
            remember(target: target, before: bounds, inserted: prepared, automaticSpace: automaticSpace,
                     restore: restore, confirmed: confirmed != nil)
            if learn, target.supportsObservation, !commandLiteral, prepared.utf16.count <= 4096 {
                learning = InsertionLearning(target: target, before: bounds, inserted: owned, onObservation: {
                    if !verified { onVerified(owned) }
                    onObservation()
                }, onEdit: onEdit)
            }
        } else { forgetLast() }
        return Delivery(written: written, confirmed: confirmed)
    }

    /// Poll only while waiting for a specific in-flight edit. Validate the
    /// original field each time, and only inspect text after the responder
    /// has moved its caret and changed its length exactly as expected.
    private func receipt(for text: String, target: Target, bounds: InsertionBounds,
                         waitMS: Int) async throws -> TimeInterval? {
        let span = InsertionSpan(before: bounds, length: text.utf16.count)
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(waitMS))
        var delay = 3
        while true {
            try Task.checkCancellation()
            try target.validate()
            guard let current = target.positions() else { return nil }
            if span.confirmed(by: current) || (target.electron && span.trailingBreak(by: current, inserted: text)) {
                if text.isEmpty { return uptime() }
                guard let value = target.field.text(in: span.original), value.utf16.elementsEqual(text.utf16) else {
                    return nil
                }
                return uptime()
            }
            guard current.count == bounds.count, current.selection == bounds.selection,
                  ContinuousClock.now < deadline else { return nil }
            try await Task.sleep(for: .milliseconds(delay))
            delay = min(25, delay * 2)
        }
    }

    // Recheck after all AX and pasteboard preparation. Even equal-length
    // text may have been substituted while the selection stayed in place.
    private func confirmSelection(_ target: Target, expected: InsertionBounds?, snapshot: String?) throws {
        guard let expected else {
            if snapshot != nil { throw InsertionError.focus }
            // A delayed accessibility tree can populate during clipboard
            // preparation. Reject newly exposed selections before sending paste.
            if target.isText { try target.checkPosition(target.positions()) }
            return
        }
        guard let current = target.positions(), current.count == expected.count,
              current.selection == expected.selection else { throw InsertionError.focus }
        if let snapshot {
            guard current.selection.length > 0, snapshot.utf16.count == current.selection.length,
                  target.field.text(in: current.selection)?.utf16.elementsEqual(snapshot.utf16) == true else {
                throw InsertionError.focus
            }
        }
    }

    private func replaceSelection(_ text: String, target: Target, bounds: InsertionBounds?,
                                  snapshot: String? = nil) throws -> Bool {
        guard let bounds, !target.preferPaste, target.field.canSet(kAXSelectedTextAttribute) else { return false }
        try target.validate()
        try Task.checkCancellation()
        try confirmSelection(target, expected: bounds, snapshot: snapshot)
        switch AXUIElementSetAttributeValue(target.field, kAXSelectedTextAttribute as CFString, text as CFString) {
        case .success:
            collapseSelection(target.field, before: bounds, inserted: text)
            return true
        case .attributeUnsupported, .notImplemented, .illegalArgument:
            return false
        default:
            // A timeout is ambiguous. A blind retry here could insert twice.
            throw InsertionError.paste
        }
    }

    private func collapseSelection(_ field: AXUIElement, before: InsertionBounds, inserted: String) {
        let length = inserted.utf16.count
        // Some responders select the replacement. Collapse only that exact selection.
        if let after = InsertionBounds(field),
           after.count == before.count - before.selection.length + length,
           after.selection == NSRange(location: before.selection.location, length: length) {
            _ = field.select(NSRange(location: after.selection.upperBound, length: 0))
        }
    }

    public func stopLearning() {
        learning?.stop()
        learning = nil
    }

    public func withdrawClipboardOffer() { clipboard.withdrawOffer() }

    public func discardRecovery() {
        stopLearning()
        forgetLast()
        clipboard.withdrawOffer()
    }

    public func shutdown() {
        discardRecovery()
        clipboard.finish()
    }
}

private extension AXUIElement {
    func canSet(_ key: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, key as CFString, &settable) == .success && settable.boolValue
    }

    func select(_ selection: NSRange) -> Bool {
        var range = CFRange(location: selection.location, length: selection.length)
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(self, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }
}

extension Insertion {
    private struct Recent {
        let target: Target
        let before: InsertionBounds
        let inserted: String
        let automaticSpace: Bool
        let restore: String?
        // A spoken correction owns the same take. "Undo" reverses the
        // correction, while "scratch that" removes the whole take.
        let beforeTake: String?
        let continuing: Bool
        let confirmed: Bool
        let preceding: InsertionAnchor?
        let created = ContinuousClock.now
        var span: InsertionSpan { InsertionSpan(before: before, length: inserted.utf16.count) }
    }

    private func remember(target: Target, before: InsertionBounds, inserted: String, automaticSpace: Bool,
                          restore: String? = nil, continuing: Bool = false, edited: Recent? = nil,
                          confirmed: Bool = false) {
        // Keep at most one other verified take. No earlier chain, context
        // reads or extra AX calls on the normal insertion path.
        var preceding = edited?.preceding
        if edited == nil, let last = recent, last.confirmed, !last.target.lostFocus,
           last.target.pid == target.pid, CFEqual(last.target.field, target.field),
           last.span.confirmed(by: before) {
            preceding = InsertionAnchor(span: last.span, text: last.inserted, created: last.created)
        }
        forgetLast()
        guard inserted.utf16.count <= 16_384 else { return }
        let original = edited == nil && before.selection.length == 0 ? "" : restore
        recent = Recent(target: target, before: before, inserted: inserted, automaticSpace: automaticSpace,
                        restore: original, beforeTake: edited == nil ? original : edited?.beforeTake, continuing: continuing,
                        confirmed: confirmed, preceding: preceding)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.forgetLast()
        }
    }

    public func forgetLast() {
        expiry?.cancel()
        expiry = nil
        recent = nil
    }

    private func verifiedPrevious(into target: Target, bounds: InsertionBounds) throws -> Recent? {
        guard let old = recent, old.created.duration(to: .now) < .seconds(60),
              old.target.pid == target.pid, CFEqual(old.target.field, target.field),
              old.span.confirmed(by: bounds) else { return nil }
        do { try old.target.validate() }
        catch InsertionError.unsafe { throw InsertionError.unsafe }
        catch { return nil }
        if old.inserted.isEmpty {
            return canRestore(old, into: target, at: bounds) ? old : nil
        }
        guard let value = target.field.text(in: old.span.original),
              value.utf16.elementsEqual(old.inserted.utf16) else { return nil }
        return old
    }

    private func canRestore(_ old: Recent, into target: Target, at bounds: InsertionBounds) -> Bool {
        guard old.inserted.isEmpty, old.span.confirmed(by: bounds) else { return false }
        if bounds.count == 0 { return true }
        return old.preceding?.matches(bounds) { target.field.text(in: $0) } == true
    }

    /// Deletion requires positive verification of the complete inserted
    /// span, caret, responder and window. Never invoke the host Undo action.
    public func deleteLast(into target: Target) async throws {
        try await edit(.deleteThat, into: target)
    }

    public func edit(_ command: SpokenCommand, into target: Target,
                     selectionSnapshot: String? = nil) async throws {
        await clipboard.waitForPaste()
        try Task.checkCancellation()
        stopLearning()
        try target.validate()
        guard target.isText, !target.terminal, let bounds = target.positions() else {
            throw InsertionError.noRecentInsertion
        }
        try target.checkPosition(bounds)
        if bounds.selection.length > 0 {
            // Selection commands require the opt-in snapshot and exact
            // equality twice. Unsupported or changed selections fail closed.
            guard let snapshot = selectionSnapshot, !snapshot.isEmpty, FieldContext.safe(snapshot),
                  bounds.selection.length == snapshot.utf16.count,
                  target.field.text(in: bounds.selection)?.utf16.elementsEqual(snapshot.utf16) == true,
                  let plan = SpokenEdit.plan(command, in: snapshot, selected: true) else { throw InsertionError.ambiguousEdit }
            try await writeEdit(plan.updated, target: target, bounds: bounds, snapshot: snapshot)
            remember(target: target, before: bounds, inserted: plan.updated, automaticSpace: false, restore: snapshot)
            return
        }
        guard let old = try verifiedPrevious(into: target, bounds: bounds) else { throw InsertionError.noRecentInsertion }
        if command == .undoThat && old.restore == nil { throw InsertionError.undoUnavailable }
        guard let plan = SpokenEdit.plan(command, in: old.inserted, selected: false,
                                         undo: old.restore, automaticSpace: old.automaticSpace,
                                         beforeTake: old.beforeTake)
        else { throw InsertionError.ambiguousEdit }
        let prior: InsertionBounds
        if old.inserted.isEmpty {
            guard command == .undoThat else { throw InsertionError.noRecentInsertion }
            try await writeEdit(plan.updated, target: target, bounds: bounds, snapshot: nil, previous: old)
            prior = bounds
        } else {
            guard let selected = try await replaceVerifiedSuffix(length: old.inserted.utf16.count, with: plan.updated,
                                                            previous: old, bounds: bounds)
            else { throw InsertionError.noRecentInsertion }
            prior = selected
        }
        if command == .undoThat {
            forgetLast()
        } else {
            remember(target: target, before: prior, inserted: plan.updated,
                     automaticSpace: plan.updated.hasSuffix(" ") && (old.automaticSpace || plan.continuing),
                     restore: old.inserted, continuing: plan.continuing, edited: old)
        }
    }

    /// Chromium reports a writable AXSelectedText but can silently ignore
    /// such writes. Pick exactly one route up front. Confirm the resulting
    /// range and the text we wrote before claiming ownership of a web edit.
    private func writeEdit(_ replacement: String, target: Target, bounds: InsertionBounds,
                           snapshot: String?, previous: Recent? = nil) async throws {
        func preflight() throws {
            try Task.checkCancellation()
            try target.validate()
            try confirmSelection(target, expected: bounds, snapshot: snapshot)
            if let previous {
                guard recent?.created == previous.created else { throw InsertionError.noRecentInsertion }
                if previous.inserted.isEmpty {
                    guard canRestore(previous, into: target, at: bounds) else { throw InsertionError.noRecentInsertion }
                    return
                }
                guard let value = target.field.text(in: previous.span.original),
                      value.utf16.elementsEqual(previous.inserted.utf16) else { throw InsertionError.noRecentInsertion }
            }
        }

        if !target.preferPaste {
            guard target.field.canSet(kAXSelectedTextAttribute) else { throw InsertionError.noRecentInsertion }
            try preflight()
            guard AXUIElementSetAttributeValue(target.field, kAXSelectedTextAttribute as CFString,
                                               replacement as CFString) == .success else { throw InsertionError.paste }
            if !replacement.isEmpty { collapseSelection(target.field, before: bounds, inserted: replacement) }
            lastMethod = "AX"
            return
        }

        if replacement.isEmpty {
            // Chromium ignores both AXSelectedText="" and an empty paste.
            // This route is only for a deliberate retraction of a complete
            // verified take. No window-only, terminal or arbitrary selection.
            guard let previous, target.electron, target.isText, !target.terminal,
                  previous.span.selectedExactly(by: bounds),
                  target.field.canSet(kAXSelectedTextRangeAttribute),
                  target.field.canSet(kAXSelectedTextAttribute) else { throw InsertionError.noRecentInsertion }
            let source = CGEventSource(stateID: .privateState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: false)
            else { throw InsertionError.noRecentInsertion }
            down.flags = []
            up.flags = []
            try preflight()
            try confirmSelection(target, expected: bounds, snapshot: previous.inserted)
            guard !IsSecureEventInputEnabled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
            else { throw InsertionError.focus }
            down.postToPid(target.pid)
            up.postToPid(target.pid)
        } else {
            try clipboard.paste(replacement, pid: target.pid, validate: preflight)
        }
        guard try await receipt(for: replacement, target: target, bounds: bounds, waitMS: 190) != nil else {
            throw InsertionError.paste
        }
        lastMethod = replacement.isEmpty ? "Verified deletion" : "Paste"
    }

    /// Nil means AX reported missing selection support before changing anything.
    /// A failed or ambiguous write must never trigger an additional paste.
    private func replaceVerifiedSuffix(length: Int, with replacement: String,
                                       previous: Recent, bounds: InsertionBounds) async throws -> InsertionBounds? {
        let field = previous.target.field
        guard length > 0, length <= previous.span.original.length else {
            throw InsertionError.noRecentInsertion
        }
        guard field.canSet(kAXSelectedTextRangeAttribute),
              previous.target.preferPaste || field.canSet(kAXSelectedTextAttribute) else { return nil }
        let selection = NSRange(location: bounds.selection.location - length, length: length)
        try previous.target.validate()
        try Task.checkCancellation()
        guard let current = InsertionBounds(field), previous.span.confirmed(by: current),
              field.select(selection) else { throw InsertionError.noRecentInsertion }
        do {
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(90))
            var selected: InsertionBounds
            while true {
                try previous.target.validate()
                guard let observed = InsertionBounds(field) else { throw InsertionError.noRecentInsertion }
                if try bounds.checkSelection(selection, current: observed) { selected = observed; break }
                guard ContinuousClock.now < deadline else { throw InsertionError.noRecentInsertion }
                // Let a pending range change settle even on cancellation, so
                // the catch path can restore our own selection safely.
                await withCheckedContinuation { waiting in
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(4)) { waiting.resume() }
                }
            }
            try await writeEdit(replacement, target: previous.target, bounds: selected, snapshot: nil, previous: previous)
            return selected
        } catch {
            if (try? previous.target.validate()) != nil, let now = InsertionBounds(field),
               now.count == bounds.count, now.selection == selection,
               field.text(in: previous.span.original)?.utf16.elementsEqual(previous.inserted.utf16) == true {
                _ = field.select(bounds.selection)
            }
            throw error
        }
    }
}
