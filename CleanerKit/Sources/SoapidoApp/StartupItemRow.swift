import CleanerKit
import SwiftUI

struct StartupFact: Identifiable, Equatable {
    let id: String
    let label: String?
    let value: String
}

struct StartupRowFacts: Equatable {
    let runs: CleanupDetail?
    let strip: [StartupFact]
    let rest: [CleanupDetail]

    private static let runsID = "runs"
    private static let stripIDs = ["when", "first-seen"]
    private static let selfEvidentIDs: Set<String> = ["when"]
    private static let stateID = "state"

    static func of(_ details: [CleanupDetail], hasSwitch: Bool) -> StartupRowFacts {
        let kept = hasSwitch ? details.filter { $0.id != stateID } : details
        return StartupRowFacts(
            runs: kept.first { $0.id == runsID },
            strip: stripIDs.compactMap { id in
                kept.first { $0.id == id }.map {
                    StartupFact(
                        id: $0.id,
                        label: selfEvidentIDs.contains($0.id) ? nil : $0.label,
                        value: $0.value
                    )
                }
            },
            rest: kept.filter { $0.id != runsID && !stripIDs.contains($0.id) }
        )
    }
}

struct StartupItemRow: View {
    @Environment(CleanerStore.self) private var store
    let item: CleanupItem
    let isUnlocked: Bool
    let onUnlock: () -> Void

    private var control: StartupControl? { store.startupControl(of: item) }
    private var isLockedShut: Bool { item.risk == .locked && !isUnlocked }
    private var isBusy: Bool { store.isStartupBusy(item) }

    private var isSpent: Bool {
        guard let control else { return false }
        return control.isOn && !control.canSwitchOff
    }

    private var hasSwitch: Bool { control != nil && !isLockedShut && !isSpent }

    private var facts: StartupRowFacts {
        StartupRowFacts.of(item.details, hasSwitch: control != nil)
    }

    private var displayedState: String? {
        if isSpent { return L("startup.state.on") }
        guard item.risk == .info else { return nil }
        return item.details.first(where: { $0.id == "state" })?.value
    }

    private var reason: String? {
        if isSpent { return L("startup.reason.apple") }
        return item.method.notRemovableReason
    }

    var body: some View {
        let facts = self.facts
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                title
                if let runs = facts.runs { command(runs) }
                if !facts.strip.isEmpty { strip(facts.strip) }
                if !facts.rest.isEmpty { pairs(facts.rest) }
                explanations
            }

            Spacer(minLength: 12)

            trailing
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 12)
    }

    private var title: some View {
        HStack(spacing: 6) {
            if item.risk == .locked {
                Image(systemName: isLockedShut ? "lock.fill" : "lock.open.fill")
                    .font(.caption)
                    .foregroundStyle(item.risk.tint)
            } else if item.risk == .info {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Text(item.title)
                .font(.callout.weight(.medium))
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func command(_ runs: CleanupDetail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(runs.label)
                .foregroundStyle(.tertiary)
            Text(runs.value)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .font(.caption)
    }

    private func strip(_ facts: [StartupFact]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                if index > 0 {
                    Circle()
                        .fill(.quaternary)
                        .frame(width: 2.5, height: 2.5)
                }
                HStack(spacing: 5) {
                    if let label = fact.label {
                        Text(label).foregroundStyle(.tertiary)
                    }
                    Text(fact.value).foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
    }

    private func pairs(_ details: [CleanupDetail]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(details) { detail in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(detail.label)
                        .foregroundStyle(.tertiary)
                        .frame(width: 116, alignment: .leading)
                    Text(detail.value)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.caption)
            }
        }
    }

    @ViewBuilder
    private var explanations: some View {
        if let warning = item.displayedWarning {
            Text(warning)
                .font(.caption)
                .foregroundStyle(item.risk.requiresWarning ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let reason {
            Label(reason, systemImage: "minus.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let failure = store.startupError(for: item) {
            Label(failure, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(Brand.attention)
                .fixedSize(horizontal: false, vertical: true)
        }

        if isLockedShut && control != nil {
            Button(action: onUnlock) {
                Label(L("ui.locked.unlock"), systemImage: "lock.open")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(item.risk.tint)
            .help(L("ui.locked.help"))
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let control, hasSwitch {
            VStack(alignment: .trailing, spacing: 3) {
                Toggle(
                    isOn: Binding(
                        get: { control.isOn },
                        set: { store.setStartupOn($0, for: item) }
                    )
                ) {
                    EmptyView()
                }
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(Brand.accent)
                .disabled(isBusy)
                .accessibilityLabel(L("startup.switch.accessibility", item.title))

                Text(control.isOn ? L("startup.state.on") : L("startup.state.off"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        } else if let state = displayedState {
            Text(state)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
