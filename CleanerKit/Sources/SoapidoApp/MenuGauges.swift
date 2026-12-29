import CleanerKit
import Foundation

enum GaugeFigure: Equatable {
    case pending
    case unreadable
    case stated(String)
    case rates(received: RateText, sent: RateText)
}

struct RateText: Equatable {
    let figure: String
    let unit: String
    let text: String

    init(bytesPerSecond bytes: Int64) {
        let parts = bytes.byteParts
        figure = parts.count
        unit = L("gauge.rate", parts.unit)
        text = L("gauge.rate", bytes.formattedBytes)
    }

    static func pair(inbound: Double, outbound: Double) -> String {
        L("network.row.rate", RateText(bytesPerSecond: Int64(inbound)).text, RateText(bytesPerSecond: Int64(outbound)).text)
    }
}

struct GaugeMeter: Equatable {
    enum Tint: Equatable {
        case measured
        case attention
    }

    let fraction: Double
    var tint: Tint = .measured
}

struct MenuGauge: Identifiable {
    enum Kind: CaseIterable {
        case processor
        case graphics
        case memory
        case disk
        case network
        case battery

        static let panel: [Kind] = [.processor, .network]
    }

    let id: Kind
    let title: String
    let symbolName: String
    let figure: GaugeFigure
    let meter: GaugeMeter?
    let detail: String?
    let destination: WindowDestination?
    var chip: String?
}

enum MenuGauges {
    static func gauges(from readings: LiveReadings, kinds: [MenuGauge.Kind]) -> [MenuGauge] {
        kinds.compactMap { kind in
            switch kind {
            case .processor: return processor(readings.processor)
            case .graphics: return graphics(readings.graphics)
            case .memory: return memory(readings.memory)
            case .disk: return disk(readings.disk)
            case .network: return network(readings.network)
            case .battery: return battery(readings.battery)
            }
        }
    }

    static func percentage(_ fraction: Double) -> Int {
        Int((min(max(fraction, 0), 1) * 100).rounded())
    }

    private static func processor(_ reading: LiveReading<Double>) -> MenuGauge {
        MenuGauge(
            id: .processor,
            title: L("gauge.processor"),
            symbolName: "cpu",
            figure: percentFigure(reading),
            meter: GaugeMeter(fraction: reading.value ?? 0),
            detail: detail(reading, stated: nil),
            destination: .module(ScanModule.memory.id, groupID: HolderOrder.processor.rawValue),
            chip: L("gauge.cores", ProcessInfo.processInfo.activeProcessorCount)
        )
    }

    private static func memory(_ reading: LiveReading<MemoryReading>) -> MenuGauge {
        let value = reading.value
        return MenuGauge(
            id: .memory,
            title: L("gauge.memory"),
            symbolName: "memorychip",
            figure: percentFigure(reading.map(\.usedFraction)),
            meter: GaugeMeter(
                fraction: value?.usedFraction ?? 0,
                tint: value.map { $0.pressure == .normal ? .measured : .attention } ?? .measured
            ),
            detail: detail(reading, stated: value.map { L("memory.pressure.title", $0.pressure.label) }),
            destination: .module(ScanModule.memory.id)
        )
    }

    private static func disk(_ reading: LiveReading<DiskReading>) -> MenuGauge {
        let value = reading.value
        return MenuGauge(
            id: .disk,
            title: L("gauge.disk"),
            symbolName: "internaldrive",
            figure: percentFigure(reading.map(\.usedFraction)),
            meter: GaugeMeter(fraction: value?.usedFraction ?? 0),
            detail: detail(reading, stated: value.map { L("ui.free_bytes", $0.freeBytes.formattedBytes) }),
            destination: .screen(.overview),
            chip: value.map { $0.totalBytes.compactBytes }
        )
    }

    private static func network(_ reading: LiveReading<NetworkThroughput>) -> MenuGauge {
        let figure: GaugeFigure
        switch reading {
        case .pending: figure = .pending
        case .unreadable: figure = .unreadable
        case .measured(let throughput):
            figure = .rates(
                received: RateText(bytesPerSecond: throughput.receivedBytesPerSecond),
                sent: RateText(bytesPerSecond: throughput.sentBytesPerSecond)
            )
        }

        return MenuGauge(
            id: .network,
            title: L("gauge.network"),
            symbolName: "network",
            figure: figure,
            meter: nil,
            detail: detail(reading, stated: nil),
            destination: .screen(.tab(.network))
        )
    }

    private static func graphics(_ reading: LiveReading<Double>) -> MenuGauge {
        MenuGauge(
            id: .graphics,
            title: L("gauge.graphics"),
            symbolName: "square.stack.3d.up",
            figure: percentFigure(reading),
            meter: GaugeMeter(fraction: reading.value ?? 0),
            detail: detail(reading, stated: nil),
            destination: nil
        )
    }

    private static func battery(_ reading: LiveReading<BatteryReading?>) -> MenuGauge? {
        if case .measured(nil) = reading { return nil }
        let value = reading.value ?? nil
        return MenuGauge(
            id: .battery,
            title: L("gauge.battery"),
            symbolName: value?.isCharging == true ? "battery.100percent.bolt" : "battery.75percent",
            figure: percentFigure(reading.map { $0?.chargeFraction ?? 0 }),
            meter: GaugeMeter(fraction: value?.chargeFraction ?? 0),
            detail: detail(reading, stated: value.map(batteryDetail)),
            destination: nil
        )
    }

    static func batteryDetail(_ battery: BatteryReading) -> String {
        let state = battery.isCharging ? L("battery.charging")
            : battery.isOnPower ? L("battery.on_power")
            : L("battery.on_battery")
        let health = battery.healthFraction.map { L("battery.health", percentage($0)) }
        let cycles = battery.cycleCount.map { L("battery.cycles", $0) }
        let temperature = battery.temperatureCelsius.map(temperatureText)
        return [state, health, cycles, temperature].compactMap { $0 }.joined(separator: MonoFoot.separator)
    }

    private static func temperatureText(_ celsius: Double) -> String {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter.maximumFractionDigits = 0
        return formatter.string(from: Measurement(value: celsius, unit: UnitTemperature.celsius))
    }

    private static func percentFigure(_ reading: LiveReading<Double>) -> GaugeFigure {
        switch reading {
        case .pending: return .pending
        case .unreadable: return .unreadable
        case .measured(let fraction): return .stated(L("gauge.percent", percentage(fraction)))
        }
    }

    private static func detail<Value>(_ reading: LiveReading<Value>, stated: String?) -> String? {
        switch reading {
        case .unreadable: return L("gauge.unreadable")
        case .pending: return nil
        case .measured: return stated
        }
    }
}

private extension LiveReading {
    func map<Mapped: Equatable & Sendable>(_ transform: (Value) -> Mapped) -> LiveReading<Mapped> {
        switch self {
        case .pending: return .pending
        case .unreadable: return .unreadable
        case .measured(let value): return .measured(transform(value))
        }
    }
}
