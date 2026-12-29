import CleanerKit
import SwiftUI

struct MenuGaugeStrip: View {
    @Environment(LiveGaugeClock.self) private var clock
    var columnCount = 2
    var kinds: [MenuGauge.Kind] = MenuGauge.Kind.panel

    /// A plain grid: a lazy one draws nothing inside the menu bar panel.
    private var rows: [[MenuGauge]] {
        let gauges = MenuGauges.gauges(from: clock.readings, kinds: kinds)
        return stride(from: 0, to: gauges.count, by: columnCount).map {
            Array(gauges[$0..<min($0 + columnCount, gauges.count)])
        }
    }

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(rows, id: \.first?.id) { row in
                GridRow {
                    ForEach(row) { gauge in
                        MenuGaugeCell(gauge: gauge)
                    }
                }
            }
        }
        .onAppear { clock.startWatching() }
        .onDisappear { clock.stopWatching() }
    }
}

private struct MenuGaugeCell: View {
    @Environment(WindowState.self) private var windowState
    let gauge: MenuGauge

    var body: some View {
        if let destination = gauge.destination {
            Button {
                windowState.show(destination)
                MainWindowPresenter.shared.show()
            } label: {
                card
            }
            .buttonStyle(.plain)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                MonoLabel(text: gauge.title, symbol: gauge.symbolName, tint: gauge.id.tint)
                Spacer(minLength: 0)
                if gauge.destination != nil {
                    Image(systemName: "chevron.forward")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            figure

            BlankLine(font: .caption2, alignment: .bottomLeading) {
                if let meter = gauge.meter {
                    GaugeMeterBar(meter: meter, tint: gauge.id.tint)
                } else if case .rates(let received, let sent) = gauge.figure {
                    rateColumns(received, sent) { rate, arrow in
                        HStack(spacing: 2) {
                            Image(systemName: arrow)
                            Text(rate.unit)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.cardFill, in: Brand.compactCard)
        .overlay(Brand.compactCard.strokeBorder(Brand.cardStroke, lineWidth: Brand.hairline))
        .help(gauge.detail ?? "")
        .accessibilityElement(children: .combine)
    }

    private var figureFont: Font { .title3 }

    @ViewBuilder
    private var figure: some View {
        switch gauge.figure {
        case .pending:
            BlankLine(font: figureFont) { EmptyView() }
        case .unreadable:
            BlankLine(font: figureFont) {
                Text(verbatim: AppVersion.unknownMarker)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        case .stated(let text):
            BlankLine(font: figureFont) {
                Text(text)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
        case .rates(let received, let sent):
            BlankLine(font: figureFont) {
                rateColumns(received, sent) { rate, _ in
                    Text(rate.figure)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
            }
        }
    }

    private func rateColumns<Cell: View>(
        _ received: RateText,
        _ sent: RateText,
        @ViewBuilder cell: (RateText, String) -> Cell
    ) -> some View {
        HStack(spacing: 8) {
            cell(received, "arrow.down")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            cell(sent, "arrow.up")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct GaugeMeterBar: View {
    static let thickness: CGFloat = 4

    let meter: GaugeMeter
    var tint: Color = Brand.measuredArc

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.trackFill)
                Capsule()
                    .fill(meter.tint == .attention ? Brand.attention : tint)
                    .frame(width: width(in: geometry.size.width))
            }
        }
        .frame(height: Self.thickness)
    }

    private func width(in width: CGFloat) -> CGFloat {
        meter.fraction > 0 ? max(width * meter.fraction, 3) : 0
    }
}
