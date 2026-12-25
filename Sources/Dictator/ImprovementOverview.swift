import SwiftUI
import DictatorCore

struct ImprovementOverview: View {
    @ObservedObject var center: ImprovementCenter
    var inspect: (ImprovementRule) -> Void
    var openRules: (Bool) -> Void

    private var data: LearningLedger { center.ledger }

    var body: some View {
        let totals = data.totals
        let active = center.activeCount
        let pending = data.rules.filter { $0.status == .pending || $0.status == .conditional }.count
        let topics = ErrorCategory.allCases.filter { (totals.categories[$0.rawValue] ?? 0) > 0 }
            .sorted { (totals.categories[$0.rawValue] ?? 0) > (totals.categories[$1.rawValue] ?? 0) }
        return Form {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.badge.magnifyingglass").font(.title2).foregroundStyle(.teal)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Continuous improvement").font(.headline)
                        Text(center.status).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if pending > 0 { Button("Review \(pending)") { openRules(true) } }
                    else { Button("View rules") { openRules(false) } }
                }.padding(.vertical, 3)
                HStack {
                    metric(totals.reviewed, "Dictations reviewed")
                    metric(totals.potential, "Potential issues")
                    metric(totals.confirmed, "Confirmed edits")
                }.padding(.vertical, 5)
                Text("Potential issues are estimates. Confirmed edits are spelling or style changes observed inside your dictation, including reversals.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Rule activity") {
                HStack {
                    metric(totals.proposed, "Proposed")
                    metric(totals.validated, "Checked")
                    metric(active, "Active")
                    metric(totals.reverted, "Reverted")
                }.padding(.vertical, 4)
                LabeledContent("Rule applications", value: totals.uses.formatted())
                if totals.modelChecks > 0 {
                    LabeledContent("Qwen supported the spelling", value: "\(totals.modelAccepted) of \(totals.modelChecks) checks")
                }
                Text("Checks test each proposed change against examples and counterexamples. Rules still need enough evidence or your approval to become active.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Observed edits") {
                if totals.observable > 0 {
                    editTrend
                    LabeledContent("Dictations with a correction", value: "\(totals.submittedEdits) of \(totals.observable) observed")
                } else {
                    Text("No verified editing sessions yet. Edits appear here when an editor supports observation and Dictator can confirm its insertion.")
                        .foregroundStyle(.secondary)
                }
                Text("These rates describe observed edits. Dictator can’t measure speech accuracy without a verified reference transcript.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !topics.isEmpty {
                Section("Recurring issues") {
                    ForEach(topics.prefix(6), id: \.self) { category in
                        LabeledContent(category.title, value: (totals.categories[category.rawValue] ?? 0).formatted())
                    }
                }
            }
            let corrections = data.rules.filter { $0.manual > 0 }.sorted { $0.manual > $1.manual }
            if !corrections.isEmpty {
                Section("Most frequent corrections") {
                    ForEach(corrections.prefix(4)) { rule in ruleRow(rule, rule.manual == 1 ? "1 edit" : "\(rule.manual) edits") }
                }
            }
            let frequent = data.rules.filter { $0.applications > 0 }.sorted { $0.applications > $1.applications }
            if !frequent.isEmpty {
                Section("Most applied improvements") {
                    ForEach(frequent.prefix(4)) { rule in ruleRow(rule, rule.applications == 1 ? "1 use" : "\(rule.applications) uses") }
                }
            }
            Section("Recent reviews") {
                if data.recent.isEmpty {
                    Text("Completed reviews will appear here. Dictation text and audio aren’t stored in this activity list.")
                        .foregroundStyle(.secondary)
                }
                ForEach(data.recent.prefix(8)) { review in
                    HStack(spacing: 10) {
                        Image(systemName: review.findings == 0 ? "checkmark.circle" : "magnifyingglass")
                            .foregroundStyle(review.findings == 0 ? Color.teal : .secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(review.categories.isEmpty ? "No issues flagged" :
                                    review.categories.map(\.title).joined(separator: ", ")).lineLimit(2)
                            Text(review.date.formatted(date: .abbreviated, time: .shortened) +
                                 (review.proposals == 0 ? "" : " · \(review.proposals) proposed"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format: "%.1f ms", review.milliseconds)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }.padding(.vertical, 2)
                }
            }
        }
    }

    private func metric(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.formatted()).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ruleRow(_ rule: ImprovementRule, _ count: String) -> some View {
        Button { inspect(rule) } label: {
            HStack {
                Text(rule.definition.before).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").font(.caption2)
                Text(rule.definition.after).fontWeight(.medium)
                Spacer()
                Text(count).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }.lineLimit(1).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var editTrend: some View {
        let now = Date()
        let period = Calendar.current
        let days = (0..<7).reversed().compactMap { period.date(byAdding: .day, value: -$0, to: now) }
        VStack(alignment: .leading, spacing: 10) {
            Text("Last 7 days").font(.callout.weight(.medium))
            HStack(alignment: .bottom) {
                ForEach(days, id: \.self) { date in
                    let totals = data.daily.first(where: { period.isDate($0.id, inSameDayAs: date) })?.counts
                    let n = totals?.observable ?? 0
                    let count = totals?.submittedEdits ?? 0
                    let fraction = min(1, Double(count)/Double(max(1, n)))
                    VStack(spacing: 5) {
                        Text(n == 0 ? "—" : "\(count)/\(n)").font(.caption).monospacedDigit()
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3).fill(.secondary.opacity(0.08)).frame(height: 45)
                            RoundedRectangle(cornerRadius: 3).fill(.teal).frame(height: fraction * 45)
                        }.frame(width: 23)
                        Text(date, format: .dateTime.weekday(.abbreviated)).foregroundStyle(.secondary).font(.caption)
                    }.frame(maxWidth: .infinity)
                }
            }
        }.padding(.vertical, 5)
        ForEach([0,7,30], id: \.self) { start in
            let end = start == 0 ? 7 : start == 7 ? 30 : 90
            let entries = data.daily.filter {
                let age = period.dateComponents([.day], from: $0.id, to: period.startOfDay(for: now)).day ?? 0
                return age >= start && age < end
            }
            let observed = entries.reduce(0) { $0 + $1.counts.observable }
            if observed > 0 {
                let changes = entries.reduce(0) { $0 + $1.counts.submittedEdits }
                LabeledContent(start == 0 ? "Past week" : "\(start) to \(end-1) days ago",
                               value: "\(changes) of \(observed) edited")
            }
        }
    }
}

