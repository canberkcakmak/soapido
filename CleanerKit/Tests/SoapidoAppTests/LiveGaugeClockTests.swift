import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class LiveGaugeClockTests: XCTestCase {
    func testNothingIsMeasuredBeforeAnybodyIsWatching() async {
        let gate = TickGate()
        let stub = GaugeProbeStub()
        let clock = makeClock(gate: gate, stub: stub)

        await settle()

        XCTAssertEqual(stub.reads, 0)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(clock.readings, .pending)
    }

    func testTheFirstWatcherStartsTheClockAndTheReadingsArrive() async {
        let gate = TickGate()
        let stub = GaugeProbeStub()
        let clock = makeClock(gate: gate, stub: stub)

        clock.startWatching()
        await gate.waitForRequests(1)

        XCTAssertTrue(clock.isRunning)
        XCTAssertEqual(stub.reads, 1)
        XCTAssertNotEqual(clock.readings, .pending)

        gate.release()
        await gate.waitForRequests(2)
        XCTAssertEqual(stub.reads, 2)

        clock.stopWatching()
        gate.release()
    }

    func testASecondWatcherDoesNotStartASecondClock() async {
        let gate = TickGate()
        let stub = GaugeProbeStub()
        let clock = makeClock(gate: gate, stub: stub)

        clock.startWatching()
        clock.startWatching()
        await gate.waitForRequests(1)
        gate.release()
        await gate.waitForRequests(2)

        XCTAssertEqual(stub.reads, 2)

        clock.stopWatching()
        clock.stopWatching()
        gate.release()
    }

    func testTheClockRunsWhileAnybodyIsStillWatching() async {
        let gate = TickGate()
        let stub = GaugeProbeStub()
        let clock = makeClock(gate: gate, stub: stub)

        clock.startWatching()
        clock.startWatching()
        await gate.waitForRequests(1)
        clock.stopWatching()

        gate.release()
        await gate.waitForRequests(2)

        XCTAssertTrue(clock.isRunning)
        XCTAssertEqual(stub.reads, 2)

        clock.stopWatching()
        gate.release()
    }

    func testTheClockStopsWhenTheLastWatcherLeaves() async {
        let gate = TickGate()
        let stub = GaugeProbeStub()
        let clock = makeClock(gate: gate, stub: stub)

        clock.startWatching()
        await gate.waitForRequests(1)
        clock.stopWatching()

        XCTAssertFalse(clock.isRunning)
        gate.release()
        await settle()

        XCTAssertEqual(stub.reads, 1)
        XCTAssertEqual(gate.requests.count, 1)
    }

    func testTheReadingsAreDroppedWhenNobodyIsWatching() async {
        let gate = TickGate()
        let clock = makeClock(gate: gate, stub: GaugeProbeStub())

        clock.startWatching()
        await gate.waitForRequests(1)
        XCTAssertNotEqual(clock.readings, .pending)

        clock.stopWatching()

        XCTAssertEqual(clock.readings, .pending)
        gate.release()
    }

    func testTheSecondTickComesSoonerThanTheRest() async {
        let gate = TickGate()
        let clock = makeClock(gate: gate, stub: GaugeProbeStub())

        clock.startWatching()
        await gate.waitForRequests(1)
        gate.release()
        await gate.waitForRequests(2)
        gate.release()
        await gate.waitForRequests(3)

        XCTAssertEqual(gate.requests.first, LiveGaugeClock.primingInterval)
        XCTAssertLessThan(LiveGaugeClock.primingInterval, LiveGaugeClock.interval)
        XCTAssertEqual(Array(gate.requests.dropFirst()), [LiveGaugeClock.interval, LiveGaugeClock.interval])

        clock.stopWatching()
        gate.release()
    }

    private func makeClock(gate: TickGate, stub: GaugeProbeStub) -> LiveGaugeClock {
        LiveGaugeClock(
            sampler: LiveReadingSampler(probe: stub.probe),
            wait: { [gate] duration in try await gate.wait(duration) }
        )
    }

    private func settle() async {
        for _ in 0..<20 {
            do { try await Task.sleep(for: .milliseconds(5)) } catch { return }
        }
    }
}

@MainActor
private final class TickGate {
    private(set) var requests: [Duration] = []
    private var waiting: [CheckedContinuation<Void, Error>] = []

    func wait(_ duration: Duration) async throws {
        requests.append(duration)
        try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
        }
    }

    func release() {
        let waiters = waiting
        waiting = []
        for waiter in waiters { waiter.resume() }
    }

    func waitForRequests(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<5_000 where requests.count < count {
            do { try await Task.sleep(for: .milliseconds(1)) } catch { return }
        }
        XCTAssertEqual(requests.count, count, file: file, line: line)
    }
}

private final class GaugeProbeStub: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var reads: Int { lock.withLock { count } }

    var probe: LiveReadingProbe {
        LiveReadingProbe(
            processorTicks: { self.record(ProcessorTicks(busy: 1, idle: 1)) },
            memory: { try MemorySnapshot.current() },
            installedMemoryBytes: { 16_000_000_000 },
            networkCounters: { NetworkCounters(interfaces: [:]) },
            disk: { DiskReading(freeBytes: 400, totalBytes: 1_000) }
        )
    }

    private func record(_ ticks: ProcessorTicks) -> ProcessorTicks {
        lock.withLock { count += 1 }
        return ticks
    }
}
