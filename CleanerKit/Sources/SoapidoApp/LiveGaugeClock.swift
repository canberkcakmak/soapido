import CleanerKit
import Foundation

@MainActor
@Observable
final class LiveGaugeClock {
    static let interval: Duration = .seconds(1)
    static let primingInterval: Duration = .milliseconds(250)

    private(set) var readings: LiveReadings = .pending
    private(set) var history: [MenuGauge.Kind: [Double]] = [:]
    nonisolated static let historyLength = 40
    private(set) var isRunning = false

    private let reader: GaugeReader
    private let clock = SuspendingClock()
    private let interval: Duration
    private let primingInterval: Duration
    private let wait: @MainActor (Duration) async throws -> Void
    private var watchers = 0
    private var task: Task<Void, Never>?

    init(
        sampler: sending LiveReadingSampler = LiveReadingSampler(),
        interval: Duration = LiveGaugeClock.interval,
        primingInterval: Duration = LiveGaugeClock.primingInterval,
        wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.reader = GaugeReader(sampler)
        self.interval = interval
        self.primingInterval = primingInterval
        self.wait = wait
    }

    /// Counted: two views can watch the same readings.
    func startWatching() {
        watchers += 1
        guard task == nil else { return }
        isRunning = true
        task = Task { [weak self] in await self?.run() }
    }

    func stopWatching() {
        guard watchers > 0 else { return }
        watchers -= 1
        guard watchers == 0 else { return }

        task?.cancel()
        task = nil
        isRunning = false
        readings = .pending
        history = [:]
    }

    private func run() async {
        // Drops the old sample, or an hour of traffic would be divided by one second.
        await reader.forgetMarks()
        var isPriming = true
        while !Task.isCancelled {
            let taken = await reader.sample(at: clock.now)
            guard !Task.isCancelled else { return }
            readings = taken
            record(taken)
            do {
                try await wait(isPriming ? primingInterval : interval)
            } catch {
                return
            }
            isPriming = false
        }
    }

    private func record(_ readings: LiveReadings) {
        var values: [MenuGauge.Kind: Double] = [:]
        values[.processor] = readings.processor.value
        values[.graphics] = readings.graphics.value
        values[.memory] = readings.memory.value?.usedFraction
        values[.disk] = readings.disk.value?.usedFraction
        values[.battery] = (readings.battery.value ?? nil)?.chargeFraction
        values[.network] = readings.network.value.map {
            Double($0.receivedBytesPerSecond + $0.sentBytesPerSecond)
        }
        for (kind, value) in values {
            history[kind, default: []].append(value)
            if history[kind]!.count > Self.historyLength {
                history[kind]!.removeFirst()
            }
        }
    }
}

/// Off the main actor: asking the volume for its free space can take tens of milliseconds.
private actor GaugeReader {
    private let sampler: LiveReadingSampler

    init(_ sampler: sending LiveReadingSampler) {
        self.sampler = sampler
    }

    func sample(at instant: SuspendingClock.Instant) -> LiveReadings { sampler.sample(at: instant) }
    func forgetMarks() { sampler.forgetMarks() }
}
