import CleanerKit
import SwiftUI

struct MaintenanceTabView: View {
    @Environment(MaintenanceModel.self) private var model

    var body: some View {
        TabScaffold(tab: .maintenance, modules: []) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(model.ordered.enumerated()), id: \.element) { index, task in
                        if index > 0 {
                            Divider().opacity(Brand.quietRuleOpacity)
                        }
                        MaintenanceRow(task: task)
                    }
                }
                .padding(.horizontal, Brand.cardInset)
                .padding(.vertical, 4)
                .cardSurface()
                .pageContent()
            }
        } footer: {
            footer
        }
    }

    private var footer: some View {
        let selected = model.ordered.filter(model.isSelected)
        return HStack(spacing: 12) {
            if model.isRunning {
                Text(runningLine(of: selected))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            } else if let lastRun = model.lastRun {
                Text(L("maintenance.last_run", RelativeAge.text(for: lastRun)))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if selected.contains(where: \.needsAdministrator) && !model.isRunning {
                Label(L("maintenance.admin_note"), systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                model.start()
            } label: {
                Text(L("maintenance.start", selected.count))
                    .frame(minWidth: 140)
            }
            .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
            .disabled(model.isRunning || selected.isEmpty)
        }
        .padding(.horizontal, Brand.pageInset)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func runningLine(of selected: [MaintenanceTask]) -> String {
        let progress = L("maintenance.progress", model.completedCount, selected.count)
        let current = selected.first(where: model.running.contains)?.title
        return [progress, current].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct MaintenanceRow: View {
    @Environment(MaintenanceModel.self) private var model
    let task: MaintenanceTask

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle(task.title, isOn: Binding(
                get: { model.isSelected(task) },
                set: { model.setSelected($0, task) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(model.isRunning)
            .allowsHitTesting(false)

            Image(systemName: task.symbolName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(AppTab.maintenance.tint)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(task.title).font(.callout.weight(.semibold))
                    if task.needsAdministrator {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help(L("maintenance.admin_note"))
                    }
                }
                Text(task.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let outcome = model.outcomes[task] {
                    OutcomeLine(outcome: outcome)
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !model.isRunning else { return }
            model.setSelected(!model.isSelected(task), task)
        }
    }
}

private struct OutcomeLine: View {
    let outcome: MaintenanceOutcome

    var body: some View {
        switch outcome {
        case .done(let detail):
            Label(detail ?? L("maintenance.outcome.done"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Brand.accent)
                .font(.caption)
        case .skipped(let reason):
            Label(reason, systemImage: "minus.circle")
                .foregroundStyle(.secondary)
                .font(.caption)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(Brand.failure)
                .font(.caption)
        }
    }
}
