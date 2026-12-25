import SwiftUI
import DictatorCore

struct SnippetsView: View {
    @ObservedObject var app: Controller
    @State private var editing: VoiceShortcut?
    @State private var removing: VoiceShortcut?
    @State private var query = ""
    @State private var kind: VoiceShortcut.Kind = .snippet
    @State private var suggestions: [SnippetSuggestion] = []
    @State private var scanned = false
    @State private var checking = false
    @State private var scan: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Type", selection: $kind) {
                Text("Snippets").tag(VoiceShortcut.Kind.snippet)
                Text("Phrase replacements").tag(VoiceShortcut.Kind.replacement)
            }.pickerStyle(.segmented).labelsHidden()
            Text(kind == .snippet
                 ? "Say a trigger on its own to insert the exact text, including line breaks. Requires spoken commands. Snippets are disabled in terminals."
                 : "Replace matching words or phrases within Clean and Intelligent dictation. Longer phrases take precedence.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("Find a trigger or expansion", text: $query).textFieldStyle(.roundedBorder)
                Button(kind == .snippet ? "New snippet…" : "New replacement…", systemImage: "plus") {
                    editing = VoiceShortcut(kind: kind)
                }
            }
            let visible = app.preferences.voiceShortcuts.filter {
                $0.kind == kind && (query.isEmpty || $0.trigger.localizedCaseInsensitiveContains(query)
                                    || $0.expansion.localizedCaseInsensitiveContains(query))
            }
            List {
                if visible.isEmpty && suggestions.isEmpty {
                    Text(query.isEmpty ? "Add a phrase to get started." : "No matching phrases.")
                        .foregroundStyle(.secondary).padding(.vertical, 12)
                }
                ForEach(visible) { item in
                    HStack {
                        Toggle("Enabled", isOn: Binding(get: { item.enabled }, set: { flag in
                            guard let i = app.preferences.voiceShortcuts.firstIndex(where: { $0.id == item.id }) else { return }
                            app.preferences.voiceShortcuts[i].enabled = flag
                        })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.trigger).fontWeight(.medium)
                            Text(item.expansion).foregroundStyle(.secondary).font(.callout).lineLimit(2)
                        }
                        Spacer()
                        Button("Edit") { editing = item }.buttonStyle(.borderless)
                        Button(role: .destructive) { removing = item } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Remove")
                    }.padding(.vertical, 4)
                }
                if kind == .snippet && scanned {
                    Section("Repeated phrases in local history") {
                        if suggestions.isEmpty { Text("No recurring phrases found.").foregroundStyle(.secondary) }
                        ForEach(suggestions) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.phrase).lineLimit(3)
                                    Text("\(item.count) separate dictations").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Use…") { editing = VoiceShortcut(expansion: item.phrase) }
                                Button { suggestions.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.borderless).help("Dismiss")
                            }
                        }
                    }
                }
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            if kind == .snippet {
                HStack {
                    Button(checking ? "Checking…" : "Suggest from history", action: suggest)
                        .disabled(checking || app.history.isEmpty)
                    Text("Checks the latest 300 entries on this Mac.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(20)
        .onDisappear { scan?.cancel(); suggestions = []; scanned = false }
        .onChange(of: app.history.count) { _, _ in scan?.cancel(); suggestions = []; scanned = false; checking = false }
        .sheet(item: $editing) { item in
            SnippetEditor(item: item, entries: app.preferences.voiceShortcuts) { saved in
                var items = app.preferences.voiceShortcuts
                items.removeAll { $0.id == saved.id }
                items.insert(saved, at: 0)
                app.preferences.voiceShortcuts = items
                suggestions.removeAll { $0.phrase == saved.expansion }
            }
        }
        .alert("Remove this phrase?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let removing { app.preferences.voiceShortcuts.removeAll { $0.id == removing.id } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func suggest() {
        let texts = app.history.prefix(300).map(\.text)
        let saved = app.preferences.voiceShortcuts
        checking = true
        scan = Task {
            let candidates = await Task.detached(priority: .utility) {
                SnippetSuggestion.find(in: texts, excluding: saved)
            }.value
            guard !Task.isCancelled else { return }
            checking = false
            suggestions = candidates
            scanned = true
        }
    }
}

private struct SnippetEditor: View {
    @State var item: VoiceShortcut
    let entries: [VoiceShortcut]
    let save: (VoiceShortcut) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let isSnippet = item.kind == .snippet
        let problem = item.validation(against: entries)
        VStack(alignment: .leading, spacing: 14) {
            Text(isSnippet ? "Voice snippet" : "Phrase replacement").font(.title2.bold())
            Text("When I say").font(.headline)
            TextField(isSnippet ? "Insert my signature" : "Recognized phrase", text: $item.trigger)
                .textFieldStyle(.roundedBorder)
            Text(isSnippet ? "Insert exactly" : "Replace with").font(.headline)
            TextEditor(text: $item.expansion)
                .font(.body).padding(6).frame(height: isSnippet ? 155 : 55)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            if let problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Toggle("Enabled", isOn: $item.enabled)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    item.trigger = item.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(item)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }.padding(24).frame(width: 475)
    }
}
