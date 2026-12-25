import SwiftUI
import DictatorCore

struct RuleInspector: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var center: ImprovementCenter
    let existing: ImprovementRule?
    @State private var original: String
    @State private var preferred: String
    @State private var style: WritingStyle?
    @State private var topic: LearningTopic
    @State private var alert = ""
    @State private var confirmDelete = false

    init(center: ImprovementCenter, existing: ImprovementRule?) {
        self.center = center
        self.existing = existing
        _original = State(initialValue: existing?.definition.original ?? "")
        _preferred = State(initialValue: existing?.definition.replacement ?? "")
        _style = State(initialValue: existing?.definition.style)
        _topic = State(initialValue: existing?.definition.topic ?? .any)
    }

    private var definition: RuleDefinition {
        let prior = existing?.definition
        let before = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = before != prior?.original || after != prior?.replacement
        var kind = prior?.kind ?? .vocabulary
        if changed && kind.isPair && kind != .punctuation { kind = .vocabulary }
        return RuleDefinition(kind, original: before, replacement: after, topic: topic, style: style, app: prior?.app)
    }

    private var changed: Bool { existing?.definition != definition }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(existing?.definition.kind.title ?? "New personal rule").font(.title3.weight(.semibold))
                Spacer()
                if let existing { RuleBadge(status: existing.status) }
            }.padding(20)
            Divider()
            Form {
                Section {
                    if definition.kind.isPair && definition.kind != .punctuation {
                        TextField("Heard", text: $original, prompt: Text("Original word or phrase"))
                        TextField("Preferred", text: $preferred, prompt: Text("Preferred spelling"))
                        Picker("Subject", selection: $topic) {
                            ForEach(LearningTopic.allCases, id: \.self) { topic in Text(topic.title).tag(topic) }
                        }.disabled(definition.kind == .context)
                    } else {
                        LabeledContent("Example", value: definition.before)
                        LabeledContent("Result", value: definition.after)
                    }
                    Picker("Writing style", selection: $style) {
                        Text("Any style").tag(nil as WritingStyle?)
                        ForEach(WritingStyle.allCases.filter { $0 != .terminal && $0 != .code }, id: \.self) { item in
                            Text(item.title).tag(Optional(item))
                        }
                    }.disabled(definition.kind == .shortMessage || definition.kind == .tone)
                    if let id = existing?.definition.app {
                        LabeledContent("Application", value: HistoryView.appName(id))
                    }
                    if existing == nil {
                        Text("Use a short spelling pair. Personal rules apply in Intelligent mode. The dictionary and app exclusions take priority.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let rule = existing {
                    Section("Why this rule exists") {
                        Text(rule.reason).fixedSize(horizontal: false, vertical: true)
                        LabeledContent("Source", value: rule.source.title)
                        LabeledContent("Rule confidence", value: rule.explicit ? "Approved by you" :
                            (rule.source == .imported ? "Waiting for approval" : "\(Int((rule.confidence * 100).rounded())) / 100"))
                        LabeledContent("Scope checks", value: rule.validated ? "Passed" : "Waiting")
                    }
                    Section("Evidence") {
                        LabeledContent("Observations", value: String(rule.observations))
                        LabeledContent("Matching edits", value: String(rule.manual))
                        LabeledContent("Applied", value: "\(rule.applications) of \(rule.checks) matches")
                        LabeledContent("Conflicting edits", value: String(rule.contradictions))
                        LabeledContent("Reversals", value: String(rule.reversals))
                        if rule.modelChecks > 0 {
                            LabeledContent("Model supported replacement", value: "\(rule.modelAccepted) of \(rule.modelChecks) checks")
                            if let tokens = rule.lastModelTokens {
                                LabeledContent("Last spelling supplement", value: "\(tokens) tokens")
                            }
                        }
                        LabeledContent("Learned", value: rule.created.formatted(date: .abbreviated, time: .shortened))
                        LabeledContent("Last seen", value: rule.observed.formatted(date: .abbreviated, time: .shortened))
                        LabeledContent("Last applied", value: rule.lastApplied?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                        if !rule.explicit && rule.applications > 0 && [.active,.conditional].contains(rule.status) {
                            Button("Mark incorrect and disable") { save { try $0.markIncorrect(rule) } }
                                .help("Lower the rule’s confidence and stop using it. Existing text stays unchanged.")
                        }
                    }
                }
            }.formStyle(.grouped)
            if !alert.isEmpty { Text(alert).font(.callout).foregroundStyle(.red).padding(.horizontal, 20).padding(.bottom, 8) }
            Divider()
            HStack(spacing: 10) {
                if let rule = existing {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                    if rule.status != .disabled {
                        Button(rule.status == .pending ? "Reject" : "Disable") { save { $0.disable(rule.id) } }
                    }
                }
                Spacer()
                Button(changed ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction)
                if existing?.status != .active || changed {
                    Button(existing == nil ? "Add rule" : changed ? "Save and approve" : "Approve") {
                        save { ledger in
                            if let existing { try ledger.approve(existing.id, edit: definition) }
                            else { try ledger.add(definition) }
                        }
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(18)
        }
        .frame(width: 506, height: existing == nil ? 342 : 514)
        .alert("Delete this rule?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                if let existing { save(allowUndo: false) { $0.delete(existing.id) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deleting erases this rule. Disable it instead to prevent it from being learned again.") }
    }

    private func save(allowUndo: Bool = true, _ change: (inout LearningLedger) throws -> Void) {
        do {
            try center.update(change, allowUndo: allowUndo)
            dismiss()
        } catch { alert = error.localizedDescription }
    }
}

