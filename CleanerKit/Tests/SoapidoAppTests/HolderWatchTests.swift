@testable import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class HolderWatchTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private nonisolated static let launcher = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Resources/bin/launchd_sim"
    private nonisolated static let devices = "/Users/someone/Library/Developer/CoreSimulator/Devices/"
    private nonisolated static let phones = [
        pid_t(10): "11111111-1111-1111-1111-111111111111", pid_t(20): "22222222-2222-2222-2222-222222222222",
    ]

    private static let details = ProcessDetails(
        launch: { pid in
            ProcessLaunch(arguments: ["launchd_sim", devices + (phones[pid] ?? "") + "/data/var/run/launchd_bootstrap.plist"])
        },
        workingDirectory: { _ in nil },
        simulator: { SimulatorLabel(name: $0.hasSuffix("1") ? "iPhone 17" : "iPad mini", runtimeIdentifier: nil) },
        claudeSession: { _, _ in nil }
    )

    private func process(_ pid: pid_t, _ path: String, gigabytes: Int64, seconds: Double) -> RunningProcess {
        RunningProcess(
            pid: pid, name: (path as NSString).lastPathComponent, path: path,
            footprintBytes: gigabytes * 1_000_000_000, processorSeconds: seconds,
            startTime: start.timeIntervalSince1970, canSignal: true
        )
    }

    private func reading(
        _ processes: [RunningProcess], after seconds: TimeInterval = 0, ticks: ProcessorTicks? = nil
    ) -> HolderReading {
        HolderReading(
            holders: MemoryHolders.heaviest(processes, details: Self.details),
            use: ProcessorUse(processes, at: start.addingTimeInterval(seconds)),
            ticks: ticks
        )
    }

    private func machine(spotify: Double, phone: Double, idle: Double = 0) -> [RunningProcess] {
        [
            process(1, "/Applications/Spotify.app/Contents/MacOS/Spotify", gigabytes: 1, seconds: spotify),
            process(10, Self.launcher, gigabytes: 6, seconds: phone),
            process(20, Self.launcher, gigabytes: 2, seconds: 0),
            process(30, "/usr/local/bin/sleeper", gigabytes: 4, seconds: idle),
        ]
    }

    func testByMemoryTheHeaviestComesFirstAndTheRestIsMeasuredAgainstIt() {
        let lines = reading(machine(spotify: 0, phone: 0)).lines(by: .memory, since: nil, limit: 12)

        XCTAssertEqual(lines.map(\.holder.name), [L("memory.family.simulators"), "sleeper", "Spotify"])
        XCTAssertEqual(lines.map(\.share), [1, 0.5, 0.125])
        XCTAssertEqual(lines[0].figure, Int64(8_000_000_000).formattedBytes)
        XCTAssertEqual(lines[0].parts.map(\.holder.name), ["iPhone 17", "iPad mini"])
        XCTAssertEqual(lines[0].parts.map(\.share), [0.75, 0.25], "members stand on the list's own scale")
    }

    func testByProcessorOnlyWhatWorkedBetweenTwoReadingsIsListed() {
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        let before = reading(machine(spotify: 100, phone: 50, idle: 900))
        let now = reading(machine(spotify: 100 + 2 * cores, phone: 50 + cores, idle: 900), after: 10)

        XCTAssertEqual(now.lines(by: .processor, since: nil, limit: 12), [], "one reading says nothing about use")
        let lines = now.lines(by: .processor, since: before, limit: 12)
        XCTAssertEqual(lines.map(\.holder.name), ["Spotify", L("memory.family.simulators")])
        XCTAssertEqual(lines.map(\.figure), [L("gauge.percent", 20), L("gauge.percent", 10)])
        XCTAssertEqual(lines[1].parts.map(\.holder.name), ["iPhone 17"], "a phone that rests is not a user of the processor")
        XCTAssertEqual(lines[1].share, 0.5, accuracy: 0.001)
    }

    func testWhatNoHolderAccountsForIsMacOSItself() throws {
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        let before = reading(machine(spotify: 0, phone: 0), ticks: ProcessorTicks(busy: 0, idle: 0))
        let now = reading(machine(spotify: 2 * cores, phone: 0), after: 10, ticks: ProcessorTicks(busy: 50, idle: 50))
        let covered = reading(machine(spotify: 5 * cores, phone: 0), after: 10, ticks: ProcessorTicks(busy: 50, idle: 50))

        XCTAssertEqual(try XCTUnwrap(now.systemProcessorShare(since: before)), 0.3, accuracy: 0.001)
        XCTAssertNil(covered.systemProcessorShare(since: before))
    }

    func testMacOSsOwnProgramsAreNotOfferedAsTheBusyOnes() throws {
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        func reading(daemon: Double, after seconds: TimeInterval, ticks: ProcessorTicks) -> HolderReading {
            self.reading(
                machine(spotify: 0, phone: 0)
                    + [process(40, "/System/Library/PrivateFrameworks/TCC.framework/Support/tccd", gigabytes: 1, seconds: daemon)],
                after: seconds, ticks: ticks
            )
        }
        let before = reading(daemon: 0, after: 0, ticks: ProcessorTicks(busy: 0, idle: 0))
        let now = reading(daemon: 2 * cores, after: 10, ticks: ProcessorTicks(busy: 20, idle: 80))

        XCTAssertEqual(now.lines(by: .processor, since: before, limit: 12), [])
        XCTAssertEqual(try XCTUnwrap(now.systemProcessorShare(since: before)), 0.2, accuracy: 0.001)
        XCTAssertTrue(now.lines(by: .memory, since: nil, limit: 12).contains { $0.holder.name == "tccd" })
    }

    func testProcessorUseIsKnownFromTheSecondReadingAndForgottenOverAPause() async {
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        var taken = 0
        var waits: [Duration] = []
        var resume: CheckedContinuation<Void, Never>?
        let watch = HolderWatch(wait: { duration in
            waits.append(duration)
            await withCheckedContinuation { resume = $0 }
        })
        let read: HolderWatch.Read = {
            taken += 1
            return self.reading(self.machine(spotify: Double(taken) * cores, phone: 0), after: Double(taken) * 10)
        }
        func waitForReading(_ count: Int) async {
            for _ in 0..<1_000 where waits.count < count { await Task.yield() }
            XCTAssertEqual(waits.count, count)
        }

        watch.start(reading: read)
        await waitForReading(1)
        XCTAssertEqual(watch.lines(by: .memory, limit: 12).count, 3)
        XCTAssertEqual(watch.lines(by: .processor, limit: 12), [])
        resume?.resume()
        await waitForReading(2)
        XCTAssertEqual(watch.lines(by: .processor, limit: 12).map(\.holder.name), ["Spotify"])
        XCTAssertEqual(waits, [HolderWatch.primingInterval, HolderWatch.interval])

        watch.stop()
        resume?.resume()
        watch.start(reading: read)
        await waitForReading(3)
        XCTAssertEqual(watch.lines(by: .processor, limit: 12), [], "an hour's use is not this minute's")
        XCTAssertEqual(watch.lines(by: .memory, limit: 12).count, 3)
        watch.stop()
        resume?.resume()
    }

    // MARK: - What a line says

    private func session(_ activity: MemoryHolder.Activity?) -> MemoryHolder {
        MemoryHolder(
            id: "root:1", name: "Disk", detail: NSHomeDirectory() + "/Documents/disk", activity: activity,
            kind: .agentSession, processes: [process(1, "/usr/local/bin/claude", gigabytes: 1, seconds: 0)]
        )
    }

    func testASessionSaysWhereItWorksAndSinceWhenItRests() {
        let now = start.addingTimeInterval(3 * 86_400)
        let rested = now.addingTimeInterval(-2 * 86_400)

        XCTAssertEqual(
            session(.idle(since: rested)).detailLine(now: now),
            "~/Documents/disk · " + L("memory.session.idle", RelativeAge.text(for: rested, now: now))
        )
        XCTAssertEqual(session(.working).detailLine(now: now), "~/Documents/disk · " + L("memory.session.working"))
        XCTAssertEqual(
            session(nil).detailLine(now: now),
            "~/Documents/disk · " + L("memory.opened", RelativeAge.text(for: start, now: now))
        )
    }

    func testAProgramCarriesItsFolderInItsName() {
        let program = MemoryHolder(
            id: "pid:2", name: "node", detail: "/Users/someone/Documents/site",
            kind: .program, processes: [process(2, "/opt/homebrew/bin/node", gigabytes: 1, seconds: 0)]
        )

        XCTAssertEqual(program.fullName, "node · site")
        XCTAssertEqual(session(.working).fullName, "Disk")
    }

    func testOnlySessionsLeftForADayAreClosedTogether() {
        let now = start
        let parts = [
            session(.working), session(nil),
            session(.idle(since: now.addingTimeInterval(-23 * 3_600))),
            session(.idle(since: now.addingTimeInterval(-25 * 3_600))),
        ]
        let family = MemoryHolder(
            id: "family", name: "Claude Code", kind: .family, processes: parts.flatMap(\.processes), parts: parts
        )

        XCTAssertEqual(family.closableParts(now: now).map(\.activity), [parts[3].activity])
        XCTAssertEqual(family.memberCount, 4)
        XCTAssertTrue(family.holdsSessions)
    }

    // MARK: - Closing

    private struct Refused: LocalizedError {
        var errorDescription: String? { "refused" }
    }

    private func store(closer: HolderCloser) -> CleanerStore {
        CleanerStore(
            cleaners: [],
            runningProcesses: { [] },
            holderCloser: closer,
            removalLog: RemovalLog(directory: FileManager.default.temporaryDirectory.appendingPathComponent("no-log"))
        )
    }

    func testWhatCannotBeClosedIsNamedAndTheRestStillCloses() async {
        let programs = [
            MemoryHolder(id: "1", name: "stubborn", kind: .program, processes: [process(1, "/bin/a", gigabytes: 1, seconds: 0)]),
            MemoryHolder(id: "2", name: "willing", kind: .program, processes: [process(2, "/bin/b", gigabytes: 1, seconds: 0)]),
        ]
        let asked = Asked()
        let store = store(closer: HolderCloser(
            runner: CommandRunner(),
            ask: { processes in
                processes.forEach { asked.append($0.pid) }
                if processes[0].pid == 1 { throw Refused() }
            }
        ))

        await store.close(programs)

        XCTAssertEqual(asked.pids.sorted(), [1, 2])
        XCTAssertEqual(store.processError, L("memory.close_failed", "stubborn", "refused"))

        await store.end(programs[1])

        XCTAssertNil(store.processError)
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [pid_t] = []

        var pids: [pid_t] { lock.withLock { asked } }

        func append(_ pid: pid_t) { lock.withLock { asked.append(pid) } }
    }
}
