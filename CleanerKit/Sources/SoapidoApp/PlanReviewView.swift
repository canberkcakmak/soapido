import CleanerKit
import SwiftUI

struct PlanReviewView: View {
    @Environment(CleanerStore.self) private var store
    let plan: RemovalPlan

    @State private var typedConfirmation = ""

    private var blocked: [PlannedRemoval] {
        plan.entries.filter { if case .blocked = $0.action { return true } else { return false } }
    }

    private var unavailable: [PlannedRemoval] {
        plan.entries.filter { entry in
            switch entry.action {
            case .unavailableInThisVersion, .notRemovable: return true
            case .trash, .delete, .run, .blocked: return false
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("plan.title")).font(.title2.weight(.semibold))
                Text(L("plan.subtitle")).foregroundStyle(.secondary)
            }

            RemovalMethodPicker(plan: plan)

            summary

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if plan.executable.isEmpty {
                        Text(L("plan.empty"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    PlanSection(title: L("plan.section.executable"), entries: plan.executable)
                    PlanSection(title: L("plan.section.blocked"), entries: blocked)
                    PlanSection(title: L("plan.section.unavailable"), entries: unavailable)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            footer
        }
    }

    private var summary: some View {
        CleanupCard {
            Text(plan.estimatedBytes.formatted)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Brand.accent)
                .monospacedDigit()
            Text(L("plan.estimate.label"))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(L("plan.estimate.caption"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            PlanNotes(plan: plan)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            TypedConfirmationField(plan: plan, typed: $typedConfirmation)

            HStack(spacing: 10) {
                Spacer()
                Button(L("plan.cancel")) { store.closeCleanup() }
                    .keyboardShortcut(.cancelAction)
                // Not the default action: Return must not start a removal.
                Button(L("plan.confirm")) {
                    Task { await store.confirmCleanup() }
                }
                .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
                .disabled(!plan.isConfirmable(typed: typedConfirmation))
            }
            .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
        }
    }
}

private struct PlanSection: View {
    let title: String
    let entries: [PlannedRemoval]

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(entries) { entry in
                    PlanRow(entry: entry)
                }
            }
            .padding(.bottom, 4)
        }
    }
}

private struct PlanRow: View {
    let entry: PlannedRemoval

    private var isBlocked: Bool {
        if case .blocked = entry.action { return true }
        return false
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if entry.isExecutable {
                Text(entry.action.label)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Brand.accentWash, in: Capsule())
                    .foregroundStyle(Brand.accent)
                    .frame(width: 140, alignment: .leading)
            } else {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.title)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if entry.risk == .locked {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(entry.risk.tint)
                    }
                }

                if let path = entry.paths.first {
                    HStack(spacing: 6) {
                        Text(path.path.displayedFilePath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if entry.paths.count > 1 {
                            Text(L("plan.path_count", entry.paths.count))
                        }
                    }
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                }

                if entry.isExecutable {
                    Text(entry.reversibility.label)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else if !isBlocked {
                    Text(entry.action.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let warning = entry.warning {
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(entry.risk.requiresWarning ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Identified by position: two conditions can be worded alike.
                ForEach(entry.unmetPreconditions.indices, id: \.self) { index in
                    Label(entry.unmetPreconditions[index].statement, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(Brand.attention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.formattedEstimate)
                    .monospacedDigit()
                    .foregroundStyle(entry.isExecutable ? .primary : .secondary)
                if entry.isPartialMeasurement {
                    Text(L("ui.partial_measurement"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}
