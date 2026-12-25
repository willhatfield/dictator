import SwiftUI
import DictatorCore

struct VocabularyView: View {
    @ObservedObject var app: Controller
    let learned: Bool
    @State private var search = ""
    @State private var sheet: Edit?
    @State private var reset = false

    private struct Edit: Identifiable {
        var id: UUID
        var phrase: String
        var matching: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if learned {
                Text("Earlier corrections").font(.headline)
                Text("These entries use the previous correction format. Your existing approvals still apply. You can move any preferred spelling to Dictionary.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Set spelling and capitalization. Add alternatives for pronunciations, acronyms and common recognition mistakes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                TextField("Filter vocabulary", text: $search).textFieldStyle(.roundedBorder)
                Button { sheet = Edit(id: UUID(), phrase: "", matching: "") } label: {
                    Label(learned ? "Add correction" : "Add term", systemImage: "plus")
                }
            }
            List {
                if learned {
                    ForEach(app.preferences.learned.filter { $0.review != .rejected && (match($0.original) || match($0.replacement)) }
                        .sorted { $0.suggested && !$1.suggested }) { rule in
                        if rule.suggested {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(rule.replacement).fontWeight(.medium)
                                    Text("Heard “\(rule.original)” · \(rule.count) edits").font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Reject") { app.decide(rule, accept: false) }.buttonStyle(.borderless)
                                Button("Add to dictionary") { app.decide(rule, accept: true) }
                            }.padding(.vertical, 4)
                        } else {
                        row(title: rule.replacement, subtitle: rule.original,
                            edit: Edit(id: rule.id, phrase: rule.replacement, matching: rule.original),
                            count: rule.active ? 3 : rule.count) { app.preferences.learned.removeAll { $0.id == rule.id } }
                        }
                    }
                } else {
                    ForEach(app.preferences.dictionary.filter { match($0.phrase) || $0.aliases.contains(where: match) }) { term in
                        row(title: term.phrase, subtitle: term.aliases.joined(separator: ", "),
                            edit: Edit(id: term.id, phrase: term.phrase, matching: term.aliases.joined(separator: ", "))) {
                            app.preferences.dictionary.removeAll { $0.id == term.id }
                        }
                    }
                }
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("\(learned ? app.preferences.learned.filter { $0.review != .rejected }.count : app.preferences.dictionary.count) entries")
                    .foregroundStyle(.secondary)
                Spacer()
                Button(learned ? "Reset corrections…" : "Restore default dictionary…") { reset = true }
            }
        }.padding(20)
        .sheet(item: $sheet) { value in
            EditView(phrase: value.phrase, matching: value.matching, learned: learned) { phrase, matching in
                if learned {
                    app.preferences.learned.removeAll { $0.id == value.id }
                    app.remember(LearnedCorrection(id: value.id, original: matching, replacement: phrase, count: 3), manual: true)
                } else {
                    let aliases = matching.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    var terms = app.preferences.dictionary
                    terms.removeAll { $0.id == value.id || $0.phrase.caseInsensitiveCompare(phrase) == .orderedSame }
                    terms.insert(VocabularyEntry(id: value.id, phrase: phrase, aliases: aliases), at: 0)
                    app.preferences.dictionary = terms
                }
            }
        }
        .alert(learned ? "Remove all learned corrections?" : "Replace your dictionary with the defaults?", isPresented: $reset) {
            Button("Reset", role: .destructive) {
                if learned { app.resetLearning() } else { app.preferences.dictionary = VocabularyEntry.defaults }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
    private func match(_ text: String) -> Bool { search.isEmpty || text.localizedCaseInsensitiveContains(search) }
    private func row(title: String, subtitle: String, edit: Edit, count: Int? = nil, remove: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.medium)
                if !subtitle.isEmpty { Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            if let count { Text(count >= 3 ? "Approved" : "\(count) of 3").font(.caption).foregroundStyle(.secondary) }
            Button("Edit") { sheet = edit }.buttonStyle(.borderless)
            Button(role: .destructive, action: remove) { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove")
        }.padding(.vertical, 4)
    }
}

private struct EditView: View {
    @State var phrase: String
    @State var matching: String
    let learned: Bool
    var save: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let target = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = matching.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 14) {
            Text(learned ? "Correction" : "Dictionary entry").font(.title2.bold())
            Text("Preferred spelling").font(.headline)
            TextField("Nusselt number", text: $phrase)
            Text(learned ? "Recognized phrase" : "Alternative spellings and pronunciations, separated by commas").font(.headline)
            TextField(learned ? "new salt number" : "new salt number, nussel number", text: $matching, axis: .vertical).lineLimit(1...4)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(target, source); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(target.isEmpty || target.count > 120 || source.count > 800 || (learned && source.isEmpty))
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 480)
    }
}
