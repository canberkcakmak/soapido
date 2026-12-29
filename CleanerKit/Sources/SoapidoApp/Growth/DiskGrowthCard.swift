import AppKit
import CleanerKit
import SwiftUI

struct DiskGrowthCard: View {
    @Environment(DiskGrowthModel.self) private var model

    private static let shownRows = 4

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    MonoLabel(text: L("growth.title"), symbol: "chart.line.uptrend.xyaxis", tint: AppTab.space.tint)
                    Spacer(minLength: 8)
                    periodButton(.day, L("growth.period.day"))
                    periodButton(.week, L("growth.period.week"))
                }
                .frame(height: Brand.cardHeadHeight)
                if let growth = model.growth { answer(growth) } else { waiting }
                Spacer(minLength: 0)
                foot
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func answer(_ growth: DiskGrowth) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(headline(growth))
                .font(.system(size: 17, weight: .semibold))
            Text(L("growth.since", growth.since.formatted(date: .abbreviated, time: .shortened)))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        if growth.grown.isEmpty {
            Text(L("growth.quiet"))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        } else {
            RankedList(entries: Array(growth.grown.prefix(Self.shownRows))) { change in
                .init(
                    title: DiskPlace.name(of: change.path),
                    detail: change.path.displayedFilePath,
                    bytes: change.bytes,
                    figure: "+\(change.bytes.formattedBytes)",
                    action: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: change.path)]) }
                )
            }
        }
        if !growth.shrunk.isEmpty {
            HeroLine(
                label: L("growth.given_back"),
                value: growth.shrunk.reduce(0) { $0 - $1.bytes }.formattedBytes,
                help: growth.shrunk.prefix(Self.shownRows)
                    .map { "\(DiskPlace.name(of: $0.path)) −\((-$0.bytes).formattedBytes)" }
                    .joined(separator: "\n")
            )
        }
    }

    private var waiting: some View {
        Text(!model.hasLoaded ? " " : model.snapshots.isEmpty ? L("growth.none") : L("growth.first"))
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var foot: some View {
        HStack(spacing: 8) {
            if let last = model.lastWeighedAt {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(L("growth.measured", RelativeAge.text(for: last, now: context.date)))
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(model.isWeighing ? L("growth.measuring") : L("growth.measure")) {
                Task { await model.weighNow() }
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.isWeighing ? Color.secondary : Brand.accent)
            .disabled(model.isWeighing)
        }
        .font(.system(size: 11.5))
    }

    private func periodButton(_ period: GrowthPeriod, _ title: String) -> some View {
        let isChosen = model.period == period
        return Button { model.period = period } label: {
            Text(title)
                .font(.system(size: 11.5, weight: isChosen ? .semibold : .regular))
                .foregroundStyle(isChosen ? .primary : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(isChosen ? Brand.rowSelected : .clear, in: Capsule())
                .singleTarget()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func headline(_ growth: DiskGrowth) -> String {
        if growth.filledBytes >= DiskGrowth.notableBytes { return L("growth.filled", growth.filledBytes.formattedBytes) }
        if growth.filledBytes <= -DiskGrowth.notableBytes { return L("growth.emptied", (-growth.filledBytes).formattedBytes) }
        return L("growth.steady")
    }
}
