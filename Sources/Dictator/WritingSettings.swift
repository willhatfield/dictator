import AppKit
import SwiftUI
import UniformTypeIdentifiers
import DictatorCore

struct WritingSettings: View {
    @ObservedObject var app: Controller
    @State private var sample = ""
    @State private var preview = ""
    @State private var selection = ""
    @State private var pending: Task<Void, Never>?

    var body: some View {
        Form {
            Section("Default processing") {
                Picker("Mode", selection: $app.preferences.writing.mode) {
                    ForEach(ProcessingMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Text(modeHint).font(.callout).foregroundStyle(.secondary)
                Picker("Cleanup", selection: $app.preferences.writing.strength) {
                    ForEach(CleanupStrength.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text("Gentle trims obvious stutters and fillers. Balanced also corrects grammar and verbal revisions. Thorough removes more conversational fillers.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Intelligent paragraph and section formatting", isOn: $app.preferences.writing.automaticLayout)
                Text("In Intelligent mode, Dictator uses sentence structure, topic changes and pauses to group ideas. Only spoken labels become headings.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Local context") {
                Toggle("Use nearby text in supported editors", isOn: $app.preferences.writing.useContext)
                Text("Reads up to 384 characters before the cursor, 160 after and 256 selected to match terms and continue sentences. Context stays in memory. Terminals and protected fields are excluded.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Style instructions") {
                InstructionEditor(text: $app.preferences.writing.instructions)
            }
            Section("Try your settings") {
                Picker("Profile", selection: $selection) {
                    Text("Fallback").tag("")
                    ForEach(app.preferences.writing.profiles) { Text($0.name).tag($0.id) }
                }
                WritingInput(text: $sample, label: "Sample transcript", height: 100)
                HStack {
                    Button("Preview cleanup", action: runPreview).disabled(sample.isEmpty)
                    Text("Stays here and never enters History.").foregroundStyle(.secondary).font(.caption)
                }
                if !preview.isEmpty { Text(preview).textSelection(.enabled).padding(.vertical, 4) }
            }
        }
        .onChange(of: sample) { _, _ in resetPreview() }
        .onChange(of: selection) { _, _ in resetPreview() }
        .onChange(of: app.preferences.writing) { _, _ in resetPreview() }
        .onDisappear { pending?.cancel() }
    }

    private var modeHint: String {
        switch app.preferences.writing.mode {
        case .verbatim: "Use the recognizer’s own wording and punctuation. Enabled standalone commands still work."
        case .clean: "Remove fillers and apply corrections and vocabulary while keeping the original structure."
        case .intelligent: "Clean up speech and organize longer ideas, lists and emails for the destination app."
        }
    }

    private func resetPreview() {
        pending?.cancel()
        preview = ""
    }

    private func runPreview() {
        pending?.cancel()
        var snapshot = app.preferences
        if !selection.isEmpty { snapshot.writing.fallback = selection }
        let policy = snapshot.options()
        let value = sample
        pending = Task {
            guard let result = try? await Recognition.process(value, settings: snapshot, policy: policy,
                                                               personalization: app.improvements.selection(for: ""), scorer: app.improvements.scorer(for: "")),
                  !Task.isCancelled else { return }
            switch result.action {
            case .text(let text): preview = text.isEmpty ? "No text after cleanup." : text
            case .empty: preview = "No text after cleanup."
            case .command(.literal(let mark)):
                preview = mark == "\n" ? "New line" : mark == "\n\n" ? "New paragraph" : mark
            case .command:
                preview = "Recognized an editing command. Preview leaves the editor unchanged."
            }
        }
    }
}

private struct WritingInput: View {
    @Binding var text: String
    let label: String
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body).padding(6).frame(height: height)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .accessibilityLabel(label)
        }.padding(.vertical, 4)
    }
}

private struct InstructionEditor: View {
    @Binding var text: String
    private var interpretation: InstructionReport {
        var options = WritingOptions()
        return options.interpret(text)
    }

    var body: some View {
        let report = interpretation
        let unknown = report.unsupported
        VStack(alignment: .leading, spacing: 8) {
            WritingInput(text: $text, label: "One preference per line", height: 76)
                .onChange(of: text) { _, newValue in
                    if newValue.count > 4096 { text = String(newValue.prefix(4096)) }
                }
            if !report.recognized.isEmpty {
                Label(report.recognized.joined(separator: " · "), systemImage: "checkmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !unknown.isEmpty {
                Label("Skipped “\(unknown[0])”" + (unknown.count > 1 ? " and \(unknown.count - 1) more" : ""),
                      systemImage: "exclamationmark.circle").foregroundStyle(.orange).font(.callout)
            }
            Menu("Add an instruction") {
                ForEach(["Use short paragraphs", "Use long paragraphs", "At most three sentences per paragraph",
                         "Use bullet points", "Use numbered lists", "No headings",
                         "No lists", "Use Markdown headings", "No Markdown", "Keep one paragraph", "No email formatting",
                         "No final period", "Use lowercase", "Keep filler words", "Keep repeated words",
                         "Use British spelling", "Use American spelling", "No emoji", "Preserve numbers",
                         "Use straight quotes", "Avoid em dashes", "Format math as LaTeX"], id: \.self) { value in
                    Button(value) { text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + value }
                }
            }.fixedSize()
            Text("Try “Keep paragraphs short” or “Spell data base as database”. Dictator interprets these on your Mac and flags unsupported instructions.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 3)
    }
}

struct ProfilesView: View {
    @ObservedObject var app: Controller
    @State private var editing: WritingProfile?
    @State private var removing: WritingProfile?
    private var config: WritingPreferences { app.preferences.writing }

    var body: some View {
        Form {
            Section {
                Toggle("Detect apps, websites and fields automatically", isOn: $app.preferences.writing.automaticProfiles)
                Picker("Fallback profile", selection: $app.preferences.writing.fallback) {
                    ForEach(config.profiles) { Text($0.name).tag($0.id) }
                }
                if !app.lastDestination.isEmpty { LabeledContent("Last destination", value: app.lastDestination) }
                Text("Your assignments come first. Dictator checks field labels, supported website domains and app identifiers, then uses the fallback. URLs and page titles aren’t saved. Secure fields stay blocked.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Writing profiles") {
                ForEach(config.profiles) { profile in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(profile.name)
                            Text(profile.style.title + " · " + (profile.mode ?? config.mode).title + " · " +
                                 (profile.strength ?? config.strength).title)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Edit…") { editing = profile }
                        if !profile.isBuiltIn {
                            Button(role: .destructive) { removing = profile } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Remove profile")
                        }
                    }
                }
                Button("New profile…", systemImage: "plus") { editing = WritingProfile(name: "") }
            }
            Section("Application assignments") {
                ForEach(config.assignments.keys.sorted(), id: \.self) { id in
                    HStack {
                        Picker(selection: Binding(get: { config.assignments[id] ?? config.fallback },
                                                  set: { app.preferences.writing.assignments[id] = $0 })) {
                            ForEach(config.profiles) { Text($0.name).tag($0.id) }
                        } label: {
                            Text(id).lineLimit(1).truncationMode(.middle).help(id)
                        }
                        Button { app.preferences.writing.assignments[id] = nil } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Use automatic profile")
                    }
                }
                Button("Choose application…", systemImage: "plus", action: chooseApplication)
            }
        }
        .sheet(item: $editing) { profile in
            ProfileEditor(profile: profile, existing: config.profiles) { saved in
                var value = config
                if let i = value.profiles.firstIndex(where: { $0.id == saved.id }) { value.profiles[i] = saved }
                else { value.profiles.append(saved) }
                app.preferences.writing = value
            }
        }
        .alert("Remove this profile?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let removing { app.preferences.writing.remove(removing.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Apps using this profile will return to automatic selection.") }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Assign"
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url)?.bundleIdentifier?.lowercased(), !bundle.isEmpty else {
            app.alert = "This app has no bundle identifier."
            return
        }
        app.preferences.writing.assignments[bundle] = config.profile(bundle: bundle).id
    }
}

private struct ProfileEditor: View {
    @State var profile: WritingProfile
    let existing: [WritingProfile]
    let save: (WritingProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    private var name: String { profile.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool { existing.contains { $0.id != profile.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Profile") {
                    TextField("Name", text: $profile.name).disabled(profile.isBuiltIn)
                    if duplicate { Text("Choose a unique profile name.").foregroundStyle(.orange) }
                    Picker("Writing style", selection: $profile.style) {
                        ForEach(WritingStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.disabled(profile.isBuiltIn)
                    .onChange(of: profile.style) { _, style in
                        guard !profile.isBuiltIn else { return }
                        let preset = WritingProfile.preset(style)
                        profile.mode = preset.mode
                        profile.output = preset.output
                        profile.commands = preset.commands
                        profile.spacing = preset.spacing
                    }
                }
                Section("Processing") {
                    Picker("Mode", selection: $profile.mode) {
                        Text("Default").tag(ProcessingMode?.none)
                        ForEach(ProcessingMode.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("Cleanup", selection: $profile.strength) {
                        Text("Default").tag(CleanupStrength?.none)
                        ForEach(CleanupStrength.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("Output", selection: $profile.output) {
                        Text("Default").tag(OutputMode?.none)
                        ForEach(OutputMode.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    option("Intelligent layout", $profile.layout)
                    option("Email formatting", $profile.email)
                    option("Spoken commands", $profile.commands)
                    option("Sentence spacing", $profile.spacing)
                    option("Use nearby text", $profile.useContext)
                    Text("Global switches for context, commands and formatting take priority. Choose Verbatim to skip cleanup.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Additional instructions") { InstructionEditor(text: $profile.instructions) }
            }.formStyle(.grouped)
            Divider()
            HStack {
                if profile.isBuiltIn { Button("Reset profile") { profile = .preset(profile.style) } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    profile.name = name
                    save(profile)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(name.isEmpty || duplicate || name.count > 70)
            }.padding()
        }.frame(width: 520, height: 545)
    }

    private func option(_ name: String, _ value: Binding<Bool?>) -> some View {
        Picker(name, selection: value) {
            Text("Default").tag(Bool?.none)
            Text("On").tag(Optional(true))
            Text("Off").tag(Optional(false))
        }
    }
}
