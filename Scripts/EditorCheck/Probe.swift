import AppKit
import AVFoundation
import DictatorCore

/// Developer-only test host. Only its own fresh Electron child can request
/// an edit. No real profile, history, microphone, hotkeys or selected apps.
@main struct EditorCheck {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        guard AXIsProcessTrusted() else {
            print("The test host has no Accessibility access. Test skipped.")
            exit(2)
        }
        Task {
            do { try await run() }
            catch { print("Test unavailable: \(error.localizedDescription)"); exit(1) }
            application.terminate(nil)
        }
        application.run()
    }

    @MainActor private static func run() async throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let directory = root.appendingPathComponent(".bench/electron-test")
        let engine = SpeechEngine(executable: root.appendingPathComponent(".build/release/DictatorASR"))
        let insertion = Insertion()
        defer { engine.shutdown(); insertion.shutdown() }
        _ = try await engine.prepare(.int8, .ane)
        Cleanup.prewarm()
        let file = try AVAudioFile(forReading: root.appendingPathComponent(".bench/fixtures/short.wav"))
        guard (1...160_000).contains(file.length), file.processingFormat.sampleRate == 16000,
              file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw AppError("Missing the public benchmark fixture.") }
        try file.read(into: buffer)
        let pcm = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let child = Process(), input = Pipe(), output = Pipe()
        let app = directory.appendingPathComponent("runtime/Electron.app", isDirectory: true)
        let profile = directory.appendingPathComponent("profile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        child.executableURL = app.appendingPathComponent("Contents/MacOS/Electron")
        child.arguments = ["--user-data-dir=\(profile.path)", "--disable-background-networking", "--disable-component-update",
                           root.appendingPathComponent("Scripts/EditorCheck/main.js").path]
        child.standardOutput = output
        child.standardInput = input
        try child.run()
        defer {
            try? input.fileHandleForWriting.close()
            if !child.isRunning { try? FileManager.default.removeItem(at: profile) }
        }

        func report(_ result: String) {
            print(result)
            try? input.fileHandleForWriting.write(contentsOf: Data((result + "\n").utf8))
        }
        func requireTestWindow() throws {
            guard child.isRunning, let focused = NSWorkspace.shared.frontmostApplication,
                  focused.processIdentifier == child.processIdentifier, focused.bundleIdentifier == "com.github.Electron",
                  focused.bundleURL?.standardizedFileURL.path == app.standardizedFileURL.path else { throw InsertionError.focus }
        }
        let prefs = Preferences()
        let options = prefs.options(bundle: "com.openai.codex")
        for try await line in output.fileHandleForReading.bytes.lines where line.hasPrefix("dictator-check ") {
            let key = String(line.dropFirst("dictator-check ".count))
            do {
                try requireTestWindow()
                let start = uptime()
                let target = try insertion.capture()
                guard target.bundle == "com.github.Electron" else { throw InsertionError.focus }
                try requireTestWindow()
                if key == "delay" { try await Task.sleep(for: .seconds(2)) }
                try target.resolveEditor()
                let context = try target.surroundingText()
                let action: Recognition.Action
                switch key {
                case "phrase", "delay": action = .text("Check the report.")
                case "multiline": action = .text("Monday 🧪.\n\nTuesday at 3:00 PM.")
                case "comma": action = .command(.literal(","))
                case "paragraph": action = .command(.literal("\n\n"))
                case "scratch", "undo": action = .command(key == "scratch" ? .deleteThat : .undoThat)
                case "speech":
                    let session = Recording(engine: engine)
                    session.push(pcm, level: { _ in }, limit: {})
                    let result = try await engine.recognize(await session.finish(), id: session.id, settings: prefs,
                                                            email: false, options: options)
                    action = result.action
                default: continue
                }
                try requireTestWindow()
                let message: String
                var literal = false
                switch action {
                case .text(let text): message = text
                case .command(.literal(let mark)): message = mark; literal = true
                case .command(let command):
                    try await insertion.edit(command, into: target)
                    report("Edited successfully")
                    continue
                case .empty: throw AppError("Expected reference speech.")
                }
                let result = try await insertion.insert(message, into: target, learn: false, commandLiteral: literal,
                                                        selectionSnapshot: context?.selection) { _, _ in }
                let receipt = result.confirmed.map { String(format: " · Verified %.1f ms", ($0 - start) * 1000) } ?? ""
                let label = context == nil ? "Unavailable" : "Available"
                report(String(format: "%@ %.1f ms · Context %@", insertion.lastMethod, (result.written - start) * 1000, label) + receipt)
            } catch { report(error.localizedDescription) }
        }
    }
}
