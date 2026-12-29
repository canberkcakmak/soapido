import CleanerKit
import SwiftUI

struct GroupCard: View {
    @Environment(CleanerStore.self) private var store
    @Environment(\.tabTint) private var tabTint
    @Environment(\.groupDetail) private var groupDetail
    let module: CleanerStore.Module
    let group: CleanerStore.Group
    var startsOpen = false

    @State private var isExpandedByHand: Bool?

    private var isExpanded: Bool {
        guard groupDetail == nil else { return false }
        return isExpandedByHand ?? (startsOpen || group.selectedBytes.bytes > 0)
    }

    private var reference: GroupReference { GroupReference(moduleID: module.id, groupID: group.id) }
    private var isShownInDetail: Bool { groupDetail?.shown == reference }

    private var selectableItems: [CleanupItem] {
        group.items.filter { store.canSelect($0) }
    }

    private var selection: GroupSelection {
        GroupSelection(
            selected: selectableItems.filter { store.isSelected($0) }.count,
            of: selectableItems.count
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if isExpanded {
                Divider().padding(.horizontal, Brand.cardInset)
                GroupItemsList(module: module, group: group)
            }
        }
        .background(Brand.cardFill, in: Brand.card)
        .overlay(Brand.card.strokeBorder(isShownInDetail ? tabTint : Brand.cardStroke, lineWidth: Brand.hairline))
        .onAppear { if startsOpen { isExpandedByHand = true } }
        .onChange(of: startsOpen) { _, opens in if opens { isExpandedByHand = true } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if !selectableItems.isEmpty {
                GroupCheckbox(
                    selection: selection,
                    accessibilityLabel: L("ui.select_group.named", group.title)
                ) { isSelected in
                    store.setSelection(isSelected, for: group.items)
                }
                .frame(width: Brand.markWidth, height: Brand.markWidth)
            } else if let first = group.items.first {
                Image(systemName: first.risk.symbolName)
                    .foregroundStyle(.secondary)
                    .frame(width: Brand.markWidth)
                    .accessibilityHidden(true)
            }

            Button {
                if let groupDetail {
                    groupDetail.toggle(reference)
                } else {
                    withAnimation(Brand.snap) { isExpandedByHand = !isExpanded }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: GroupSymbol.name(for: group.id))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(tabTint)
                        .frame(width: 26)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.title)
                            .font(.callout.weight(.semibold))
                        Text(L("ui.item_count", group.items.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if group.totalBytes.bytes > 0 {
                        Text(group.totalBytes.formatted)
                            .font(.callout.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? Brand.disclosureTurn : 0))
                }
                .singleTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("ui.group.disclose", group.title))
        }
        .padding(.horizontal, Brand.cardInset)
        .padding(.vertical, 14)
    }
}
