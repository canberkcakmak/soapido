import Foundation

public struct LiveReadingProbe: Sendable {
    public let processorTicks: @Sendable () throws -> ProcessorTicks
    public let memory: @Sendable () throws -> MemorySnapshot
    public let installedMemoryBytes: @Sendable () -> Int64
    public let networkCounters: @Sendable () throws -> NetworkCounters
    public let disk: @Sendable () throws -> DiskReading
    public let graphics: @Sendable () throws -> Double
    public let battery: @Sendable () throws -> BatteryReading?

    public init(
        processorTicks: @escaping @Sendable () throws -> ProcessorTicks,
        memory: @escaping @Sendable () throws -> MemorySnapshot,
        installedMemoryBytes: @escaping @Sendable () -> Int64,
        networkCounters: @escaping @Sendable () throws -> NetworkCounters,
        disk: @escaping @Sendable () throws -> DiskReading,
        graphics: @escaping @Sendable () throws -> Double = { throw SensorError(description: "not probed") },
        battery: @escaping @Sendable () throws -> BatteryReading? = { nil }
    ) {
        self.processorTicks = processorTicks
        self.memory = memory
        self.installedMemoryBytes = installedMemoryBytes
        self.networkCounters = networkCounters
        self.disk = disk
        self.graphics = graphics
        self.battery = battery
    }

    public static let live = LiveReadingProbe(
        processorTicks: ProcessorTicks.current,
        memory: MemorySnapshot.current,
        installedMemoryBytes: { Int64(ProcessInfo.processInfo.physicalMemory) },
        networkCounters: NetworkCounters.current,
        disk: {
            let home = URL(fileURLWithPath: NSHomeDirectory())
            return DiskReading(
                freeBytes: try VolumeCapacity.availableBytes(for: home),
                totalBytes: try VolumeCapacity.totalBytes(for: home)
            )
        },
        graphics: MachineSensors.graphicsLoad,
        battery: MachineSensors.battery
    )
}

public final class LiveReadingSampler {
    public static let volumeStride: Duration = .seconds(5)

    private let probe: LiveReadingProbe
    private let volumeStride: Duration

    private var previousTicks: ProcessorTicks?
    private var lastProcessor: LiveReading<Double> = .pending
    private var previousCounters: (counters: NetworkCounters, instant: SuspendingClock.Instant)?
    private var lastDisk: (reading: LiveReading<DiskReading>, instant: SuspendingClock.Instant)?
    private var lastBattery: (reading: LiveReading<BatteryReading?>, instant: SuspendingClock.Instant)?

    public init(probe: LiveReadingProbe = .live, volumeStride: Duration = LiveReadingSampler.volumeStride) {
        self.probe = probe
        self.volumeStride = volumeStride
    }

    public func sample(at instant: SuspendingClock.Instant) -> LiveReadings {
        LiveReadings(
            processor: processor(),
            memory: memory(),
            disk: disk(at: instant),
            network: network(at: instant),
            graphics: graphics(),
            battery: battery(at: instant)
        )
    }

    public func forgetMarks() {
        previousTicks = nil
        lastProcessor = .pending
        previousCounters = nil
        lastDisk = nil
        lastBattery = nil
    }

    private func graphics() -> LiveReading<Double> {
        do {
            return .measured(try probe.graphics())
        } catch {
            CleanerLog.measurement.error("graphics load failed: \(String(describing: error), privacy: .private)")
            return .unreadable
        }
    }

    private func battery(at instant: SuspendingClock.Instant) -> LiveReading<BatteryReading?> {
        if let lastBattery, instant - lastBattery.instant < volumeStride {
            return lastBattery.reading
        }
        let reading: LiveReading<BatteryReading?>
        do {
            reading = .measured(try probe.battery())
        } catch {
            CleanerLog.measurement.error("battery reading failed: \(String(describing: error), privacy: .private)")
            reading = .unreadable
        }
        lastBattery = (reading, instant)
        return reading
    }

    private func processor() -> LiveReading<Double> {
        let ticks: ProcessorTicks
        do {
            ticks = try probe.processorTicks()
        } catch {
            CleanerLog.measurement.error(
                "processor ticks failed: \(error.localizedDescription, privacy: .private)"
            )
            return .unreadable
        }

        guard let earlier = previousTicks else {
            previousTicks = ticks
            return lastProcessor
        }

        if let fraction = ticks.busyFraction(since: earlier) {
            previousTicks = ticks
            lastProcessor = .measured(fraction)
        } else if ticks.busy < earlier.busy || ticks.idle < earlier.idle {
            previousTicks = ticks
            lastProcessor = .pending
        }
        // Otherwise no tick passed between the two readings.
        return lastProcessor
    }

    private func memory() -> LiveReading<MemoryReading> {
        do {
            return .measured(MemoryReading(try probe.memory(), installedBytes: probe.installedMemoryBytes()))
        } catch {
            CleanerLog.measurement.error(
                "memory snapshot failed: \(error.localizedDescription, privacy: .private)"
            )
            return .unreadable
        }
    }

    private func disk(at instant: SuspendingClock.Instant) -> LiveReading<DiskReading> {
        if let lastDisk, instant - lastDisk.instant < volumeStride {
            return lastDisk.reading
        }

        let reading: LiveReading<DiskReading>
        do {
            reading = .measured(try probe.disk())
        } catch {
            CleanerLog.measurement.error(
                "volume capacity failed: \(error.localizedDescription, privacy: .private)"
            )
            reading = .unreadable
        }
        lastDisk = (reading, instant)
        return reading
    }

    private func network(at instant: SuspendingClock.Instant) -> LiveReading<NetworkThroughput> {
        let counters: NetworkCounters
        do {
            counters = try probe.networkCounters()
        } catch {
            CleanerLog.measurement.error(
                "interface counters failed: \(error.localizedDescription, privacy: .private)"
            )
            return .unreadable
        }

        defer { previousCounters = (counters, instant) }
        guard let earlier = previousCounters else { return .pending }
        let seconds = (instant - earlier.instant).inSeconds
        guard seconds > 0 else { return .pending }

        let volume = counters.bytesCarried(since: earlier.counters)
        return .measured(
            NetworkThroughput(
                receivedBytesPerSecond: Int64((Double(volume.receivedBytes) / seconds).rounded()),
                sentBytesPerSecond: Int64((Double(volume.sentBytes) / seconds).rounded())
            )
        )
    }
}

extension Duration {
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }
}
