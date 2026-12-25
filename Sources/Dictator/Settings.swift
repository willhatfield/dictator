import SwiftUI
import ServiceManagement
import DictatorCore

struct SettingsView: View {
    @ObservedObject var app: Controller

    var body: some View {
        NavigationSplitView {
            List(SectionName.allCases, selection: $app.section) { section in
                Label(section.rawValue, systemImage: section.icon).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 154, ideal: 176, max: 210)
            .safeAreaInset(edge: .bottom) {
                Label("On device", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary).padding()
            }
        } detail: {
            VStack(spacing: 0) {
                if !app.alert.isEmpty {
                    HStack {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                        Text(app.alert).font(.callout)
                        Spacer()
                        Button { app.alert = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }.padding(12).background(.orange.opacity(0.09))
                }
                switch app.section ?? .general {
                case .general: general
                case .writing: WritingSettings(app: app)
                case .profiles: ProfilesView(app: app)
                case .statistics: statistics
                case .history: HistoryView(app: app)
                case .snippets: SnippetsView(app: app)
                case .dictionary: VocabularyView(app: app, learned: false)
                case .corrections: PersonalizationView(app: app, center: app.improvements)
                case .models: models
                case .microphone: microphone
                case .shortcuts: shortcuts
                }
            }
            .formStyle(.grouped)
            .navigationTitle((app.section ?? .general).rawValue)
            .onChange(of: app.section) { _, _ in app.refresh() }
        }
        .frame(minWidth: 730, minHeight: 540)
    }

    private var general: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "waveform").font(.system(size: 27, weight: .medium))
                        .foregroundStyle(.white).frame(width: 50, height: 50)
                        .background(Color.teal.gradient, in: RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Dictator").font(.title2.bold())
                        Text(!app.micAccess || !app.access ? "Enable Microphone and Accessibility to start dictating." :
                             app.preferences.paused ? "Dictation is paused." :
                             !app.shortcutReady ? "Recording shortcuts are unavailable." : app.modelMessage)
                            .foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 5)
                permission("Microphone", active: app.micAccess, action: app.requestMic)
                permission("Accessibility", active: app.access) { app.privacy("Accessibility") }
                if app.requiresSetup {
                    Button("Recheck permissions", action: app.refreshAccess)
                        .disabled(app.testing || app.busy)
                }
                if app.micAccess && app.access && !app.shortcutReady && !app.preferences.paused {
                    HStack {
                        Text("macOS blocked the shortcut. Enable Input Monitoring, then relaunch.")
                        Button("Open Settings") { app.privacy("ListenEvent") }
                    }
                }
            }
            Section("Dictation") {
                Text(app.preferences.keys.fnEnabled ?
                     "Hold Fn and speak. Release to insert. Double-tap Fn for hands-free, then tap Fn to finish." :
                     "Hold \(app.preferences.keys.hold.title) and speak. Release to insert, or double-tap for hands-free.")
                if app.preferences.keys.fnEnabled {
                    Text("In System Settings → Keyboard, set “Press 🌐 key to” to Do Nothing. Change any Dictation shortcut that uses Fn twice. You can also hold \(app.preferences.keys.hold.title).")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Picker("Processing", selection: $app.preferences.writing.mode) {
                    ForEach(ProcessingMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Output", selection: $app.preferences.output) {
                    ForEach(OutputMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Space after sentences", isOn: enabled(\.sentenceSpacing))
                Toggle("Format email greetings and sign-offs", isOn: enabled(\.formatEmail))
                Toggle("Spoken punctuation and editing", isOn: enabled(\.spokenCommands))
                Text("Say “comma”, “new line” or “new paragraph”. Say “delete that” on its own to remove your last verified insertion within a minute.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Copy for 45 seconds if insertion is unavailable", isOn: enabled(\.copyIfUnavailable))
                Toggle("Launch at login", isOn: $app.preferences.login)
                if !app.loginMessage.isEmpty {
                    Button(app.loginMessage) { SMAppService.openSystemSettingsLoginItems() }
                }
                Toggle("Pause dictation", isOn: $app.preferences.paused)
            }
        }
    }

    private func enabled(_ path: WritableKeyPath<Preferences, Bool?>) -> Binding<Bool> {
        Binding(get: { app.preferences[keyPath: path] ?? true },
                set: { app.preferences[keyPath: path] = $0 })
    }

    private func permission(_ name: String, active: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Text(name)
            Spacer()
            if active { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else { Button("Enable \(name)", action: action).buttonStyle(.borderedProminent) }
        }
    }

    private var models: some View {
        Form {
            Section("NVIDIA Parakeet TDT 0.6B v3") {
                LabeledContent("Backend", value: "FluidAudio · Core ML")
                Picker("Encoder", selection: $app.preferences.model) {
                    ForEach(DictatorCore.Encoder.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(app.busy)
                Picker("Acceleration", selection: $app.preferences.accelerator) {
                    ForEach(Accelerator.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(app.busy)
                HStack {
                    Text(app.modelMessage).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reload") { app.reload() }.disabled(app.busy)
                }
            }
            Section("Text cleanup") {
                Text("Local formatting rules remove fillers and apply your vocabulary. Only enabled editing phrases become controls. Dictated questions stay as text.")
                Text("Choose Plain text to avoid math symbols or Programming to skip conversational edits.").foregroundStyle(.secondary)
            }
        }
    }

    private var microphone: some View {
        Form {
            RecoveryControls(app: app, recovery: app.recovery)
            Section("Audio input") {
                Picker("Microphone", selection: $app.preferences.device) {
                    Text("System default").tag("")
                    if !app.preferences.device.isEmpty && !app.devices.contains(where: { $0.id == app.preferences.device }) {
                        Text("Disconnected device").tag(app.preferences.device)
                    }
                    ForEach(app.devices) { device in Text(device.name).tag(device.id) }
                }
                .disabled(app.testing || app.busy)
                if !app.preferences.device.isEmpty {
                    Toggle("Use system input if disconnected", isOn: $app.preferences.capture.fallbackInput)
                        .disabled(app.testing || app.busy)
                    if !app.devices.contains(where: { $0.id == app.preferences.device }) {
                        Text(app.preferences.capture.fallbackInput ? "Using the system input until the preferred device returns." :
                             "Reconnect your microphone or select another device.").foregroundStyle(.orange)
                    }
                }
                Picker("Sensitivity", selection: $app.preferences.capture.sensitivity) {
                    ForEach(InputSensitivity.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(app.testing || app.busy)
                Toggle("Filter background noise", isOn: $app.preferences.capture.filterNoise)
                    .disabled(app.testing || app.busy)
                if app.preferences.capture.filterNoise {
                    Text(app.ready && !app.voiceDetector
                         ? "Using the level filter only. Run install.sh to restore local voice detection."
                         : "Balanced checks faint speech automatically. If a whisper or very short command goes missing, try Quiet speech or turn this off.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Button("Refresh devices") { app.refresh() }
                Text("For a faster start, select the built-in microphone by name. Bluetooth can take longer to connect. Dictator keeps the microphone off between recordings.").foregroundStyle(.secondary)
            }
            Section("Recording") {
                Toggle("Show a live preview", isOn: $app.preferences.capture.livePreview)
                Text("Partial text appears in the overlay while you speak. Longer recordings refresh less often to save power.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Keep in memory for two minutes", selection: $app.preferences.capture.recovery) {
                    ForEach(RecoveryMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text("Retry a recording here, or resume an interrupted one on the next press. Audio stays in memory and is cleared on sleep, pause or quit.")
                    .font(.callout).foregroundStyle(.secondary)
            }.disabled(app.busy || app.testing)
            Section("Sound and feedback") {
                Toggle("Lower output volume during recording", isOn: $app.preferences.capture.lowerVolume)
                Text("Reduces the current output to 35% of its previous level on supported devices. Changing the volume yourself overrides restoration.")
                    .font(.callout).foregroundStyle(.secondary)
                sound("Start", $app.preferences.capture.start)
                sound("Stop", $app.preferences.capture.stop)
                sound("Cancel", $app.preferences.capture.cancel)
            }.disabled(app.busy || app.testing)
            Section("Timing test") {
                Text(app.micAccess
                     ? "Starts and stops the microphone seven times, keeping only timings. A bundled recording tests recognition, spacing and delivery in a temporary editor."
                     : "Uses a bundled recording to check recognition and text arrival. Allow Microphone for hardware timings.")
                    .font(.callout).foregroundStyle(.secondary)
                Button(app.testing ? "Testing…" : "Run timing test") { app.runTimingTest() }
                    .disabled(app.testing || app.busy || !app.ready || app.preferences.paused)
                if !app.testReport.isEmpty {
                    Text(app.testReport).font(.callout.monospacedDigit()).textSelection(.enabled)
                }
            }
            Section("Recording measurements") {
                let recentSamples = Array(app.history.filter { $0.delivered }.prefix(20))
                if !recentSamples.isEmpty {
                    let samples = recentSamples.compactMap(\.firstSampleMS)
                    let confirmed = recentSamples.compactMap(\.confirmedMS)
                    if !samples.isEmpty {
                        LabeledContent("First sample · \(samples.count) measured", value: timing(samples))
                    }
                    LabeledContent("First audio buffer · last \(recentSamples.count)", value: timing(recentSamples.map(\.activationMS)))
                    LabeledContent("Release to write or paste · last \(recentSamples.count)", value: timing(recentSamples.map(\.insertionMS)))
                    if !confirmed.isEmpty {
                        LabeledContent("Release to verified text · \(confirmed.count) measured", value: timing(confirmed))
                            .help("Only shown when the editor reports the exact text and caret at the expected position.")
                    }
                }
                if let recent = app.history.first {
                    LabeledContent("First audio buffer", value: "\(Int(recent.activationMS)) ms")
                    LabeledContent("Last recording", value: String(format: "%.1f s", recent.seconds))
                } else { Text("Hold your shortcut and dictate to measure startup.") }
            }
        }
    }

    private func sound(_ label: String, _ value: Binding<FeedbackSound>) -> some View {
        Picker(label, selection: value) {
            ForEach(FeedbackSound.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private func timing(_ values: [Double]) -> String {
        let ordered = values.sorted()
        let median = (ordered[ordered.count / 2] + ordered[(ordered.count - 1) / 2]) / 2
        let p95 = ordered[Int(ceil(Double(ordered.count) * 0.95)) - 1]
        return String(format: "%.0f ms median · %.0f ms p95", median, p95)
    }

    private var shortcuts: some View {
        Form {
            Section("Push to talk") {
                Toggle("Use the Fn / Globe key", isOn: $app.preferences.keys.fnEnabled)
                shortcutPicker("Alternative", \.hold)
                shortcutPicker("Toggle hands-free", \.handsFree)
                Text("Hold to dictate or double-tap for hands-free. Tap again to finish. A brief single tap is discarded.").foregroundStyle(.secondary)
            }
            Section("Other controls") {
                shortcutPicker("Cancel", \.cancel)
                shortcutPicker("Reinsert last transcription", \.reinsert)
                shortcutPicker("Undo last insertion", \.undo)
                Button("Restore defaults") { app.preferences.keys = HotkeyConfig() }
            }
            Section("Spoken editing") {
                Text("Say “scratch that”, “undo that”, “delete the last sentence”, “replace Monday with Tuesday”, “change the previous paragraph to…” or “continue” on its own.")
                Text("Edits require a verified insertion from the last minute. To edit a selection, turn on nearby text in Writing. Say “literal text” before any phrase to type it as spoken. In AI chat and code, prefix replace, change or continue with “command”.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Fn conflicts") {
                Text("In Keyboard settings choose Do Nothing for the Globe key and remove the double-Fn Dictation shortcut. Turn off Fn here to use only the alternative shortcut.")
                Button("Open Keyboard settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                }
            }
        }
    }

    private func shortcutPicker(_ label: String, _ path: WritableKeyPath<HotkeyConfig, Shortcut>) -> some View {
        Picker(label, selection: Binding(get: { app.preferences.keys[keyPath: path] },
            set: { app.preferences.keys[keyPath: path] = $0 })) {
            ForEach(Shortcut.allCases.filter { candidate in
                var proposed = app.preferences.keys
                proposed[keyPath: path] = candidate
                return proposed.isValid
            }, id: \.self) { Text($0.title).tag($0) }
        }
    }

    private var statistics: some View {
        let t = app.totals
        let saved = max(0, 60 * Double(t.words) / Double(max(1, app.preferences.typingSpeed)) - t.seconds)
        return Form {
            Section("Words dictated") {
                HStack {
                    metric(t.today.formatted(), "Today")
                    metric(t.week.formatted(), "This week")
                    metric(t.month.formatted(), "This month")
                    metric(t.words.formatted(), "All time")
                }.padding(.vertical, 5)
                chart(t.daily, label: "Last 7 days", unit: .day)
                chart(t.weekly, label: "Last 8 weeks", unit: .weekOfYear)
                chart(t.monthly, label: "Last 6 months", unit: .month)
            }
            Section("Activity") {
                LabeledContent("Dictations", value: t.count.formatted())
                LabeledContent("Time recorded", value: duration(t.seconds))
                LabeledContent("Speaking speed", value: "\(Int(Double(t.words) * 60 / max(1, t.seconds))) WPM")
                LabeledContent("Estimated time saved", value: duration(saved))
                Stepper("Typing speed   \(app.preferences.typingSpeed) WPM", value: $app.preferences.typingSpeed, in: 5...250, step: 5)
                LabeledContent("Active personal rules", value: ((app.preferences.learn ? app.preferences.learned.filter(\.active).count : 0) + app.improvements.activeCount).formatted())
            }
            if !t.applications.isEmpty {
                Section("By application") {
                    ForEach(t.applications) { app in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(HistoryView.appName(app.id)).lineLimit(1)
                                Spacer()
                                Text("\(app.words.formatted()) words").monospacedDigit()
                            }
                            Text("\(app.count.formatted()) dictations · \(duration(app.seconds))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Release to write or paste") {
                HStack {
                    metric("\(Int(t.meanMS)) ms", "Average")
                    metric("\(Int(t.medianMS)) ms", "Median")
                    metric("\(Int(t.p95MS)) ms", "95th percentile")
                }
                LabeledContent("Average speech processing", value: String(format: "%.1f ms", t.recognitionMS))
                LabeledContent("Average cleanup", value: String(format: "%.1f ms", t.cleanupMS))
                Text("Speech includes incremental work during recording. Release timing ends at the text write or paste request.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Speech helper memory", value: "\(Int(app.modelMemory)) MiB")
                Button("Refresh") { app.refresh() }
            }
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func chart(_ counts: [Int], label: String, unit: Calendar.Component) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.callout.weight(.medium))
            HStack(alignment: .bottom) {
                ForEach(counts.indices, id: \.self) { i in
                    let date = Calendar.current.date(byAdding: unit, value: i - counts.count + 1, to: Date()) ?? Date()
                    VStack {
                        Text("\(counts[i])").font(.caption2.monospacedDigit())
                        RoundedRectangle(cornerRadius: 3).fill(Color.teal.opacity(counts[i] == 0 ? 0.2 : 0.85))
                            .frame(height: max(3, 46 * CGFloat(counts[i]) / CGFloat(max(1, counts.max() ?? 1))))
                        Text(unit == .day ? date.formatted(.dateTime.weekday(.abbreviated)) :
                             unit == .month ? date.formatted(.dateTime.month(.abbreviated)) :
                             date.formatted(.dateTime.month(.abbreviated).day()))
                            .font(.caption2).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
            }
        }.padding(.vertical, 5)
    }
    private func duration(_ seconds: Double) -> String {
        let n = Int(seconds)
        return n >= 3600 ? "\(n / 3600) h \(n % 3600 / 60) min" : "\(n / 60) min \(n % 60) s"
    }
}
