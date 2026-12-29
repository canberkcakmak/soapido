import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class BackgroundWatchNoticeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func readings(_ pressure: MemoryPressure) -> LiveReadings {
        LiveReadings(
            processor: .measured(0.1),
            memory: .measured(MemoryReading(usedBytes: 1, totalBytes: 48_000_000_000, pressure: pressure)),
            disk: .measured(DiskReading(freeBytes: 500_000_000_000, totalBytes: 1_000_000_000_000)),
            network: .pending
        )
    }

    private let chrome = RunningProcess(
        pid: 4242, name: "Google Chrome", path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        footprintBytes: 14_000_000_000, startTime: 1_799_000_000, canSignal: true
    )

    @MainActor
    private final class Harness {
        var pressure: MemoryPressure = .normal
        var now: Date
        let notifier = RecordingNotifier()
        let preferences: Preferences
        var watch: BackgroundWatch!

        init(now: Date, defaults: UserDefaults = InMemoryDefaults()) {
            self.now = now
            preferences = Preferences(defaults: defaults)
        }
    }

    private func harness(
        processes: [RunningProcess], cleaners: [any Cleaner] = [], defaults: UserDefaults = InMemoryDefaults()
    ) -> Harness {
        let harness = Harness(now: start, defaults: defaults)
        let store = CleanerStore(cleaners: cleaners, runningProcesses: { processes })
        harness.watch = BackgroundWatch(
            store: store,
            preferences: harness.preferences,
            notify: harness.notifier,
            now: { [unowned harness] in harness.now },
            readings: { [unowned harness] in Self.readings(harness.pressure) },
            readDocker: { throw DockerEndpointError.unsupportedHost("tcp://elsewhere") }
        )
        return harness
    }

    func testAShortageIsSaidOnceWhileItLastsAndAgainOnlyAfterTheQuietPeriod() async {
        let harness = harness(processes: [chrome])

        harness.pressure = .warning
        await harness.watch.speakOfShortages()
        await harness.watch.speakOfShortages()
        XCTAssertEqual(harness.notifier.posted.map(\.kind), [.memory])
        XCTAssertEqual(harness.notifier.posted.first?.restartBundlePath, "/Applications/Google Chrome.app")

        harness.pressure = .normal
        await harness.watch.speakOfShortages()
        harness.now = start.addingTimeInterval(3_600)
        harness.pressure = .warning
        await harness.watch.speakOfShortages()
        XCTAssertEqual(harness.notifier.posted.count, 1, "back within the hour: not said again")

        harness.pressure = .normal
        await harness.watch.speakOfShortages()
        harness.now = start.addingTimeInterval(MachineNotices.quietPeriod + 60)
        harness.pressure = .warning
        await harness.watch.speakOfShortages()
        XCTAssertEqual(harness.notifier.posted.count, 2)
    }

    func testNothingIsSaidWhenTheNoticesAreOff() async {
        let harness = harness(processes: [chrome])
        harness.preferences.sendsMachineNotices = false
        harness.pressure = .critical

        await harness.watch.speakOfShortages()

        XCTAssertEqual(harness.notifier.posted, [])
    }

    func testOnlyWhatNeedsNoApprovalIsPromised() async {
        func row(_ id: String, _ bytes: Int64, _ risk: RiskTier) -> CleanupItem {
            CleanupItem(
                id: id, groupID: CacheGroup.simulator, title: id, path: URL(fileURLWithPath: "/tmp/\(id)"),
                dimension: .disk, logicalBytes: bytes, reclaimableBytes: bytes, evidence: .certain, risk: risk,
                method: .trash, reversibility: .trash, warning: nil, preconditions: []
            )
        }
        let cache = FixtureCleaner(
            id: ScanModule.cache.id, title: "", joinsDimensionCleanup: true,
            items: [row("ready", 30_000_000_000, .on), row("phone", 90_000_000_000, .off)], duration: .zero
        )
        let harness = harness(processes: [], cleaners: [cache])
        harness.preferences.watchInterval = .daily

        await harness.watch.lookIfDue()

        XCTAssertEqual(harness.notifier.said, [30_000_000_000])
    }

    func testARelaunchDoesNotRepeatWhatWasJustSaid() async {
        let store = InMemoryDefaults.Store()
        let first = harness(processes: [chrome], defaults: InMemoryDefaults(store: store))
        first.pressure = .warning
        await first.watch.speakOfShortages()

        let relaunched = harness(processes: [chrome], defaults: InMemoryDefaults(store: store))
        relaunched.now = start.addingTimeInterval(600)
        relaunched.pressure = .warning
        await relaunched.watch.speakOfShortages()

        XCTAssertEqual(first.notifier.posted.count, 1)
        XCTAssertEqual(relaunched.notifier.posted, [])
    }
}

@MainActor
final class RecordingNotifier: WatchNotifying {
    private(set) var posted: [MachineNotice] = []
    private(set) var said: [Int64] = []

    func requestPermission() async -> Bool { true }
    func isPermitted() async -> Bool? { true }
    func say(reclaimableBytes: Int64) async { said.append(reclaimableBytes) }
    func post(_ notice: MachineNotice) async { posted.append(notice) }
}
