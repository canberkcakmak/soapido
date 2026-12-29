import CleanerKit
import SwiftUI

struct StatusGrid: View {
    @Environment(LiveGaugeClock.self) private var clock

    private var gauges: [MenuGauge] {
        MenuGauges.gauges(from: clock.readings, kinds: MenuGauge.Kind.allCases)
    }

    private func gauge(_ kind: MenuGauge.Kind) -> MenuGauge? {
        gauges.first { $0.id == kind }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MachineLine()
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    cell(.memory)
                    cell(.processor)
                    cell(.graphics)
                }
                GridRow {
                    cell(.disk)
                    cell(.network)
                    cell(.battery)
                }
            }
        }
        .watchesWhileVisible(start: clock.startWatching, stop: clock.stopWatching)
    }

    @ViewBuilder
    private func cell(_ kind: MenuGauge.Kind) -> some View {
        if let gauge = gauge(kind) {
            GaugeCard(gauge: gauge, history: clock.history[kind] ?? [])
        } else {
            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
        }
    }
}

struct GaugeCard: View {
    let gauge: MenuGauge
    let history: [Double]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                CardHead(
                    label: MonoLabel(text: gauge.title, symbol: gauge.symbolName, tint: gauge.id.tint),
                    chips: [gauge.chip].compactMap { $0 }
                )
                HStack(alignment: .bottom, spacing: 12) {
                    figure
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    chart
                        .frame(minWidth: 40, maxWidth: 140)
                        .frame(height: 30)
                }
                MonoFoot(text: foot)
            }
            .allowsHitTesting(false)
        }
        .help(gauge.detail ?? "")
    }

    private var figure: Figure {
        switch gauge.figure {
        case .pending: return Figure(value: " ")
        case .unreadable: return Figure(value: AppVersion.unknownMarker)
        case .stated(let text): return Figure(value: text)
        case .rates(let received, _): return Figure(value: received.figure, unit: received.unit)
        }
    }

    private var foot: String {
        if case .rates(_, let sent) = gauge.figure { return "↑ \(sent.text)" }
        return gauge.detail ?? " "
    }

    @ViewBuilder
    private var chart: some View {
        switch gauge.id {
        case .processor:
            SparkBars(values: history, tint: gauge.id.tint)
        case .graphics, .network:
            SparkLine(values: history, tint: gauge.id.tint, filled: false)
        case .memory:
            SparkLine(values: history, tint: gauge.id.tint, filled: true)
        case .disk, .battery:
            VStack {
                Spacer()
                Meter(fraction: gauge.meter?.fraction ?? 0, tint: gauge.id.tint)
            }
        }
    }
}

private struct SystemFactsReaderKey: EnvironmentKey {
    static let defaultValue: @Sendable () -> SystemFacts = { SystemFacts.current() }
}

extension EnvironmentValues {
    var systemFacts: @Sendable () -> SystemFacts {
        get { self[SystemFactsReaderKey.self] }
        set { self[SystemFactsReaderKey.self] = newValue }
    }
}

private struct MachineLine: View {
    @Environment(\.systemFacts) private var readFacts
    @State private var readOnAppear: SystemFacts?

    var body: some View {
        let facts = readOnAppear ?? readFacts()
        CardHead(
            label: MonoLabel(text: L("status.machine"), symbol: "desktopcomputer", tint: Brand.labelGreen),
            chips: [
                "\(DurationText.interval(facts.uptime)) \(L("status.uptime.unit"))",
                facts.chip,
                facts.memoryBytes.installedMemoryText,
                "macOS \(facts.systemVersion)",
            ].compactMap { $0 }
        )
        .onAppear { readOnAppear = readFacts() }
    }
}

struct SparkBars: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        Bars(values: values).fill(tint)
    }

    /// One shape for all bars: a view per bar would be laid out again every second.
    private struct Bars: Shape {
        let values: [Double]
        private static let gap: CGFloat = 2
        private static let shortest: CGFloat = 2

        func path(in rect: CGRect) -> Path {
            let slot = rect.width / CGFloat(max(values.count, LiveGaugeClock.historyLength / 3))
            let width = max(slot - Self.gap, 1)
            var path = Path()
            for (place, value) in values.reversed().enumerated() {
                let height = max(rect.height * min(value, 1), Self.shortest)
                path.addRect(CGRect(
                    x: rect.maxX - slot * CGFloat(place) - (slot + width) / 2,
                    y: rect.maxY - height,
                    width: width,
                    height: height
                ))
            }
            return path
        }
    }
}

struct SparkLine: View {
    let values: [Double]
    let tint: Color
    let filled: Bool

    var body: some View {
        GeometryReader { geometry in
            let top = max(values.max() ?? 1, values.allSatisfy { $0 <= 1 } ? 1 : 0.0001)
            let step = geometry.size.width / CGFloat(max(values.count - 1, 1))
            let start: CGFloat = 0
            let points = values.enumerated().map { index, value in
                CGPoint(
                    x: start + step * CGFloat(index),
                    y: geometry.size.height * (1 - CGFloat(min(value / top, 1)) * 0.9) - 1
                )
            }
            ZStack {
                if filled, let first = points.first, let last = points.last {
                    Path { path in
                        path.move(to: CGPoint(x: first.x, y: geometry.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: last.x, y: geometry.size.height))
                        path.closeSubpath()
                    }
                    .fill(Brand.chartFill(tint))
                }
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(tint, lineWidth: 1.4)
            }
        }
    }
}
