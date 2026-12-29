import Foundation
import XCTest
@testable import CleanerKit

final class LiveReadingSamplerTests: XCTestCase {
    func testTheFirstTickHasNoRatesAndStillHasTheRest() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe)

        let readings = sampler.sample(at: SuspendingClock.Instant.now)

        XCTAssertEqual(readings.processor, .pending)
        XCTAssertEqual(readings.network, .pending)
        XCTAssertNotNil(readings.memory.value)
        XCTAssertNotNil(readings.disk.value)
    }

    func testTheSecondTickStatesBothRates() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe)
        let start = SuspendingClock.Instant.now

        stub.ticks = ProcessorTicks(busy: 100, idle: 900)
        stub.counters = NetworkCounters(interfaces: ["en0": InterfaceCounters(receivedBytes: 0, sentBytes: 0)])
        _ = sampler.sample(at: start)

        stub.ticks = ProcessorTicks(busy: 140, idle: 960)
        stub.counters = NetworkCounters(interfaces: ["en0": InterfaceCounters(receivedBytes: 4_000, sentBytes: 500)])
        let readings = sampler.sample(at: start.advanced(by: .seconds(2)))

        XCTAssertEqual(readings.processor.value ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(readings.network.value?.receivedBytesPerSecond, 2_000)
        XCTAssertEqual(readings.network.value?.sentBytesPerSecond, 250)
    }

    func testTheVolumeIsNotAskedOnEveryTick() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe, volumeStride: .seconds(5))
        let start = SuspendingClock.Instant.now

        let first = sampler.sample(at: start)
        let second = sampler.sample(at: start.advanced(by: .seconds(1)))
        let third = sampler.sample(at: start.advanced(by: .seconds(4)))

        XCTAssertEqual(stub.reads(.disk), 1)
        XCTAssertEqual(second.disk, first.disk)
        XCTAssertEqual(third.disk, first.disk)

        _ = sampler.sample(at: start.advanced(by: .seconds(5)))
        XCTAssertEqual(stub.reads(.disk), 2)
    }

    func testTheCheapReadingsAreTakenOnEveryTick() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe)
        let start = SuspendingClock.Instant.now

        _ = sampler.sample(at: start)
        _ = sampler.sample(at: start.advanced(by: .seconds(1)))
        _ = sampler.sample(at: start.advanced(by: .seconds(2)))

        XCTAssertEqual(stub.reads(.processor), 3)
        XCTAssertEqual(stub.reads(.memory), 3)
        XCTAssertEqual(stub.reads(.network), 3)
    }

    func testTheLoadStandsUntilTheCounterMovesAgain() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe)
        let start = SuspendingClock.Instant.now

        stub.ticks = ProcessorTicks(busy: 100, idle: 900)
        _ = sampler.sample(at: start)
        stub.ticks = ProcessorTicks(busy: 130, idle: 970)
        XCTAssertEqual(sampler.sample(at: start.advanced(by: .seconds(1))).processor, .measured(0.3))

        let frozen = sampler.sample(at: start.advanced(by: .seconds(2))).processor

        XCTAssertEqual(frozen, .measured(0.3))
    }

    func testACounterFromAnotherBootStartsTheMeasurementAgain() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe)
        let start = SuspendingClock.Instant.now

        stub.ticks = ProcessorTicks(busy: 1_000, idle: 9_000)
        _ = sampler.sample(at: start)
        stub.ticks = ProcessorTicks(busy: 1_300, idle: 9_700)
        XCTAssertEqual(sampler.sample(at: start.advanced(by: .seconds(1))).processor, .measured(0.3))

        stub.ticks = ProcessorTicks(busy: 5, idle: 5)
        XCTAssertEqual(sampler.sample(at: start.advanced(by: .seconds(2))).processor, .pending)

        stub.ticks = ProcessorTicks(busy: 15, idle: 15)
        XCTAssertEqual(sampler.sample(at: start.advanced(by: .seconds(3))).processor, .measured(0.5))
    }

    func testARefusedReadingIsUnreadableRatherThanZero() {
        let stub = LiveReadingStub()
        stub.fail(.processor)
        stub.fail(.memory)
        stub.fail(.network)
        stub.fail(.disk)
        let sampler = LiveReadingSampler(probe: stub.probe)

        let readings = sampler.sample(at: SuspendingClock.Instant.now)

        XCTAssertEqual(readings.processor, .unreadable)
        XCTAssertEqual(readings.memory, .unreadable)
        XCTAssertEqual(readings.disk, .unreadable)
        XCTAssertEqual(readings.network, .unreadable)
    }

    func testMemoryCountsWhatIsHeldRatherThanWhatIsNotFree() {
        let stub = LiveReadingStub()
        stub.memory = MemorySnapshot(
            pageSize: 16_384,
            freeBytes: 1_000,
            activeBytes: 20_000,
            inactiveBytes: 50_000,
            wiredBytes: 10_000,
            compressedBytes: 5_000,
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            pressure: .warning
        )
        stub.installedMemoryBytes = 100_000
        let sampler = LiveReadingSampler(probe: stub.probe)

        let reading = sampler.sample(at: SuspendingClock.Instant.now).memory.value

        XCTAssertEqual(reading?.usedBytes, 35_000)
        XCTAssertEqual(reading?.usedFraction ?? 0, 0.35, accuracy: 1e-9)
        XCTAssertEqual(reading?.pressure, .warning)
    }

    func testForgettingTheMarksMakesTheNextTickPendingAgain() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe)
        let start = SuspendingClock.Instant.now

        stub.counters = NetworkCounters(interfaces: ["en0": InterfaceCounters(receivedBytes: 0, sentBytes: 0)])
        _ = sampler.sample(at: start)
        stub.counters = NetworkCounters(interfaces: ["en0": InterfaceCounters(receivedBytes: 10, sentBytes: 0)])
        XCTAssertNotNil(sampler.sample(at: start.advanced(by: .seconds(1))).network.value)

        sampler.forgetMarks()

        stub.counters = NetworkCounters(interfaces: [
            "en0": InterfaceCounters(receivedBytes: 8_000_000_000, sentBytes: 0)
        ])
        let readings = sampler.sample(at: start.advanced(by: .seconds(3_600)))

        XCTAssertEqual(readings.network, .pending)
        XCTAssertEqual(readings.processor, .pending)
    }

    func testForgettingTheMarksAsksTheVolumeAgain() {
        let stub = LiveReadingStub()
        let sampler = LiveReadingSampler(probe: stub.probe, volumeStride: .seconds(5))
        let start = SuspendingClock.Instant.now

        _ = sampler.sample(at: start)
        sampler.forgetMarks()
        _ = sampler.sample(at: start.advanced(by: .seconds(1)))

        XCTAssertEqual(stub.reads(.disk), 2)
    }

    func testLiveReadingsCanBeTakenFromThisMachine() throws {
        let sampler = LiveReadingSampler()

        var readings = sampler.sample(at: SuspendingClock.Instant.now)
        for _ in 0..<20 where readings.processor.value == nil {
            Thread.sleep(forTimeInterval: 0.1)
            readings = sampler.sample(at: SuspendingClock.Instant.now)
        }

        let load = try XCTUnwrap(readings.processor.value)
        XCTAssertGreaterThanOrEqual(load, 0)
        XCTAssertLessThanOrEqual(load, 1)

        let memory = try XCTUnwrap(readings.memory.value)
        XCTAssertGreaterThan(memory.usedBytes, 0)
        XCTAssertGreaterThan(memory.totalBytes, memory.usedBytes)

        let disk = try XCTUnwrap(readings.disk.value)
        XCTAssertGreaterThan(disk.totalBytes, 0)
        XCTAssertGreaterThan(disk.freeBytes, 0)

        let network = try XCTUnwrap(readings.network.value)
        XCTAssertGreaterThanOrEqual(network.receivedBytesPerSecond, 0)
        XCTAssertGreaterThanOrEqual(network.sentBytesPerSecond, 0)
    }
}

private enum StubFailure: Error {
    case refused
}

private final class LiveReadingStub: @unchecked Sendable {
    enum Reading: Hashable {
        case processor
        case memory
        case network
        case disk
    }

    private let lock = NSLock()
    private var ticksValue = ProcessorTicks(busy: 0, idle: 0)
    private var countersValue = NetworkCounters(interfaces: [:])
    private var memoryValue = MemorySnapshot(
        pageSize: 16_384,
        freeBytes: 1_000,
        activeBytes: 1_000,
        inactiveBytes: 1_000,
        wiredBytes: 1_000,
        compressedBytes: 1_000,
        swapTotalBytes: 0,
        swapUsedBytes: 0,
        pressure: .normal
    )
    private var installedValue: Int64 = 10_000
    private var diskValue = DiskReading(freeBytes: 400, totalBytes: 1_000)
    private var failing: Set<Reading> = []
    private var counts: [Reading: Int] = [:]

    var ticks: ProcessorTicks {
        get { lock.withLock { ticksValue } }
        set { lock.withLock { ticksValue = newValue } }
    }

    var counters: NetworkCounters {
        get { lock.withLock { countersValue } }
        set { lock.withLock { countersValue = newValue } }
    }

    var memory: MemorySnapshot {
        get { lock.withLock { memoryValue } }
        set { lock.withLock { memoryValue = newValue } }
    }

    var installedMemoryBytes: Int64 {
        get { lock.withLock { installedValue } }
        set { lock.withLock { installedValue = newValue } }
    }

    var disk: DiskReading {
        get { lock.withLock { diskValue } }
        set { lock.withLock { diskValue = newValue } }
    }

    func fail(_ reading: Reading) {
        lock.withLock { _ = failing.insert(reading) }
    }

    func reads(_ reading: Reading) -> Int {
        lock.withLock { counts[reading] ?? 0 }
    }

    var probe: LiveReadingProbe {
        LiveReadingProbe(
            processorTicks: { try self.read(.processor) { self.ticksValue } },
            memory: { try self.read(.memory) { self.memoryValue } },
            installedMemoryBytes: { self.lock.withLock { self.installedValue } },
            networkCounters: { try self.read(.network) { self.countersValue } },
            disk: { try self.read(.disk) { self.diskValue } }
        )
    }

    private func read<Value>(_ reading: Reading, _ value: () -> Value) throws -> Value {
        try lock.withLock {
            counts[reading, default: 0] += 1
            if failing.contains(reading) { throw StubFailure.refused }
            return value()
        }
    }
}
