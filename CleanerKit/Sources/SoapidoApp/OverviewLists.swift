import CleanerKit
import SwiftUI

struct RankedList<Entry: Identifiable>: View {
    struct Row {
        let title: String
        let detail: String
        let bytes: Int64
        let figure: String
        let action: () -> Void
    }

    let entries: [Entry]
    let row: (Entry) -> Row

    var body: some View {
        let rows = entries.map(row)
        let largest = max(rows.map(\.bytes).max() ?? 0, 1)
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider().opacity(Brand.quietRuleOpacity) }
                Button(action: row.action) { line(row, largest: largest).singleTarget() }
                    .buttonStyle(.plain)
            }
        }
    }

    private func line(_ row: Row, largest: Int64) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(row.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Meter(fraction: Double(row.bytes) / Double(largest), tint: Brand.measuredArc, height: 4)
                .frame(width: Brand.listMeterWidth)
            Text(row.figure)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .frame(width: Brand.listFigureWidth, alignment: .trailing)
        }
        .padding(.vertical, 9)
    }
}

struct FindingsCard: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState

    var body: some View {
        let categories = store.largestCategories
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardHead(label: MonoLabel(text: L("overview.findings.title"), symbol: AppTab.cleanup.symbolName, tint: AppTab.cleanup.tint), chips: [])
                if categories.isEmpty {
                    Text(store.isScanning ? L("ui.scanning") : L("ui.no_scan_yet"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    RankedList(entries: categories) { category in
                        .init(
                            title: category.title,
                            detail: ScanModule(rawValue: category.moduleID)?.title ?? "",
                            bytes: category.size.bytes,
                            figure: category.size.formatted,
                            action: { windowState.open(moduleID: category.moduleID, groupID: category.id) }
                        )
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}
