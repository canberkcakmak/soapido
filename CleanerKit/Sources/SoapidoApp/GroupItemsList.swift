import CleanerKit
import SwiftUI

struct GroupItemsList: View {
    @Environment(CleanerStore.self) private var store
    let module: CleanerStore.Module
    let group: CleanerStore.Group

    @State private var showsSmallRows = false

    var body: some View {
        LazyVStack(spacing: 2) {
            let shared = sharedLimitation
            let warning = SharedWarning.text(of: group.items)
            let rows = FoldedRows(sortedItems, folds: AppTab.tab(of: module.id) == .cleanup)
            if let warning {
                Text(warning)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            }
            ForEach(Array(rows.listed.enumerated()), id: \.element.id) { index, item in
                if separatesRows && index > 0 {
                    Divider().padding(.horizontal, 12)
                }
                row(for: item, sharedWarning: warning, statesItsOwnLimitation: shared == nil)
            }
            if !rows.small.isEmpty {
                FoldedRowsLine(items: rows.small, isOpen: $showsSmallRows)
                if showsSmallRows {
                    ForEach(rows.small) { row(for: $0, sharedWarning: warning, statesItsOwnLimitation: true) }
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)

        if let sharedLimitation {
            Divider().padding(.horizontal, 14)
            Label(sharedLimitation, systemImage: "minus.circle")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func row(for item: CleanupItem, sharedWarning: String?, statesItsOwnLimitation: Bool) -> some View {
        if case .signal = item.method {
            ProcessRow(item: item)
        } else {
            switch module.dimension {
            case .disk, .memory:
                CleanupRow(
                    item: item,
                    isSelected: store.isSelected(item),
                    isUnlocked: store.isUnlocked(item),
                    isWarningSaidAbove: SharedWarning.canShare(item) && item.displayedWarning == sharedWarning,
                    onToggle: { store.toggle(item) },
                    onUnlock: { store.unlock(item) }
                )
            case .startup:
                StartupItemRow(
                    item: item,
                    isUnlocked: store.isUnlocked(item),
                    onUnlock: { store.unlock(item) }
                )
            case .security:
                SecurityFindingRow(item: item, showsLimitation: statesItsOwnLimitation)
            }
        }
    }

    private var separatesRows: Bool {
        switch module.dimension {
        case .disk, .memory: return false
        case .startup, .security: return true
        }
    }

    private var sharedLimitation: String? {
        guard module.dimension == .security else { return nil }
        return SecurityFinding.sharedLimitation(of: group.items)
    }

    private var sortedItems: [CleanupItem] {
        group.items.sorted { left, right in
            if left.risk.isSelectable != right.risk.isSelectable {
                return left.risk.isSelectable
            }
            guard module.dimension.measuresBytes else {
                return left.title.localizedStandardCompare(right.title) == .orderedAscending
            }
            return (left.displayedEstimateBytes ?? -1) > (right.displayedEstimateBytes ?? -1)
        }
    }
}
