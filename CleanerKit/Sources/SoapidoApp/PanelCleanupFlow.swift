import CleanerKit
import SwiftUI

struct PanelCleanupFlow: View {
    @Environment(CleanerStore.self) private var store

    var body: some View {
        switch store.cleanupPhase {
        case .idle:
            EmptyView()
        case .review(let plan):
            PanelPlanReview(plan: plan)
        case .running(let progress):
            Card(padding: 12) {
                CleanupProgressView(progress: progress)
            }
        case .finished(let result):
            PanelCleanupResult(result: result)
        }
    }
}

private struct WindowDetailsLink: View {
    var body: some View {
        Button(L("menu.cleanup.details")) { MainWindowPresenter.shared.show() }
            .buttonStyle(.link)
            .font(.caption)
    }
}

private struct PanelPlanReview: View {
    @Environment(CleanerStore.self) private var store
    let plan: RemovalPlan

    @State private var typedConfirmation = ""

    private static let listedEntries = 5

    private var largestEntries: [PlannedRemoval] {
        Array(
            plan.executable
                .sorted { ($0.estimatedBytes ?? 0) > ($1.estimatedBytes ?? 0) }
                .prefix(Self.listedEntries)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(plan.estimatedBytes.formatted)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Brand.accent)
                            .monospacedDigit()
                        Text(L("plan.estimate.label"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    RemovalMethodPicker(plan: plan)
                        .controlSize(.small)

                    if plan.executable.isEmpty {
                        Text(L("plan.empty"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        MonoLabel(
                            text: [L("plan.section.executable"), plan.executable.count.formatted()]
                                .joined(separator: " · "),
                            tint: .secondary,
                            tracking: 0.5
                        )
                        ForEach(largestEntries) { entry in
                            row(entry)
                        }
                    }

                    PlanNotes(plan: plan)
                    WindowDetailsLink()
                }
            }

            TypedConfirmationField(plan: plan, typed: $typedConfirmation)

            HStack(spacing: 8) {
                Button(L("plan.cancel")) { store.closeCleanup() }
                    .buttonStyle(SecondaryCapsuleStyle())
                // Not the default action: Return must not start a removal.
                Button {
                    Task { await store.confirmCleanup() }
                } label: {
                    Text(L("plan.confirm")).frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryCapsuleStyle())
                .disabled(!plan.isConfirmable(typed: typedConfirmation))
            }
        }
    }

    private func row(_ entry: PlannedRemoval) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(entry.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if entry.risk == .locked {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(entry.risk.tint)
                    }
                }
                if case .run(let label) = entry.action {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 6)
            Text(entry.formattedEstimate)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .font(.caption)
    }
}

private struct PanelCleanupResult: View {
    @Environment(CleanerStore.self) private var store
    let result: RemovalRunResult

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    CleanupGain(result: result)
                    Text(L("result.summary", result.removedCount, result.skippedCount, result.failedCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    WindowDetailsLink()
                }
            }

            HStack(spacing: 8) {
                OpenTrashButton(result: result)
                    .buttonStyle(SecondaryCapsuleStyle())
                Button {
                    store.closeCleanup()
                } label: {
                    Text(L("result.close")).frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryCapsuleStyle())
            }
        }
    }
}
