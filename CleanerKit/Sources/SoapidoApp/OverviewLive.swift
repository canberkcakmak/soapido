import CleanerKit
import SwiftUI

struct LiveStrip: View {
    @Environment(LiveGaugeClock.self) private var clock
    @Environment(NetworkModel.self) private var network
    @Environment(WindowState.self) private var windowState

    private static let kinds: [MenuGauge.Kind] = [.processor, .graphics, .battery]

    var body: some View {
        let gauges = MenuGauges.gauges(from: clock.readings, kinds: Self.kinds)
        HStack(spacing: 0) {
            ForEach(gauges) { gauge in
                cell(MonoLabel(text: gauge.title, symbol: gauge.symbolName, tint: .secondary), figure: gauge.shortFigure, opens: .memory)
                    .help(gauge.detail ?? "")
                Divider().opacity(Brand.quietRuleOpacity)
            }
            cell(
                MonoLabel(text: AppTab.network.title, symbol: AppTab.network.symbolName, tint: .secondary),
                figure: network.hasSample ? RateText.pair(inbound: network.rateIn, outbound: network.rateOut) : " ",
                opens: .network
            )
        }
        .fixedSize(horizontal: false, vertical: true)
        .cardSurface()
        .watchesWhileVisible(start: clock.startWatching, stop: clock.stopWatching)
        .watchesWhileVisible(start: network.startWatching, stop: network.stopWatching)
    }

    private func cell(_ label: MonoLabel, figure: String, opens tab: AppTab) -> some View {
        Button {
            windowState.show(.screen(.tab(tab)))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                label
                Text(figure)
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, Brand.cardInset)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .singleTarget()
        }
        .buttonStyle(.plain)
    }
}

private extension MenuGauge {
    var shortFigure: String {
        switch figure {
        case .pending: return " "
        case .unreadable: return AppVersion.unknownMarker
        case .stated(let text): return text
        case .rates(let received, let sent): return "↓ \(received.text)  ↑ \(sent.text)"
        }
    }
}
