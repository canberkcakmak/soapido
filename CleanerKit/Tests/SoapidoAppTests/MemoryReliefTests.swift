@testable import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class MemoryReliefTests: XCTestCase {
    private nonisolated static let runtime = "/Library/Developer/CoreSimulator/Volumes/iOS/iOS 27.3.simruntime/Contents/Resources/RuntimeRoot"
    private nonisolated static let devices = "/Users/someone/Library/Developer/CoreSimulator/Devices"

    private final class Machine: @unchecked Sendable {
        private let lock = NSLock()
        private var phones: [pid_t: (udid: String, megabytes: Int64, usedHoursAgo: Double)]
        private var spilled: Int64 = 40_000_000_000
        private var hasAnswer = true

        init(_ phones: [pid_t: (udid: String, megabytes: Int64, usedHoursAgo: Double)]) {
            self.phones = phones
        }

        func with<T>(_ body: (Machine) throws -> T) rethrows -> T {
            lock.lock()
            defer { lock.unlock() }
            return try body(self)
        }

        func processes() throws -> [RunningProcess] {
            try with { machine in
                guard machine.hasAnswer else { throw ProcessListError.sysctlFailed(errno: 1) }
                return machine.phones.map { pid, phone in
                    RunningProcess(
                        pid: pid, name: "launchd_sim", path: MemoryReliefTests.runtime + "/sbin/launchd_sim",
                        footprintBytes: phone.megabytes * 1_000_000, processorSeconds: 5,
                        startTime: Date().addingTimeInterval(-40 * 3_600).timeIntervalSince1970,
                        canSignal: true, parentPID: 1
                    )
                }
            }
        }

        var details: ProcessDetails {
            ProcessDetails(
                launch: { pid in
                    guard let udid = self.with({ $0.phones[pid]?.udid }) else { return ProcessLaunch() }
                    return ProcessLaunch(arguments: [
                        "launchd_sim", "\(MemoryReliefTests.devices)/\(udid)/data/var/run/launchd_bootstrap.plist",
                    ])
                },
                workingDirectory: { _ in nil },
                simulator: { SimulatorLabel(name: ($0 as NSString).lastPathComponent, runtimeIdentifier: nil) },
                claudeSession: { _, _ in nil }
            )
        }

        func lastUsed(_ folder: URL) -> Date? {
            with { $0.phones.values.first { $0.udid == folder.lastPathComponent } }
                .map { Date().addingTimeInterval(-$0.usedHoursAgo * 3_600) }
        }

        func use(_ pid: pid_t) { with { $0.phones[pid]?.usedHoursAgo = 0 } }
        func fallSilent() { with { $0.hasAnswer = false } }

        func remove(_ pids: [pid_t], freeing bytes: Int64) {
            with { machine in
                for pid in pids { machine.phones[pid] = nil }
                machine.spilled -= bytes
            }
        }

        var load: MemoryLoad {
            with { MemoryLoad(usedBytes: 46_000_000_000, totalBytes: 48_000_000_000, spilledBytes: $0.spilled) }
        }

        func isAnyRunning(_ processes: [RunningProcess]) -> Bool {
            with { machine in processes.contains { machine.phones[$0.pid] != nil } }
        }
    }

    private static let idle = "02A851B3-518F-4A31-80D4-F44CB54DEB18"
    private static let busy = "11111111-518F-4A31-80D4-F44CB54DEB18"

    private var logFolder = URL(fileURLWithPath: "/")
    private var closed: [String] = []

    override func setUp() async throws {
        logFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        closed = []
    }

    override func tearDown() async throws {
        if FileManager.default.fileExists(atPath: logFolder.path) { try FileManager.default.removeItem(at: logFolder) }
    }

    private func machine() -> Machine {
        Machine([10: (Self.idle, 9_000, 5), 20: (Self.busy, 8_000, 0.1)])
    }

    private func relief(
        on machine: Machine, close: (@MainActor (MemoryHolder) async -> String?)? = nil
    ) -> MemoryRelief {
        MemoryRelief(
            readProcesses: { try machine.processes() },
            details: machine.details,
            readers: ReliefReaders(
                devices: DeviceUse(simulator: { machine.lastUsed($0) }, android: { _ in nil }),
                lastInFront: { [:] },
                load: { machine.load },
                areRunning: { machine.isAnyRunning($0) },
                log: ReliefLog(file: logFolder.appendingPathComponent("memory-relief.json")),
                wait: { _ in await Task.yield() }
            ),
            close: close ?? { holder in
                self.closed.append(holder.name)
                machine.remove(holder.processes.map(\.pid), freeing: 5_000_000_000)
                return nil
            }
        )
    }

    func testTheIdlePhoneIsShownTickedAndTheOneInUseIsOnlyCounted() async {
        let relief = relief(on: machine())
        XCTAssertFalse(relief.isPresented)

        await relief.open()

        XCTAssertEqual(relief.phase, .review)
        XCTAssertEqual(relief.findings?.candidates.map(\.holder.name), [Self.idle])
        XCTAssertEqual(relief.findings?.inUse.map(\.count), [1])
        XCTAssertEqual(relief.selection.count, 1)
        XCTAssertEqual(relief.selectedBytes, 9_000_000_000)
        XCTAssertTrue(closed.isEmpty, "nothing goes before it is approved")
    }

    func testWhatIsApprovedIsClosedMeasuredAndRecorded() async throws {
        let relief = relief(on: machine())
        await relief.open()
        await relief.confirm()

        guard case .finished(let result) = relief.phase else { return XCTFail("\(relief.phase)") }
        XCTAssertEqual(closed, [Self.idle])
        XCTAssertEqual(result.closed.map(\.holder.name), [Self.idle])
        XCTAssertEqual(result.failures, [])
        let record = try XCTUnwrap(result.record)
        XCTAssertEqual(record.before.spilledBytes, 40_000_000_000)
        XCTAssertEqual(record.after.spilledBytes, 35_000_000_000)
        XCTAssertEqual(record.freedBytes, 5_000_000_000, "measured, not what the phone held")
        XCTAssertEqual(record.closedBytes, 9_000_000_000)
        XCTAssertEqual(relief.records(), [record])
        XCTAssertEqual(relief.lastRecord, record)
        XCTAssertEqual(relief.idleBytes, 0, "the figure on the button is not the one just closed")

        relief.dismiss()
        XCTAssertFalse(relief.isPresented)
    }

    func testAPhoneTakenIntoUseSinceTheListIsLeftAlone() async {
        let machine = machine()
        let relief = relief(on: machine)
        await relief.open()
        machine.use(10)
        await relief.confirm()

        guard case .finished(let result) = relief.phase else { return XCTFail("\(relief.phase)") }
        XCTAssertTrue(closed.isEmpty)
        XCTAssertEqual(result.spared.map(\.holder.name), [Self.idle])
        XCTAssertNil(result.record)
        XCTAssertEqual(relief.records(), [])
    }

    func testAPhoneThatWentByItselfIsNeitherClosedNorSpared() async {
        let machine = machine()
        let relief = relief(on: machine)
        await relief.open()
        machine.remove([10], freeing: 0)
        await relief.confirm()

        guard case .finished(let result) = relief.phase else { return XCTFail("\(relief.phase)") }
        XCTAssertEqual(result, ReliefResult(closed: [], spared: [], failures: [], record: nil))
    }

    func testAnUntickedPhoneStays() async {
        let relief = relief(on: machine())
        await relief.open()
        relief.findings.map { relief.toggle($0.candidates[0]) }
        XCTAssertTrue(relief.selection.isEmpty)
        await relief.confirm()
        XCTAssertEqual(relief.phase, .review)
        XCTAssertTrue(closed.isEmpty)
    }

    func testWhatDoesNotGoIsSaidAndNotCounted() async {
        let refused = relief(on: machine()) { _ in "refused" }
        await refused.open()
        await refused.confirm()
        guard case .finished(let result) = refused.phase else { return XCTFail("\(refused.phase)") }
        XCTAssertEqual(result.failures, ["refused"])
        XCTAssertTrue(result.closed.isEmpty)
        XCTAssertNil(result.record)

        let stubborn = relief(on: machine()) { _ in nil }
        await stubborn.open()
        await stubborn.confirm()
        guard case .finished(let left) = stubborn.phase else { return XCTFail("\(stubborn.phase)") }
        XCTAssertEqual(left.failures, [L("relief.still_running", Self.idle)])
        XCTAssertTrue(left.closed.isEmpty)
    }

    func testTheListDoesNotChangeUnderTheHand() async {
        let machine = machine()
        let relief = relief(on: machine)
        await relief.open()
        machine.remove([10], freeing: 0)
        await relief.refresh()
        XCTAssertEqual(relief.findings?.candidates.count, 1)
        relief.dismiss()
        await relief.refresh()
        XCTAssertEqual(relief.findings?.candidates.count, 0)
    }

    func testAMachineThatCannotBeReadSaysSo() async {
        let machine = machine()
        let relief = relief(on: machine)
        machine.fallSilent()
        await relief.open()
        guard case .unreadable = relief.phase else { return XCTFail("\(relief.phase)") }
        relief.dismiss()
        XCTAssertEqual(relief.phase, .idle)
    }

    func testItLooksOnlyWhileSomebodyWatches() async {
        let relief = relief(on: machine())
        relief.startWatching()
        relief.startWatching()
        while relief.findings == nil { await Task.yield() }
        relief.stopWatching()
        relief.stopWatching()
        relief.stopWatching()
        XCTAssertEqual(relief.idleBytes, 9_000_000_000)
    }

    // MARK: - What the screens draw from it

    func testTheRingSaysWhatIsIdleOrHowFullItIs() {
        func load(spilled: Int64) -> MemoryLoad {
            MemoryLoad(usedBytes: 47_000_000_000, totalBytes: 48_000_000_000, spilledBytes: spilled)
        }
        let idle = MemoryRing.Readout(load: load(spilled: 24_000_000_000), idleBytes: 9_000_000_000)
        XCTAssertEqual(idle.text, Int64(9_000_000_000).formattedBytes)
        XCTAssertEqual(idle.spilledFraction, 0.5)
        let quiet = MemoryRing.Readout(load: load(spilled: 400_000_000), idleBytes: 0)
        XCTAssertEqual(quiet.text, L("gauge.percent", 98))
        XCTAssertEqual(quiet.spilledFraction, 0, "the little every Mac keeps on the disk is not a second lap")
        let flooded = MemoryRing.Readout(load: load(spilled: 90_000_000_000), idleBytes: 0)
        XCTAssertEqual(flooded.spilledFraction, 1, "a full turn at most")
        XCTAssertEqual(MemoryRing.Readout(load: nil, idleBytes: 0).text, " ", "nothing is claimed before a reading")
    }

    func testACardNamesTheHeaviestAndCountsTheRest() async {
        let relief = relief(on: Machine(Dictionary(uniqueKeysWithValues: (1...5).map {
            (pid_t($0), (UUID().uuidString, Int64($0 * 1_000), 9.0))
        })))
        await relief.open()
        let candidates = relief.findings?.candidates ?? []
        XCTAssertEqual(candidates.count, 5)
        let summary = ReliefSummary(candidates)
        XCTAssertEqual(summary.named.map(\.bytes), [5_000_000_000, 4_000_000_000])
        XCTAssertEqual(summary.others.count, 3)
        XCTAssertEqual(summary.others.bytes, 6_000_000_000)
        XCTAssertEqual(ReliefSummary(Array(candidates.prefix(3))).named.count, 3)
        XCTAssertEqual(ReliefSummary(Array(candidates.prefix(3))).others.count, 0)
    }

    func testEverySortHasASignThatExists() {
        let kinds: [MemoryHolder.Kind] = [
            .application(bundlePath: "/Applications/A.app"), .simulator(udid: "", deviceSet: ""), .sharedService,
            .androidDevice(nil), .agentSession, .buildHelper, .leftover, .program, .family,
        ]
        let phones = ["iPad mini", "Apple Watch Ultra 3", "Apple TV 4K", "Apple Vision Pro"].map {
            MemoryHolder(id: "a", name: $0, kind: .simulator(udid: "", deviceSet: ""), processes: []).symbolName
        }
        XCTAssertEqual(Set(phones).count, phones.count)
        for name in kinds.map({ MemoryHolder(id: "a", name: "a", kind: $0, processes: []).symbolName }) + phones {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }
}
