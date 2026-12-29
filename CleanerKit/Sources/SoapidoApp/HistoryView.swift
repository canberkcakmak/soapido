import AppKit
import CleanerKit
import SwiftUI

struct HistoryView: View {
    @Environment(CleanerStore.self) private var store
    @State private var days: [RemovalDay] = []
    @State private var reliefs: [ReliefRecord] = []

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("history.title"), subtitle: L("history.purpose"))
            page
        }
        .background(Brand.windowBackground)
        .navigationTitle(AppInfo.name)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if days.isEmpty && reliefs.isEmpty {
                    ContentUnavailableView {
                        Label(L("history.empty.title"), systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text(L("history.empty.body"))
                    }
                    .padding(.top, 60)
                } else {
                    if !days.isEmpty { summary }
                    if !reliefs.isEmpty { ReliefHistoryCard(records: reliefs) }
                    VStack(spacing: 12) {
                        ForEach(days) { day in
                            HistoryDayCard(day: day)
                        }
                    }
                }
            }
            .pageContent()
        }
        .onAppear(perform: reload)
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in reload() }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            LifetimeCard(totals: store.removalTotals)
            Text(L("history.estimate"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reload() {
        days = RemovalLog.default.history()
        reliefs = store.relief.records()
        Task { await store.reloadRemovalTotals() }
    }
}

private struct ReliefHistoryCard: View {
    private static let listed = 10
    let records: [ReliefRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MonoLabel(text: L("history.relief.title"), symbol: "memorychip", tint: MenuGauge.Kind.memory.tint)
                .padding(.horizontal, Brand.cardInset)
                .padding(.vertical, 14)
            ForEach(Array(records.prefix(Self.listed).enumerated()), id: \.offset) { _, record in
                Divider().opacity(Brand.quietRuleOpacity).padding(.horizontal, Brand.cardInset)
                row(record)
            }
        }
        .cardSurface()
    }

    private func row(_ record: ReliefRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.closed.map(\.name).joined(separator: ", "))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(record.closed.map { "\($0.name) · \($0.bytes.formattedBytes)" }.joined(separator: "\n"))
                Text([
                    record.timestamp.formatted(date: .abbreviated, time: .shortened),
                    L(
                        "history.relief.change",
                        L("gauge.percent", MenuGauges.percentage(record.before.usedFraction)),
                        L("gauge.percent", MenuGauges.percentage(record.after.usedFraction)),
                        record.before.spilledBytes.formattedBytes,
                        record.after.spilledBytes.formattedBytes
                    ),
                ].joined(separator: MonoFoot.separator))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Text(max(record.freedBytes, 0).formattedBytes)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, Brand.cardInset)
    }
}

private struct HistoryDayCard: View {
    let day: RemovalDay

    @State private var isExpandedByHand: Bool?

    private var isExpanded: Bool { isExpandedByHand ?? isToday }

    private var isToday: Bool { Calendar.current.isDateInToday(day.date) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded {
                Divider().padding(.horizontal, Brand.cardInset)
                VStack(spacing: 2) {
                    ForEach(Array(day.records.enumerated()), id: \.offset) { _, record in
                        HistoryRow(record: record)
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
            }
        }
        .cardSurface()
    }

    private var header: some View {
        Button {
            withAnimation(Brand.snap) { isExpandedByHand = !isExpanded }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(day.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.callout.weight(.semibold))
                    Text(L("ui.item_count", day.records.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(day.allocatedBytes.formattedBytes)
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? Brand.disclosureTurn : 0))
            }
            .padding(.horizontal, Brand.cardInset)
                .padding(.vertical, 14)
            .singleTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            L("ui.group.disclose", day.date.formatted(date: .abbreviated, time: .omitted))
        )
    }
}

private struct HistoryRow: View {
    let record: RemovalRecord

    private var recoverable: URL? {
        guard let url = record.trashedURL,
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.path.displayedFilePath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(record.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)

            if recoverable != nil {
                Button(L("history.reveal")) {
                    if let url = recoverable {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .controlSize(.small)
            }

            Text(record.allocatedBytes.formattedBytes)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
    }
}
