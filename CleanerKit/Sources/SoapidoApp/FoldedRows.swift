import CleanerKit
import SwiftUI

struct FoldedRows {
    static let smallBytes: Int64 = 50_000_000
    static let fewest = 4

    let listed: [CleanupItem]
    let small: [CleanupItem]

    init(_ items: [CleanupItem], folds: Bool) {
        let small = folds ? items.filter(Self.isSmall) : []
        let folds = small.count >= Self.fewest && small.count < items.count
        listed = folds ? items.filter { !Self.isSmall($0) } : items
        self.small = folds ? small : []
    }

    private static func isSmall(_ item: CleanupItem) -> Bool {
        guard item.risk.isSelectable, item.risk != .locked, !item.isPartialMeasurement,
              let bytes = item.displayedEstimateBytes
        else { return false }
        return bytes < smallBytes
    }
}

enum SharedWarning {
    static let fewest = 4

    static func text(of items: [CleanupItem]) -> String? {
        let warnings = items.filter(canShare).compactMap(\.displayedWarning)
        let counts = Dictionary(grouping: warnings, by: { $0 }).mapValues(\.count)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }.flatMap { $0.value >= fewest ? $0.key : nil }
    }

    static func canShare(_ item: CleanupItem) -> Bool { item.risk == .off }
}

struct FoldedRowsLine: View {
    @Environment(CleanerStore.self) private var store
    let items: [CleanupItem]
    @Binding var isOpen: Bool

    private var selectable: [CleanupItem] { items.filter { store.canSelect($0) } }

    private var title: String { L("ui.small_rows", items.count, items.estimateTotal.formatted) }

    var body: some View {
        HStack(spacing: 12) {
            GroupCheckbox(
                selection: GroupSelection(
                    selected: selectable.filter { store.isSelected($0) }.count, of: selectable.count
                ),
                accessibilityLabel: L("ui.select_group.named", title)
            ) { isSelected in
                store.setSelection(isSelected, for: items)
            }
            .frame(width: 16, height: 16)

            Button {
                withAnimation(Brand.snap) { isOpen.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Text(title)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? Brand.disclosureTurn : 0))
                        .frame(width: 16, height: 16)
                }
                .singleTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("ui.group.disclose", title))
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 12)
    }
}
