import AppKit
import ApplicationServices

/// Keep the UTF-16 lengths of both untouched sides, never the text on those sides.
struct InsertionSpan {
    let original: NSRange
    let suffix: Int

    init(before: InsertionBounds, length: Int) {
        original = NSRange(location: before.selection.location, length: length)
        suffix = before.count - before.selection.upperBound
    }

    func confirmed(by bounds: InsertionBounds) -> Bool {
        bounds.count == original.upperBound + suffix &&
            bounds.selection == NSRange(location: original.upperBound, length: 0)
    }

    /// Chromium contenteditable sometimes counts a trailing <br> in its
    /// text but holds the caret immediately before that placeholder. Never
    /// accept this looser match as permission to delete.
    func trailingBreak(by bounds: InsertionBounds, inserted: String) -> Bool {
        suffix == 0 && inserted.hasSuffix("\n") && original.length > 0 &&
            bounds.count == original.upperBound && bounds.selection.length == 0 &&
            bounds.selection.location == original.upperBound - 1
    }

    /// A keyboard deletion is permissible only when the entire selection
    /// is the known, nonempty insertion. Partial and shifted spans are unsafe.
    func selectedExactly(by bounds: InsertionBounds) -> Bool {
        original.length > 0 && bounds.count == original.upperBound + suffix && bounds.selection == original
    }

    func editedRange(_ bounds: InsertionBounds) -> NSRange? {
        let end = bounds.count - suffix
        let selection = bounds.selection
        guard end > original.location, abs(end - original.upperBound) <= 64,
              selection.location >= original.location, selection.upperBound <= end,
              selection.length <= 64 else { return nil }
        // An insertion at the trailing edge is ordinary ongoing typing. Err on
        // the side of missing a correction to a sentence's very last word.
        if end > original.upperBound && selection.location == end { return nil }
        return NSRange(location: original.location, length: end - original.location)
    }
}

/// Proof that the caret is still at the end of our own previous take
/// after scratching a later take. This never retains an arbitrary prefix.
struct InsertionAnchor {
    let span: InsertionSpan
    let text: String
    let created: ContinuousClock.Instant

    func matches(_ current: InsertionBounds, now: ContinuousClock.Instant = .now,
                 read: (NSRange) -> String?) -> Bool {
        guard created.duration(to: now) < .seconds(60), !text.isEmpty,
              text.utf16.count == span.original.length, span.confirmed(by: current),
              let actual = read(span.original) else { return false }
        return actual.utf16.elementsEqual(text.utf16)
    }
}

/// One short-lived observation on one AX element, never a global typing monitor.
/// No AXValue fallback for clients that don't expose precise ranges.
@MainActor
final class InsertionLearning {
    private var target: Insertion.Target?
    private let span: InsertionSpan
    private var inserted: String
    private var onEdit: ((String, String) -> Void)?
    private var observer: AXObserver?
    private var deadline: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var insideInsertion = false

    init(target: Insertion.Target, before: InsertionBounds, inserted: String,
         onObservation: @escaping () -> Void = {}, onEdit: @escaping (String, String) -> Void) {
        self.target = target
        self.span = InsertionSpan(before: before, length: inserted.utf16.count)
        self.inserted = inserted
        self.onEdit = onEdit
        deadline = Task { [weak self] in
            // Allow a dispatched paste to settle before confirming the exact range.
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard self?.begin() == true else { self?.stop(); return }
            onObservation()
            self?.expireSoon()
        }
    }

    // Release the receipt callback (including its transient recognition
    // snapshot) as soon as it returns, well before the edit window expires.
    private func expireSoon() {
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
            self?.stop()
        }
    }

    private func begin() -> Bool {
        guard let target, (try? target.validate()) != nil, target.supportsObservation,
              let current = InsertionBounds(target.field), span.confirmed(by: current),
              let received = target.field.text(in: span.original),
              received.utf16.elementsEqual(inserted.utf16) else { return false }
        var result: AXObserver?
        let status = AXObserverCreate(target.pid, { _, field, event, context in
            guard let context else { return }
            let owner = Unmanaged<InsertionLearning>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                owner.changed(field, valueChanged: event as String == kAXValueChangedNotification)
            }
        }, &result)
        guard status == .success, let result else { return false }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXSelectedTextChangedNotification, kAXValueChangedNotification] {
            guard AXObserverAddNotification(result, target.field, name as CFString, context) == .success
            else { return false }
        }
        observer = result
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(result), .commonModes)
        return true
    }

    private func changed(_ field: AXUIElement, valueChanged: Bool) {
        guard let target, CFEqual(target.field, field), (try? target.validate()) != nil, target.supportsObservation,
              let bounds = InsertionBounds(field), span.editedRange(bounds) != nil else {
            stop()
            return
        }
        if !valueChanged {
            // Require an explicit move back into our text before any edit.
            if bounds.selection.location < span.original.upperBound { insideInsertion = true }
            return
        }
        guard insideInsertion else { stop(); return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
            self?.readEdit()
        }
    }

    private func readEdit() {
        defer { stop() }
        guard let target, (try? target.validate()) != nil, target.supportsObservation,
              let bounds = InsertionBounds(target.field), bounds.selection.length == 0,
              let range = span.editedRange(bounds), let edited = target.field.text(in: range),
              !edited.isEmpty, inserted != edited else { return }
        onEdit?(inserted.trimmingCharacters(in: .whitespacesAndNewlines),
                edited.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func stop() {
        deadline?.cancel()
        debounce?.cancel()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            self.observer = nil
        }
        target = nil
        inserted = ""
        onEdit = nil
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }
}
