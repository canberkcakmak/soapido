import Foundation

public enum LiveReading<Value: Equatable & Sendable>: Equatable, Sendable {
    case pending
    case unreadable
    case measured(Value)

    public var value: Value? {
        guard case .measured(let value) = self else { return nil }
        return value
    }
}

public struct MemoryReading: Equatable, Sendable {
    public let usedBytes: Int64
    public let totalBytes: Int64
    public let pressure: MemoryPressure
    /// Compared with installed memory: macOS grows the swap file as needed, so its fullness says nothing.
    public let swapUsedBytes: Int64

    public init(usedBytes: Int64, totalBytes: Int64, pressure: MemoryPressure, swapUsedBytes: Int64 = 0) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.pressure = pressure
        self.swapUsedBytes = swapUsedBytes
    }

    public init(_ snapshot: MemorySnapshot, installedBytes: Int64) {
        self.init(
            usedBytes: snapshot.wiredBytes + snapshot.activeBytes + snapshot.compressedBytes,
            totalBytes: installedBytes,
            pressure: snapshot.pressure,
            swapUsedBytes: snapshot.swapUsedBytes
        )
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }
}

public struct DiskReading: Equatable, Sendable {
    public let freeBytes: Int64
    public let totalBytes: Int64

    public init(freeBytes: Int64, totalBytes: Int64) {
        self.freeBytes = freeBytes
        self.totalBytes = totalBytes
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(totalBytes - freeBytes) / Double(totalBytes), 0), 1)
    }
}

public struct NetworkThroughput: Equatable, Sendable {
    public let receivedBytesPerSecond: Int64
    public let sentBytesPerSecond: Int64

    public init(receivedBytesPerSecond: Int64, sentBytesPerSecond: Int64) {
        self.receivedBytesPerSecond = receivedBytesPerSecond
        self.sentBytesPerSecond = sentBytesPerSecond
    }
}

public struct LiveReadings: Equatable, Sendable {
    public let processor: LiveReading<Double>
    public let memory: LiveReading<MemoryReading>
    public let disk: LiveReading<DiskReading>
    public let network: LiveReading<NetworkThroughput>
    public let graphics: LiveReading<Double>
    public let battery: LiveReading<BatteryReading?>

    public init(
        processor: LiveReading<Double>,
        memory: LiveReading<MemoryReading>,
        disk: LiveReading<DiskReading>,
        network: LiveReading<NetworkThroughput>,
        graphics: LiveReading<Double> = .pending,
        battery: LiveReading<BatteryReading?> = .pending
    ) {
        self.processor = processor
        self.memory = memory
        self.disk = disk
        self.network = network
        self.graphics = graphics
        self.battery = battery
    }

    public static let pending = LiveReadings(
        processor: .pending,
        memory: .pending,
        disk: .pending,
        network: .pending
    )
}
