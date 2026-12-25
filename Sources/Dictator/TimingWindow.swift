import AppKit
import AVFoundation
import DictatorCore

/// In-app measurement uses a disposable editor. The microphone contributes a
/// timestamp only. The same prerecorded speech runs through the real decoder
/// every time, with no write to History and no changes to learned vocabulary.
@MainActor final class TimingWindow {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 166),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let editor = NSTextView(frame: NSRect(x: 18, y: 20, width: 474, height: 76))
    private let status = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "Test audio stays on this Mac. Close this window to stop.")

    init() {
        window.isReleasedWhenClosed = false
        window.title = "Dictator timing test"
        window.center()
        status.frame = NSRect(x: 18, y: 128, width: 474, height: 22)
        status.font = .systemFont(ofSize: 15, weight: .semibold)
        detail.frame = NSRect(x: 18, y: 104, width: 474, height: 20)
        detail.textColor = .secondaryLabelColor
        editor.font = .systemFont(ofSize: 14)
        editor.isRichText = false
        editor.textContainerInset = NSSize(width: 6, height: 6)
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        window.contentView?.addSubview(status)
        window.contentView?.addSubview(detail)
        window.contentView?.addSubview(editor)
    }

    func close() { window.close() }

    private var focused: Bool {
        window.isKeyWindow && window.isVisible && window.firstResponder === editor && NSApp.isActive
    }

    private func check() throws {
        try Task.checkCancellation()
        guard focused else { throw AppError("The test editor lost focus. Timing test stopped.") }
    }

    private func fixture() throws -> [Float] {
        guard let url = Bundle.main.url(forResource: "reference", withExtension: "wav") else {
            throw AppError("The packaged reference sample is missing.")
        }
        let file = try AVAudioFile(forReading: url)
        guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1,
              (1...160_000).contains(file.length),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw AppError("Invalid reference recording.") }
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    /// Only the first callback time crosses this boundary. Drop mic samples immediately.
    private func firstPacket(_ mic: Microphone, device: String) async throws -> Microphone.Startup {
        let clock = AsyncThrowingStream<Microphone.Startup, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        mic.measureStartup(deviceID: device) { timing in
            clock.continuation.yield(timing)
            clock.continuation.finish()
        } failure: { reason in clock.continuation.finish(throwing: AppError(reason)) }
        let watchdog = Task {
            for _ in 0..<120 {
                do { try await Task.sleep(for: .milliseconds(50)); try check() }
                catch { clock.continuation.finish(throwing: CancellationError()); return }
            }
            clock.continuation.finish(throwing: AppError("Microphone timed out."))
        }
        defer { watchdog.cancel() }
        for try await value in clock.stream { return value }
        throw CancellationError()
    }

    private func summary(_ values: [Double]) -> String {
        let sorted = values.sorted()
        return String(format: "%.1f ms median (%.1f–%.1f)", sorted[sorted.count / 2], sorted.first!, sorted.last!)
    }

    func measure(engine: SpeechEngine, settings: Preferences, microphone: Microphone?, insertion: Insertion?) async throws -> String {
        let pcm = try fixture()
        var packets = [Microphone.Startup]()
        var arrivals = [Double]()
        var speechTimes = [Double](), cleanupTimes = [Double]()
        var methods = Set<String>()
        var testSettings = Preferences()
        testSettings.learn = false
        let shortTrials = microphone == nil ? 3 : 5
        // Two additional stress trials use the same known words, repeated.
        // Feed the whole take immediately before release, so any unfinished
        // preview is charged to the timer instead of precomputed off the clock.
        let repetitions = Array(repeating: 1, count: shortTrials) + [2, 6]
        let rounds = repetitions.count
        microphone?.prepare(deviceID: settings.device)
        // Starting this test is an explicit user action. Activate only
        // the disposable window once, never try to recapture lost focus.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
        status.stringValue = microphone == nil ? "Testing the editor only" : "Testing microphone startup and text insertion"
        try await Task.sleep(for: .milliseconds(250))
        defer {
            microphone?.stop()
            insertion?.forgetLast()
        }
        for i in 1...rounds {
            try check()
            status.stringValue = "Trial \(i) of \(rounds) · " + (microphone == nil ? "Reference audio" : "Starting microphone")
            editor.string = ""
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            let target = try insertion.map { try testDestination($0) }
            let speech = Array(repeating: pcm, count: repetitions[i - 1]).flatMap { $0 }
            if let microphone {
                packets.append(try await firstPacket(microphone, device: settings.device))
            }
            try check()
            let session = Recording(engine: engine, sensitivity: settings.capture.sensitivity,
                                    filterNoise: settings.capture.filterNoise)
            session.push(speech, level: { _ in }, limit: {})
            status.stringValue = "Trial \(i) of \(rounds) · Recognizing reference speech"
            let release = uptime()
            if let microphone {
                await withCheckedContinuation { continuation in
                    microphone.stop { continuation.resume() }
                }
            }
            let take = await session.finish()
            let result = try await engine.recognize(take, id: session.id, settings: testSettings, email: false)
            try check()
            guard case let .text(text) = result.action, text.lowercased().contains("quilter"), editor.string.isEmpty else {
                throw AppError("The expected reference text was missing or the test field was edited.")
            }
            let expected = Insertion.prepareForEditor(text, left: nil, right: nil, sentenceSpacing: true)
            if let insertion, let target {
                let delivery = try await insertion.insert(text, into: target, learn: false) { _, _ in }
                guard let receipt = delivery.confirmed, receipt >= delivery.written else {
                    throw AppError("The test field did not confirm its text and caret.")
                }
                methods.insert(insertion.lastMethod)
            } else {
                methods.insert("Native editor")
                editor.insertText(expected, replacementRange: editor.selectedRange())
            }
            while editor.string != expected && uptime() - release < 2 {
                try await Task.sleep(for: .milliseconds(2))
                try check()
            }
            guard editor.string == expected, editor.string.hasSuffix(". ") else {
                let method = insertion?.lastMethod ?? "Native editor"
                let problem: String
                if editor.string.isEmpty { problem = "The editor stayed empty." }
                else if editor.string == expected && !expected.hasSuffix(". ") {
                    problem = "The reference transcription lacked sentence-final punctuation."
                } else if editor.string == expected.trimmingCharacters(in: .whitespaces) {
                    problem = "The editor dropped the trailing space."
                } else {
                    let first = zip(editor.string.utf16, expected.utf16).prefix(while: { $0 == $1 }).count
                    problem = "First difference at \(first). Received \(editor.string.utf16.count) of \(expected.utf16.count) UTF-16 units."
                }
                throw AppError("Trial \(i) · \(method) · " + problem)
            }
            arrivals.append((uptime() - release) * 1000)
            speechTimes.append(result.inferenceMS)
            cleanupTimes.append(result.cleanupMS)
            status.stringValue = "Trial \(i) of \(rounds) · Text verified in the editor"
            try await Task.sleep(for: .milliseconds(400))
        }
        let method = methods.sorted().joined(separator: " / ")
        var lines = ["\(rounds) trials · \(method) · Spacing verified"]
        if packets.isEmpty {
            lines.append("Microphone not authorized. Hardware test skipped.")
        } else {
            let source = Set(packets.map(\.source)).sorted().joined(separator: " / ")
            let samples = packets.compactMap(\.firstSampleMS)
            if packets.count == samples.count {
                lines.append("First sample timestamp · " + summary(samples))
            }
            lines.append("First buffer (\(source)) · " + summary(packets.map(\.firstBufferMS)))
        }
        lines.append("Recognition (4.8 s) · " + summary(Array(speechTimes.prefix(shortTrials))))
        lines.append("Cleanup (4.8 s) · " + summary(Array(cleanupTimes.prefix(shortTrials))))
        lines.append("Release to text (4.8 s) · " + summary(Array(arrivals.prefix(shortTrials))))
        lines.append(String(format: "Longer replays · 9.6 s in %.1f ms · 28.9 s in %.1f ms",
                            arrivals[shortTrials], arrivals[shortTrials + 1]))
        if let insertion {
            status.stringValue = "Checking edits in the temporary editor"
            do {
                try await verifyEditing(insertion)
                lines.append("Editing verified · Selection, undo, punctuation and guards")
            } catch is CancellationError { throw CancellationError() }
            catch { lines.append("Editing check stopped · " + error.localizedDescription) }
        } else {
            lines.append("Allow Accessibility to test system-wide editing.")
        }
        return lines.joined(separator: "\n")
    }

    private func testDestination(_ insertion: Insertion) throws -> Insertion.Target {
        try check()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else {
            throw InsertionError.focus
        }
        let target = try insertion.capture()
        try check()
        guard target.bundle == Bundle.main.bundleIdentifier else { throw InsertionError.focus }
        return target
    }

    /// Only the test window can receive writes. Check the responder before
    /// capture and again before handing a destination to the real editor path.
    private func verifyEditing(_ insertion: Insertion) async throws {
        func reset(_ text: String = "", selection: NSRange? = nil) throws {
            try check()
            insertion.forgetLast()
            editor.string = text
            editor.setSelectedRange(selection ?? NSRange(location: text.utf16.count, length: 0))
        }
        func destination() throws -> Insertion.Target { try testDestination(insertion) }
        func expect(_ value: String, _ stage: String) throws {
            try check()
            guard editor.string == value else { throw AppError("Unexpected text during \(stage).") }
        }
        func insert(_ value: String, mark: Bool = false) async throws {
            try await insertion.insert(value, into: destination(), learn: false, commandLiteral: mark) { _, _ in }
        }
        func command(_ speech: String) async throws {
            guard let action = Cleanup.standaloneCommand(speech) else { throw AppError("Command parsing failed.") }
            try await insertion.edit(action, into: destination())
        }
        try reset()
        try await insert("Hello.")
        try await insert(",", mark: true)
        try await insert("Sam.")
        try expect("Hello, Sam. ", "punctuation")
        try await command("Undo that.")
        try expect("Hello, ", "undo")
        try reset()
        try await insert("Hello.")
        try await insert(",", mark: true)
        try await command("Undo that.")
        try expect("Hello. ", "undoing punctuation")
        try reset()
        try await insert("We start Monday. Bring water.")
        try await command("Delete the last sentence.")
        try expect("We start Monday. ", "sentence removal")
        try await command("Replace Monday with Tuesday.")
        try expect("We start Tuesday. ", "replacement")
        try await command("Continue.")
        try await insert("At noon.")
        try expect("We start Tuesday at noon. ", "continuation")
        try reset()
        try await insert("First 🧪.\n\nSecond.")
        try await command("Change the previous paragraph to Last.")
        try expect("First 🧪.\n\nLast. ", "paragraph replacement")
        try await command("Scratch that.")
        try expect("", "scratch")
        try await command("Undo that.")
        try expect("First 🧪.\n\nLast. ", "restoring deleted text")
        try reset()
        try await insert("Keep 🧪.")
        try await insert("Meet Monday.")
        try await command("Replace Monday with Tuesday.")
        try await command("Scratch that.")
        try expect("Keep 🧪. ", "scratch after an earlier take")
        try await command("Undo that.")
        try expect("Keep 🧪. Meet Tuesday. ", "restoring a second take")
        try reset()
        try await insert("Keep 🧪.")
        try await insert("Remove me.")
        try await command("Scratch that.")
        editor.string = "Keep 🚀. "
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        do {
            try await command("Undo that.")
            throw AppError("Unexpected restore after changing the preceding text.")
        } catch InsertionError.noRecentInsertion {}
        try expect("Keep 🚀. ", "protecting edited text on undo")
        try reset("Ship red boxes.", selection: NSRange(location: 5, length: 3))
        let target = try destination()
        guard let context = try target.surroundingText(), context.selection == "red" else {
            throw AppError("The editor didn’t expose a safe selection.")
        }
        let text = context.adjust("Blue.", raw: "Blue.")
        try await insertion.insert(text, into: target, learn: false, selectionSnapshot: context.selection) { _, _ in }
        try expect("Ship blue boxes.", "selected text")
        try await command("Undo that.")
        try expect("Ship red boxes.", "selection restoration")
        try reset("Ship red boxes.", selection: NSRange(location: 5, length: 3))
        let pending = try destination()
        guard let color = try pending.surroundingText()?.selection else {
            throw AppError("The test selection became unavailable.")
        }
        try reset("Ship tan boxes.", selection: NSRange(location: 5, length: 3))
        do {
            try await insertion.insert("blue", into: pending, learn: false, selectionSnapshot: color) { _, _ in }
            throw AppError("Unexpected replacement after a same-length edit.")
        } catch InsertionError.focus {}
        try expect("Ship tan boxes.", "updated selection protection")
        try reset()
        try await insert("Keep this.")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        do {
            try await command("Scratch that.")
            throw AppError("Unexpected edit after moving the caret.")
        } catch InsertionError.noRecentInsertion {}
        try expect("Keep this. ", "caret protection")
        let pinned = try destination()
        editor.setSelectedRange(NSRange(location: 0, length: 4))
        do {
            try await insertion.insert("Unexpected", into: pinned, learn: false) { _, _ in }
            throw AppError("Unexpected edit after selecting text.")
        } catch InsertionError.focus {}
        try expect("Keep this. ", "selection protection")
    }
}
