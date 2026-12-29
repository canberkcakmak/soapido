import CleanerKit
import SwiftUI

struct CleanupRow: View {
    let item: CleanupItem
    let isSelected: Bool
    let isUnlocked: Bool
    var isWarningSaidAbove = false
    let onToggle: () -> Void
    let onUnlock: () -> Void

    @State private var isShowingDetail = false

    private var hasDetailToAskFor: Bool {
        item.displayedWarning != nil && !item.risk.requiresWarning && !isWarningSaidAbove
    }

    private var isLockedShut: Bool { item.risk == .locked && !isUnlocked }
    private var plannedAction: PlannedAction { RemovalPlanner.action(for: item) }
    private var isExecutable: Bool { item.risk.isSelectable && plannedAction.isExecutable }
    private var canToggle: Bool { isExecutable && !isLockedShut }
    private var unexecutableReason: String? {
        guard item.risk.isSelectable, !isExecutable, item.unmetPreconditions.isEmpty else { return nil }
        return plannedAction.label
    }

    @ViewBuilder
    private var mark: some View {
        if item.risk.isSelectable && !isExecutable {
            Image(systemName: "minus.circle")
                .foregroundStyle(.secondary)
                .help(plannedAction.label)
                .accessibilityHidden(true)
        } else {
            Image(systemName: item.risk.symbolName)
                .foregroundStyle(isLockedShut ? AnyShapeStyle(item.risk.tint) : AnyShapeStyle(.secondary))
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if canToggle {
                Toggle(isOn: Binding(get: { isSelected }, set: { _ in onToggle() })) {
                    EmptyView()
                }
                .toggleStyle(.checkbox)
                .labelsHidden()
                // Without a label VoiceOver reads only "checkbox".
                .accessibilityLabel(item.title)
            } else {
                mark.frame(width: 16)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .lineLimit(item.risk.isSelectable ? 2 : nil)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.risk == .locked && !isLockedShut {
                        Image(systemName: "lock.open.fill")
                            .font(.caption2)
                            .foregroundStyle(item.risk.tint)
                    }
                }

                if let lastUsedAt = item.lastUsedAt {
                    Text(L("ui.row.last_used", RelativeAge.text(for: lastUsedAt)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let warning = item.displayedWarning, !isWarningSaidAbove,
                   item.risk.requiresWarning || isShowingDetail {
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(item.risk.requiresWarning ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let unexecutableReason {
                    Label(unexecutableReason, systemImage: "minus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isLockedShut && isExecutable {
                    Button(action: onUnlock) {
                        Label(L("ui.locked.unlock"), systemImage: "lock.open")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(item.risk.tint)
                    .help(L("ui.locked.help"))
                    .padding(.top, 2)
                }

                // Identified by position: two conditions can be worded alike.
                ForEach(item.unmetPreconditions.indices, id: \.self) { index in
                    Label(item.unmetPreconditions[index].statement, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(Brand.attention)
                }
            }

            Spacer(minLength: 12)

            if item.risk.isSelectable {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(item.formattedEstimate)
                        .monospacedDigit()
                    if item.isPartialMeasurement {
                        Text(L("ui.partial_measurement"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if item.evidence < .strong {
                        Text(item.evidence.label)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            if hasDetailToAskFor {
                Button {
                    withAnimation(Brand.snap) { isShowingDetail.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(isShowingDetail ? Brand.disclosureTurn : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .singleTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("ui.row.detail"))
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 12)
        .background(
            isSelected ? Brand.accentSelected : .clear,
            in: Brand.control
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard canToggle else { return }
            onToggle()
        }
    }
}
