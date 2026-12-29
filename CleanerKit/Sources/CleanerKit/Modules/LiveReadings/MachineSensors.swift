import Foundation
import IOKit
import IOKit.ps

public struct BatteryReading: Equatable, Sendable {
    public let chargeFraction: Double
    public let isCharging: Bool
    public let isOnPower: Bool
    public let healthFraction: Double?
    public let cycleCount: Int?
    public let temperatureCelsius: Double?

    public init(
        chargeFraction: Double,
        isCharging: Bool,
        isOnPower: Bool,
        healthFraction: Double?,
        cycleCount: Int?,
        temperatureCelsius: Double?
    ) {
        self.chargeFraction = chargeFraction
        self.isCharging = isCharging
        self.isOnPower = isOnPower
        self.healthFraction = healthFraction
        self.cycleCount = cycleCount
        self.temperatureCelsius = temperatureCelsius
    }
}

public struct SensorError: Error, CustomStringConvertible {
    public let description: String

    public init(description: String) {
        self.description = description
    }
}

public enum MachineSensors {
    public static func graphicsLoad() throws -> Double {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == KERN_SUCCESS else {
            throw SensorError(description: "no accelerator service")
        }
        defer { IOObjectRelease(iterator) }

        var busiest: Int?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let statistics = property("PerformanceStatistics", of: service) as? [String: Any],
                  let utilization = statistics["Device Utilization %"] as? Int
            else { continue }
            busiest = max(busiest ?? 0, utilization)
        }
        guard let busiest else { throw SensorError(description: "no utilisation figure") }
        return min(max(Double(busiest) / 100, 0), 1)
    }

    public static func battery() throws -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { throw SensorError(description: "power sources unavailable") }

        let pack = sources.lazy
            .compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
            .first { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType }
        guard let pack else { return nil }

        let current = pack[kIOPSCurrentCapacityKey] as? Int ?? 0
        let maximum = pack[kIOPSMaxCapacityKey] as? Int ?? 100
        let registry = smartBattery()
        let design = registry["DesignCapacity"] as? Int
        let full = registry["AppleRawMaxCapacity"] as? Int ?? registry["NominalChargeCapacity"] as? Int
        let health: Double? = {
            guard let design, design > 0, let full else { return nil }
            return min(Double(full) / Double(design), 1)
        }()

        return BatteryReading(
            chargeFraction: maximum > 0 ? min(Double(current) / Double(maximum), 1) : 0,
            isCharging: pack[kIOPSIsChargingKey] as? Bool ?? false,
            isOnPower: (pack[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue,
            healthFraction: health,
            cycleCount: registry["CycleCount"] as? Int,
            temperatureCelsius: (registry["Temperature"] as? Int).map { Double($0) / 100 }
        )
    }

    private static func smartBattery() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS
        else { return [:] }
        return properties?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    private static func property(_ key: String, of service: io_object_t) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }
}

public struct SystemFacts: Equatable, Sendable {
    public let chip: String?
    public let memoryBytes: Int64
    public let systemVersion: String
    public let uptime: TimeInterval

    public static func current() -> SystemFacts {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        return SystemFacts(
            chip: sysctlString("machdep.cpu.brand_string"),
            memoryBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            systemVersion: "\(version.majorVersion).\(version.minorVersion)\(patch)",
            uptime: ProcessInfo.processInfo.systemUptime
        )
    }

    public static var model: String? { sysctlString("hw.model") }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let text = String(cString: buffer).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
