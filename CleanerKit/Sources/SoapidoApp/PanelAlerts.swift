import CleanerKit
import Foundation

struct PanelAlert: Identifiable, Equatable {
    enum Severity: Int, Comparable {
        case info
        case warning
        case critical

        static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum Action: Equatable {
        case open(WindowDestination)
        case showUpdate
        case relieveMemory
        case allowHelper
    }

    let id: String
    let severity: Severity
    let symbol: String
    let text: String
    let action: Action?
}

enum PanelAlerts {
    static let diskWarningFraction = 0.10
    static let diskCriticalFraction = 0.05
    static let diskWarningBytes: Int64 = 20_000_000_000
    static let diskCriticalBytes: Int64 = 10_000_000_000
    static let batteryHealthFloor = 0.80
    static let batteryHotCelsius = 40.0
    static let batteryLowFraction = 0.15
    static let swapWarningFraction = 0.25
    static let swapWarningFloor: Int64 = 4_000_000_000
    static let processorBusyFraction = 0.85
    static let processorBusySamples = 10

    static func alerts(
        readings: LiveReadings,
        processorHistory: [Double],
        forgottenProcesses: Int,
        forgottenGroupID: String?,
        unreadableFiles: Int,
        waitingUpdate: String?,
        heaviestHolder: MemoryHolder? = nil,
        busiest: @autoclosure () -> HolderLine? = nil,
        idleBytes: Int64 = 0,
        helperNeedsApproval: Bool = false
    ) -> [PanelAlert] {
        var alerts: [PanelAlert] = []

        if let memory = readings.memory.value,
           let alert = memoryAlert(memory, heaviestHolder: heaviestHolder, idleBytes: idleBytes) {
            alerts.append(alert)
        }

        if helperNeedsApproval {
            alerts.append(PanelAlert(
                id: "memory.helper", severity: .warning, symbol: "lock.shield",
                text: L("alert.helper.approval"), action: .allowHelper
            ))
        }

        if let disk = readings.disk.value, let severity = diskSeverity(disk) {
            alerts.append(PanelAlert(
                id: "disk", severity: severity, symbol: "internaldrive",
                text: L("alert.disk.low", disk.freeBytes.formattedBytes),
                action: .open(.screen(.tab(.cleanup)))
            ))
        }

        if let battery = readings.battery.value ?? nil {
            if let health = battery.healthFraction, health < batteryHealthFloor {
                alerts.append(PanelAlert(
                    id: "battery.health", severity: .warning, symbol: "battery.25percent",
                    text: L("alert.battery.health", MenuGauges.percentage(health)),
                    action: .open(.screen(.tab(.memory)))
                ))
            }
            if let celsius = battery.temperatureCelsius, celsius >= batteryHotCelsius {
                alerts.append(PanelAlert(
                    id: "battery.hot", severity: .warning, symbol: "thermometer.high",
                    text: L("alert.battery.hot", Int(celsius.rounded())), action: .open(.screen(.tab(.memory)))
                ))
            }
            if battery.chargeFraction < batteryLowFraction, !battery.isCharging, !battery.isOnPower {
                alerts.append(PanelAlert(
                    id: "battery.low", severity: .warning, symbol: "battery.0percent",
                    text: L("alert.battery.low", MenuGauges.percentage(battery.chargeFraction)),
                    action: nil
                ))
            }
        }

        let recent = processorHistory.suffix(processorBusySamples)
        if recent.count == processorBusySamples,
           recent.allSatisfy({ $0 >= processorBusyFraction }) {
            alerts.append(PanelAlert(
                id: "processor", severity: .warning, symbol: "cpu",
                text: named(
                    L("alert.processor.busy", MenuGauges.percentage(recent.reduce(0, +) / Double(recent.count))),
                    busiest().map { L("alert.processor.top", $0.holder.fullName, $0.figure) }
                ),
                action: .open(.module(ScanModule.memory.id, groupID: HolderOrder.processor.rawValue))
            ))
        }

        if forgottenProcesses > 0 {
            alerts.append(PanelAlert(
                id: "servers", severity: .info, symbol: "network",
                text: L("alert.servers", forgottenProcesses),
                action: .open(.module(ScanModule.devServers.id, groupID: forgottenGroupID))
            ))
        }

        if unreadableFiles > 0 {
            alerts.append(PanelAlert(
                id: "access", severity: .info, symbol: "eye.slash",
                text: L("access.count", unreadableFiles), action: .open(.screen(.access))
            ))
        }

        if let version = waitingUpdate {
            alerts.append(PanelAlert(
                id: "update", severity: .info, symbol: "arrow.down.circle",
                text: L("alert.update", AppInfo.name, version), action: .showUpdate
            ))
        }

        return alerts.sorted { $0.severity > $1.severity }
    }

    static func memoryHeadline(_ memory: MemoryReading) -> (severity: PanelAlert.Severity, text: String)? {
        let swapLimit = max(swapWarningFloor, Int64(Double(memory.totalBytes) * swapWarningFraction))
        switch memory.pressure {
        case .critical:
            return (.critical, L("alert.memory.critical"))
        case .warning:
            return (.warning, L("alert.memory.warning"))
        case .normal, .unknown:
            guard memory.totalBytes > 0, memory.swapUsedBytes >= swapLimit else { return nil }
            return (.warning, L("alert.swap", memory.swapUsedBytes.formattedBytes))
        }
    }

    static func diskSeverity(_ disk: DiskReading) -> PanelAlert.Severity? {
        guard disk.totalBytes > 0 else { return nil }
        let fraction = Double(disk.freeBytes) / Double(disk.totalBytes)
        if fraction < diskCriticalFraction || disk.freeBytes < diskCriticalBytes { return .critical }
        if fraction < diskWarningFraction || disk.freeBytes < diskWarningBytes { return .warning }
        return nil
    }

    private static func memoryAlert(
        _ memory: MemoryReading, heaviestHolder: MemoryHolder?, idleBytes: Int64
    ) -> PanelAlert? {
        guard let headline = memoryHeadline(memory) else { return nil }
        guard idleBytes == 0 else {
            return PanelAlert(
                id: "memory", severity: headline.severity, symbol: "memorychip",
                text: named(headline.text, L("alert.memory.idle", idleBytes.formattedBytes)),
                action: .relieveMemory
            )
        }
        return PanelAlert(
            id: "memory", severity: headline.severity, symbol: "memorychip",
            text: named(
                headline.text,
                heaviestHolder.map { L("alert.memory.top", $0.name, $0.footprintBytes.formattedBytes) }
            ),
            action: .open(.module(ScanModule.memory.id, groupID: heaviestHolder?.familyID))
        )
    }

    private static func named(_ headline: String, _ who: String?) -> String {
        [headline, who].compactMap { $0 }.joined(separator: " — ")
    }
}
