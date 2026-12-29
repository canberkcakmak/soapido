import CleanerKit
import SwiftUI

struct ModuleSummaryStrip: View {
    @Environment(CleanerStore.self) private var store
    let module: CleanerStore.Module

    var body: some View {
        summaryStrip
    }

    @ViewBuilder
    private var summaryStrip: some View {
        switch store.summary(of: module) {
        case .bytes(let summary): byteSummary(summary)
        case .counts(let summary): countSummary(summary)
        case .notMeasured: unmeasuredSummary
        case .none: EmptyView()
        }
    }

    private var unmeasuredSummary: some View {
        HStack(spacing: 12) {
            if let reason = module.blockedReason {
                Text(reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                RunningCount(module: module)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            freeSpaceColumn
        }
        .padding(20)
        .frame(minHeight: 87)
        .cardSurface()
    }

    private func countSummary(_ summary: ModuleCountSummary) -> some View {
        HStack(spacing: 20) {
            ForEach(Array(summary.figures.enumerated()), id: \.element.id) { index, figure in
                if index > 0 { Divider().frame(height: 34) }
                countFigure(figure)
            }
            Spacer()
        }
        .padding(20)
        .cardSurface()
    }

    private func countFigure(_ figure: CountFigure) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(figure.value.formatted())
                .font(.system(size: Brand.figureSize, weight: .semibold))
                .foregroundStyle(figure.isAccented ? Brand.accent : .primary)
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(figure.label)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func byteSummary(_ summary: ModuleByteSummary) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.selected.formatted)
                    .font(.system(size: Brand.figureSize, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                    .contentTransition(.numericText())
                Text(L("ui.selected"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Divider().frame(height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.found.formatted)
                    .font(.system(size: Brand.figureSize, weight: .semibold))
                Text(L("ui.found_total"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if summary.elsewhere.bytes > 0 {
                Divider().frame(height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.elsewhere.formatted)
                        .font(.system(size: Brand.figureSize, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(L("ui.other_volumes"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .help(L("ui.other_volumes.detail"))
            }

            Spacer()

            freeSpaceColumn
        }
        .padding(20)
        .cardSurface()
    }

    @ViewBuilder
    private var freeSpaceColumn: some View {
        if module.dimension == .disk, let available = store.availableBytes {
            VStack(alignment: .trailing, spacing: 2) {
                Text(available.formattedBytes)
                    .font(.title3.weight(.medium))
                Text(L("ui.free_now"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
