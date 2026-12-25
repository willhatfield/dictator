import AppKit

/// A browser may expose the caret's paragraph, its editing host, or just the
/// page while the accessibility tree starts. Never search the page for a box.
/// Only follow the focused element's own parents.
enum WebFocus {
    enum Kind { case waiting, text, editable }

    struct Node<Handle> {
        let handle: Handle
        let role: String
        let metadata: [String]
        let parent: Handle?
        let editableAncestor: Handle?
        let focused: Bool?
        let prompt: Bool
        let kind: Kind

        init(_ handle: Handle, attributes: [String: AnyObject], parent: Handle?,
             editableAncestor: Handle? = nil, isEditingHost: Bool = false,
             writableSelection: () -> Bool = { false }) throws {
            self.handle = handle
            self.parent = parent
            self.editableAncestor = editableAncestor
            role = attributes[kAXRoleAttribute] as? String ?? ""
            focused = attributes[kAXFocusedAttribute] as? Bool
            let classes = attributes["AXDOMClassList"] as? [String] ?? []
            metadata = [kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute,
                        kAXPlaceholderValueAttribute, "AXDOMIdentifier", "AXDOMClassList", "AXLabel"]
                .compactMap { attributes[$0] as? String } + classes
            guard attributes["AXProtectedContent"] as? Bool != true,
                  !InsertionPolicy.isSensitive(bundle: "", metadata: metadata) else { throw InsertionError.unsafe }
            let identifier = attributes["AXDOMIdentifier"] as? String
            prompt = identifier == "prompt-textarea"
            if InsertionPolicy.textRole(role) {
                kind = .text
            } else if [kAXGroupRole, "AXText", "AXGenericContainer"].contains(role) {
                let aria = (attributes["AXARIARole"] as? String)?.lowercased()
                let subrole = attributes[kAXSubroleAttribute] as? String
                let rich = isEditingHost || prompt || classes.contains("ProseMirror") || subrole == "AXContentEditable"
                    || aria == "textbox" || aria == "searchbox" || attributes["AXEditable"] as? Bool == true
                kind = rich || (focused == true && writableSelection()) ? .editable : .waiting
            } else {
                kind = .waiting
            }
        }

        var container: Bool {
            ["", "AXUnknown", kAXApplicationRole, kAXWindowRole, "AXWebArea", kAXScrollAreaRole,
             "AXSplitGroup", "AXLayoutArea"].contains(role)
        }

        var inline: Bool {
            [kAXGroupRole, kAXStaticTextRole, "AXText", "AXGenericContainer", "AXParagraph",
             "AXHeading", "AXListItem", "AXList", "AXBlockQuote"].contains(role)
        }
    }

    /// An explicit control always wins over a stale editor. In particular,
    /// a button, link, menu or password field cannot use the pinned fallback.
    static func resolve<H>(primary: H?, pinned: H?, fallback: () throws -> H?,
                           read: (H) throws -> Node<H>?) throws -> Node<H>? {
        var staleControl = false
        func root(_ handle: H, primary: Bool) throws -> Node<H>? {
            guard let leaf = try read(handle) else { return nil }
            if leaf.kind == .text || leaf.container { return leaf }
            if primary, leaf.focused == false, [kAXButtonRole, "AXLink", kAXImageRole].contains(leaf.role) {
                // Allow a second, independent focus report to resolve an
                // explicitly unfocused control. Never rescue it from history.
                staleControl = true
                return nil
            }
            guard leaf.inline else { throw InsertionError.noField }
            // Chromium exposes the nearest text field for deeply nested
            // inline runs. Never trust the reference without checking its
            // own role, protected flag and credential labels.
            if let host = leaf.editableAncestor, let editor = try read(host), editor.kind != .waiting {
                return editor
            }
            if leaf.kind == .editable { return leaf }
            var parent = leaf.parent
            for _ in 0..<6 {
                guard let next = parent, let ancestor = try read(next) else { break }
                if ancestor.kind != .waiting { return ancestor }
                if !ancestor.inline { break }
                parent = ancestor.parent
            }
            return leaf
        }
        var candidate = try primary.flatMap { try root($0, primary: true) }
        if candidate == nil || candidate?.kind == .waiting {
            if let other = try fallback(), let node = try root(other, primary: false) {
                guard node.kind == .waiting || node.focused != false else { throw InsertionError.focus }
                if node.kind != .waiting || candidate == nil { candidate = node }
            }
        }
        if staleControl {
            guard let candidate, candidate.kind != .waiting, candidate.focused == true
            else { throw InsertionError.noField }
        }
        if let candidate, candidate.kind != .waiting { return candidate }
        if let pinned, candidate == nil || candidate?.container == true,
           let original = try read(pinned), original.focused == true, original.kind != .waiting {
            return original
        }
        return candidate
    }

    /// Keep only opaque identities and a coarse site category. Fresh
    /// descendants of a stable editor are harmless. Never follow the same
    /// looking prompt across tabs, or upgrade a page to an address bar.
    struct Pin<H> {
        private(set) var root: H?
        private(set) var frame: H?
        private(set) var site: FieldKind?
        private var prompt = false
        private var caret: InsertionBounds?
        private var waiting = false
        private(set) var pasteOnly = false
        private(set) var replacementCaret: InsertionBounds?

        enum Change { case waiting, acquired, same, replaced }

        mutating func observe(_ node: Node<H>?, frame newFrame: H?, site newSite: FieldKind?,
                              same: (H, H) -> Bool, bounds: (H) -> InsertionBounds?) throws -> Change {
            guard newSite != .protected else { throw InsertionError.unsafe }
            if let frame, let newFrame, !same(frame, newFrame) { throw InsertionError.focus }
            if let site, let newSite, site != newSite { throw InsertionError.focus }
            guard let node, node.kind != .waiting else {
                guard root == nil else { throw InsertionError.focus }
                waiting = true
                frame = frame ?? newFrame
                site = site ?? newSite
                return .waiting
            }
            let change: Change
            if let root {
                if same(root, node.handle) {
                    if let replacementCaret {
                        guard let current = bounds(node.handle),
                              current.count == replacementCaret.count,
                              current.selection == replacementCaret.selection else { throw InsertionError.focus }
                    }
                    change = .same
                } else {
                    // A remount is only equivalent for the exact ChatGPT DOM
                    // id in the very same frame, with an unchanged, collapsed
                    // caret. Do not transfer editing or observation privileges.
                    guard prompt, node.prompt, frame != nil, newFrame != nil,
                          site == .request, newSite == .request, node.focused != false,
                          !pasteOnly, let caret, caret.selection.length == 0,
                          let current = bounds(node.handle), current.count == caret.count,
                          current.selection == caret.selection else { throw InsertionError.focus }
                    replacementCaret = current
                    change = .replaced
                }
            } else {
                if waiting {
                    guard !InsertionPolicy.isAddressOrCode(metadata: node.metadata),
                          !FieldKind.detect(bundle: "", metadata: node.metadata).restrictsLayout
                    else { throw InsertionError.focus }
                }
                change = .acquired
                prompt = node.prompt
                if prompt { caret = bounds(node.handle) }
            }
            root = node.handle
            frame = frame ?? newFrame
            site = site ?? newSite
            pasteOnly = pasteOnly || node.kind == .editable || change == .replaced
            return change
        }

        /// Apply the identity and privacy checks atomically. A rejected
        /// observation must not leave a new editor pinned for a later retry.
        mutating func update(_ node: Node<H>?, frame: H?, site: FieldKind?, bundle: String,
                             detectSites: Bool, prior: InsertionPolicy.Editor?,
                             same: (H, H) -> Bool, bounds: (H) -> InsertionBounds?) throws -> InsertionPolicy.Editor {
            var next = self
            let change = try next.observe(node, frame: frame, site: site, same: same, bounds: bounds)
            let editor = InsertionPolicy.Editor(bundle: bundle, metadata: node?.metadata ?? [],
                role: node?.role ?? "", electron: false, site: detectSites ? next.site : nil,
                web: next.pasteOnly ? .editable : node?.kind ?? .waiting)
            if let prior, change == .same || change == .replaced {
                guard prior.terminal == editor.terminal,
                      !prior.intent.allowsLearning || editor.intent.allowsLearning
                else { throw InsertionError.focus }
            }
            self = next
            // Keep the profile chosen for a verified field stable if a
            // placeholder disappears when the first character arrives.
            if let prior, change == .same, prior.isText == editor.isText { return prior }
            return editor
        }
    }
}
