import SwiftUI
import DictatorCore

struct HistoryView: View {
    @ObservedObject var app: Controller
    @State private var clear = false
    @State private var options = false
    @State private var query = ""
    @State private var review: Entry?
    @State private var deleting: Entry?

    static func appName(_ bundle: String) -> String {
        guard !bundle.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return bundle }
        return url.deletingPathExtension().lastPathComponent
    }

    private func deliveryTiming(_ entry: Entry) -> String {
        guard entry.delivered else { return "" }
        if let confirmed = entry.confirmedMS { return "  ·  Verified in \(Int(confirmed)) ms" }
        return "  ·  Sent in \(Int(entry.insertionMS)) ms"
    }

    private var filtered: [Entry] {
        if query.isEmpty { return app.history }
        return app.history.filter {
            $0.text.localizedCaseInsensitiveContains(query) || $0.raw?.localizedCaseInsensitiveContains(query) == true ||
            $0.application.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search history", text: $query).textFieldStyle(.roundedBorder)
                Button("Clear…") { clear = true }.disabled(app.history.isEmpty)
                Button { options = true } label: { Image(systemName: "gearshape") }.help("History and privacy")
                    .accessibilityLabel("History and privacy")
            }.padding()
            Divider()
            let values = filtered
            if values.isEmpty {
                ContentUnavailableView(query.isEmpty ? "No transcriptions" : "No matches", systemImage: "waveform",
                    description: Text(app.preferences.retention == .off ? "History is off. Open History and privacy to change it." :
                                      "Text stays on this Mac for \(app.preferences.retention.title)."))
            } else {
                List(values) { entry in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                if !entry.application.isEmpty {
                                    Text(Self.appName(entry.application)).font(.caption).lineLimit(1)
                                }
                            }.foregroundStyle(.secondary)
                            if !entry.delivered { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).help("Saved only") }
                            Spacer()
                            Button("Review") { review = app.reviewEntry(entry) }
                            Button("Copy") { Self.copy(entry.text) }
                            Button(role: .destructive) { deleting = entry } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Delete transcription")
                        }
                        Text(entry.text).textSelection(.enabled).lineLimit(8)
                        Text("Mic \(Int(entry.activationMS)) ms  ·  Speech \(Int(entry.recognitionMS)) ms  ·  Cleanup \(String(format: "%.1f", entry.cleanupMS)) ms" +
                             deliveryTiming(entry))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .help("Sent measures time from release to a write or paste request. Verified includes checking the text and caret in the editor.")
                    }.padding(.vertical, 8)
                }.listStyle(.inset)
            }
        }
        .sheet(isPresented: $options) { HistoryOptions(app: app) }
        .sheet(item: $review) { entry in HistoryReview(app: app, entry: entry) }
        .onChange(of: app.history.count) { _, _ in
            if let review, !app.history.contains(where: { $0.id == review.id }) { self.review = nil }
        }
        .alert("Clear all transcription history?", isPresented: $clear) {
            Button("Clear", role: .destructive) { app.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Aggregate statistics and vocabulary are retained.") }
        .alert("Delete this transcription?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let deleting { app.removeEntry(deleting) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The original transcript and its review details will be removed.") }
    }

    static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(text, forType: .string)
    }
}

private struct HistoryOptions: View {
    @ObservedObject var app: Controller
    @Environment(\.dismiss) private var dismiss
    @State private var change: Change?
    private enum Change { case retention(HistoryRetention), raw, apps }
    private var message: String {
        switch change {
        case .retention(let policy): policy == .off ? "All history will be deleted and reinsert will be disabled." :
            "Entries older than \(policy.title) will be permanently deleted."
        case .apps: "Application identifiers will be removed from existing entries and the statistics breakdown. Total usage will remain."
        case .raw: "Saved raw text and word confidence will be removed. Processed transcripts will remain."
        case nil: ""
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("History and privacy") {
                    Picker("Keep transcripts", selection: Binding(get: { app.preferences.retention }, set: { policy in
                        if policy.rawValue < app.preferences.retention.rawValue { change = .retention(policy) }
                        else { app.preferences.historyRetention = policy }
                    })) {
                        ForEach(HistoryRetention.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle("Keep raw text with history", isOn: Binding(get: { app.preferences.retainsRaw }, set: { enabled in
                        if enabled { app.preferences.keepRawText = true } else { change = .raw }
                    })).disabled(app.preferences.retention == .off)
                    Toggle("Highlight uncertain words in Review", isOn: Binding(get: { app.preferences.markUncertain ?? true },
                                                                               set: { app.preferences.markUncertain = $0 }))
                    Toggle("Track application usage", isOn: Binding(get: { app.preferences.tracksApplications }, set: { enabled in
                        if enabled { app.preferences.collectApplicationUsage = true } else { change = .apps }
                    }))
                    Text("With history on, the most recent raw transcript is available in memory for comparison. Saving raw text also lets you reprocess older entries. App statistics use bundle identifiers, never document names.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Aggregate totals are kept separately. Audio is never written to history.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
            Divider()
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding()
        }.frame(width: 480, height: 405)
        .alert("Apply this privacy change?", isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } })) {
            Button("Apply", role: .destructive) {
                switch change {
                case .retention(let value): app.preferences.historyRetention = value
                case .apps: app.preferences.collectApplicationUsage = false
                case .raw: app.preferences.keepRawText = false
                case nil: break
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(message) }
    }
}

struct HistoryReview: View {
    @ObservedObject var app: Controller
    let entry: Entry
    @Environment(\.dismiss) private var dismiss
    @State private var revised: String?
    @State private var mode: ProcessingMode = .intelligent
    @State private var revision: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Dictation") {
                    LabeledContent("Recorded", value: entry.date.formatted(date: .abbreviated, time: .shortened))
                    if let sample = entry.firstSampleMS {
                        LabeledContent("Press to first sample · First buffer",
                                       value: String(format: "%.1f ms · %.1f ms", sample, entry.activationMS))
                            .help("The first sample uses the device timestamp. The first buffer is when Dictator received usable audio.")
                    } else {
                        LabeledContent("Press to first buffer", value: String(format: "%.1f ms", entry.activationMS))
                    }
                    LabeledContent("Speech · Cleanup · Release to write",
                                   value: String(format: "%.1f ms · %.1f ms · ", entry.recognitionMS, entry.cleanupMS) +
                                    (entry.delivered ? String(format: "%.1f ms", entry.insertionMS) : "Saved only"))
                    if let confirmed = entry.confirmedMS {
                        LabeledContent("Release to verified text", value: String(format: "%.1f ms", confirmed))
                            .help("The original editor exposed the expected text and caret after insertion.")
                    }
                }
                RecoveryControls(app: app, recovery: app.recovery, historyID: entry.id)
                Section("Raw recognition") {
                    if let raw = entry.raw {
                        Text(highlighted(raw)).textSelection(.enabled)
                        if app.preferences.markUncertain ?? true, !entry.uncertainRanges.isEmpty {
                            Text("Highlighted words had lower model confidence. Check the spelling before using them.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Copy raw") { HistoryView.copy(raw) }
                    } else {
                        Text("No raw transcript was retained for this entry.").foregroundStyle(.secondary)
                    }
                }
                Section("Processed") {
                    Text(entry.text).textSelection(.enabled)
                    Button("Copy text") { HistoryView.copy(entry.text) }
                }
                if entry.raw != nil && !entry.snippet {
                    Section("Reprocess locally") {
                        Picker("Mode", selection: $mode) {
                            ForEach(ProcessingMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                        HStack {
                            Button("Apply current settings") { reprocess() }
                            if let revised, !revised.isEmpty { Button("Copy revision") { HistoryView.copy(revised) } }
                        }
                        if let revised { Text(revised.isEmpty ? "No text after cleanup." : revised).textSelection(.enabled) }
                        Text("Preview only. No editor is changed and the original entry is preserved.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
        }.frame(width: 545, height: 540)
        .onAppear { mode = app.preferences.options(bundle: entry.application, email: entry.email, field: entry.replayField ?? .unknown).mode }
        .onChange(of: mode) { _, _ in revision?.cancel(); revised = nil }
        .onDisappear { revision?.cancel() }
    }

    private func highlighted(_ raw: String) -> AttributedString {
        var value = AttributedString(raw)
        guard app.preferences.markUncertain ?? true else { return value }
        for mark in entry.uncertainRanges {
            guard let range = Range(mark, in: raw),
                  let start = AttributedString.Index(range.lowerBound, within: value),
                  let end = AttributedString.Index(range.upperBound, within: value) else { continue }
            value[start..<end].backgroundColor = .orange.opacity(0.26)
        }
        return value
    }

    private func reprocess() {
        guard let raw = entry.raw else { return }
        revision?.cancel()
        var settings = app.preferences
        let field = entry.replayField ?? .unknown
        let permit = entry.replayField != nil && settings.tracksApplications && !entry.application.isEmpty
        let profile = settings.writing.profile(bundle: entry.application, email: entry.email, field: field)
        if let index = settings.writing.profiles.firstIndex(where: { $0.id == profile.id }) {
            settings.writing.profiles[index].mode = mode
        }
        let options = settings.options(bundle: entry.application, email: entry.email, field: field)
        revision = Task {
            let bundle = entry.application
            guard let value = try? await Recognition.process(raw, cues: entry.cues, settings: settings,
                policy: options, personalization: permit ? app.improvements.selection(for: bundle) : nil, bundle: bundle,
                scorer: permit ? app.improvements.scorer(for: bundle) : nil, canPersonalize: permit), !Task.isCancelled else { return }
            switch value.action {
            case .text(let text): revised = text
            case .command: revised = raw // History is always a text-only preview.
            case .empty: revised = ""
            }
        }
    }
}
