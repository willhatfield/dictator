import AppKit
import SwiftUI
import UniformTypeIdentifiers
import DictatorCore

struct PersonalizationView: View {
    @ObservedObject var app: Controller
    @ObservedObject var center: ImprovementCenter
    @State private var tab = Page.overview
    @State private var editor: RuleSelection?
    @State private var showingLegacy = false
    @State private var notice = ""
    @State private var reset: ResetChoice?
    @State private var filtering = ""
    @State private var show = RuleFilter.all

    init(app: Controller, center: ImprovementCenter, page: Page = .overview) {
        self.app = app
        self.center = center
        _tab = State(initialValue: page)
    }

    enum Page: String, CaseIterable {
        case overview = "Overview", rules = "Rules", controls = "Controls"
    }

    private enum RuleFilter: String, CaseIterable {
        case all = "All", active = "Active", pending = "Pending", inactive = "Inactive"
        func allows(_ rule: ImprovementRule) -> Bool {
            switch self {
            case .all: true
            case .active: rule.status == .active
            case .pending: rule.status == .pending || rule.status == .conditional
            case .inactive: ![.pending,.active,.conditional].contains(rule.status)
            }
        }
    }

    private enum ResetChoice: String, Identifiable {
        case reviews = "Reset background learning?", vocabulary = "Reset learned vocabulary?", everything = "Clear learned information?"
        var id: String { rawValue }
        var message: String {
            let part = switch self {
            case .reviews: "This clears review activity, trend counts and unapproved background rules."
            case .vocabulary: "This clears automatic corrections from your edits and unapproved imports."
            case .everything: "This clears automatic corrections, suggestions and all improvement activity."
            }
            return part + " Your dictionary and explicitly approved rules will stay. This can’t be undone."
        }
    }

    private struct RuleSelection: Identifiable {
        let rule: ImprovementRule?
        let id = UUID()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Personalization", selection: $tab) {
                    ForEach(Page.allCases, id: \.self) { page in Text(page.rawValue).tag(page) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 340)
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward") { center.undo() }
                    .help("Undo the most recent change to your rules").disabled(!center.canUndo)
            }.padding(.horizontal, 20).padding(.vertical, 13)
            Divider()
            if !center.error.isEmpty {
                Label(center.error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            if !notice.isEmpty {
                HStack {
                    Text(notice).font(.callout)
                    Spacer()
                    Button { notice = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }.padding(12).background(.teal.opacity(0.08))
            }
            switch tab {
            case .overview: ImprovementOverview(center: center, inspect: { editor = RuleSelection(rule: $0) },
                                                openRules: { show = $0 ? .pending : .all; tab = .rules })
            case .rules: rules
            case .controls: controls
            }
        }
        .sheet(item: $editor) { selection in
            RuleInspector(center: center, existing: selection.rule)
        }
        .sheet(isPresented: $showingLegacy) {
            VStack {
                VocabularyView(app: app, learned: true)
                Button("Done") { showingLegacy = false }.keyboardShortcut(.defaultAction)
            }.frame(width: 560, height: 450).padding()
        }
        .alert(item: $reset) { choice in
            Alert(title: Text(choice.rawValue), message: Text(choice.message),
                  primaryButton: .destructive(Text("Reset")) { performReset(choice) }, secondaryButton: .cancel())
        }
    }

    private var matches: [ImprovementRule] {
        center.ledger.rules.filter { item in
            let d = item.definition
            return show.allows(item) && (filtering.isEmpty ||
                [d.before,d.after,d.scope,d.kind.title,item.source.title].contains { $0.localizedCaseInsensitiveContains(filtering) })
        }.sorted { $0.observed > $1.observed }
    }

    private var rules: some View {
        let items = matches
        return VStack(spacing: 12) {
            HStack {
                TextField("Search spellings and rules", text: $filtering).textFieldStyle(.roundedBorder)
                Picker("Status", selection: $show) {
                    ForEach(RuleFilter.allCases, id: \.self) { status in Text(status.rawValue).tag(status) }
                }.labelsHidden().fixedSize()
                Button("Add rule", systemImage: "plus") { editor = RuleSelection(rule: nil) }
            }
            if items.isEmpty {
                ContentUnavailableView(center.ledger.rules.isEmpty ? "No learned rules yet" : "No matching rules",
                                       systemImage: "text.badge.checkmark",
                                       description: Text(center.ledger.rules.isEmpty
                                        ? "Dictator can learn when you correct a recent insertion. You can also add a preferred spelling here."
                                        : "Try another search or status."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items) { item in
                    Button { editor = RuleSelection(rule: item) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 7) {
                                    Text(item.definition.before).foregroundStyle(.secondary)
                                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                                    Text(item.definition.after).fontWeight(.medium)
                                }.lineLimit(1)
                                Text("\(item.definition.kind.title)  ·  \(item.observations) \(item.observations == 1 ? "observation" : "observations")  ·  \(item.applications) \(item.applications == 1 ? "use" : "uses")")
                                    .foregroundStyle(.secondary).font(.caption)
                            }
                            Spacer(minLength: 2)
                            RuleBadge(status: item.status)
                            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle()).padding(.vertical, 5)
                    }.buttonStyle(.plain)
                }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 9))
            }
            HStack {
                Text("\(items.count) of \(center.ledger.rules.count) rules").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if !app.preferences.learned.isEmpty { Button("Earlier corrections…") { showingLegacy = true } }
                Button("Dictionary") { app.section = .dictionary }
                Menu("Transfer") {
                    Button("Import rules…", action: importRules)
                    Button("Export rules…", action: exportRules).disabled(center.ledger.rules.isEmpty)
                }.fixedSize()
            }
        }.padding(20)
    }

    private var controls: some View {
        Form {
            Section("Automatic learning") {
                Toggle("Learn from my corrections", isOn: $app.preferences.learn)
                Text("For up to 25 seconds, Dictator looks for edits inside a verified insertion in supported editors. Small, consistent changes can become automatic. A clear acronym edit can qualify immediately.")
                    .font(.callout).foregroundStyle(.secondary)
                if center.installedModel {
                    Toggle("Check uncertain spellings with Qwen", isOn: $app.preferences.improvement.useSpelling)
                        .disabled(!app.preferences.learn && !app.preferences.improvement.background)
                    Text("Qwen can check a word or name after two matching edits, or the spacing of an acronym learned during review. Dictator waits up to 55 ms for a decision.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Review completed dictations", isOn: $app.preferences.improvement.background)
                Picker("Background processing", selection: $app.preferences.improvement.intensity) {
                    ForEach(ReviewIntensity.allCases, id: \.self) { level in Text(level.title).tag(level) }
                }.disabled(!app.preferences.improvement.background)
                Text("Low power waits five seconds between reviews. Balanced batches work after a brief pause. Prompt starts sooner. All three pause during dictation. Turning off a source also stops its automatic rules. Approved rules stay available.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Excluded applications") {
                ForEach(app.preferences.improvement.excluded.sorted(), id: \.self) { identifier in
                    HStack {
                        Text(HistoryView.appName(identifier)).help(identifier)
                        Spacer()
                        Button("Allow") { app.preferences.improvement.excluded.remove(identifier) }
                    }
                }
                Button("Exclude an app…", systemImage: "plus", action: excludeApp)
                Text("Excluded apps receive no personal rules, review or edit observation. Your dictionary still applies. Password fields are always blocked. Terminals, code and address fields are excluded from learning.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Local data") {
                Text("Review text stays in memory for at most one minute. Short spellings, rule decisions and counts live separately from History. Transfers contain spellings and scopes. Imported rules wait for approval.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Import rules…", action: importRules)
                    Button("Export rules…", action: exportRules).disabled(center.ledger.rules.isEmpty)
                }
                Menu("Reset learning…") {
                    Button("Reset learned vocabulary…") { reset = .vocabulary }
                    Button("Reset background learning…") { reset = .reviews }
                    Button("Clear all learned information…") { reset = .everything }
                }.fixedSize()
            }
        }
    }

    private func performReset(_ choice: ResetChoice) {
        if choice != .reviews { app.resetLearning() }
        if choice != .vocabulary {
            do { try center.update({ $0.resetReviews() }, allowUndo: false) }
            catch { notice = error.localizedDescription }
        }
    }

    private func excludeApp() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Exclude"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            guard let identifier = Bundle(url: url)?.bundleIdentifier?.lowercased(), !identifier.isEmpty else {
                notice = "This app has no bundle identifier."
                return
            }
            app.preferences.improvement.excluded.insert(identifier)
        }
    }

    private func importRules() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Import"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey])
                guard values.isRegularFile == true, let size = values.fileSize, size <= 1_048_576 else {
                    throw LearningError.capacity
                }
                let contents = try Data(contentsOf: url)
                let before = center.ledger.rules.count
                try center.update { _ = try $0.importData(contents) }
                let count = center.ledger.rules.count - before
                notice = count == 0 ? "No new rules in this file." : "Imported \(count) for approval."
                if count > 0 { filtering = ""; show = .pending; tab = .rules }
            } catch { notice = "Import failed. " + error.localizedDescription }
        }
    }

    private func exportRules() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Dictator rules.json"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try center.ledger.exportData().write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                notice = "Exported \(center.ledger.rules.count) rules."
            } catch { notice = "Export failed. " + error.localizedDescription }
        }
    }
}

struct RuleBadge: View {
    let status: RuleStatus
    var body: some View {
        let color: Color = switch status {
        case .active: .teal
        case .pending, .conditional: .orange
        case .reverted: .red
        default: .secondary
        }
        Text(status.title).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }
}

