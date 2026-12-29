import XCTest
@testable import CleanerKit

final class ReliefFinderTests: XCTestCase {
    private static let runtime = "/Library/Developer/CoreSimulator/Volumes/iOS/iOS 27.3.simruntime/Contents/Resources/RuntimeRoot"
    private static let devices = "/Users/someone/Library/Developer/CoreSimulator/Devices"
    private static let udid = "02A851B3-518F-4A31-80D4-F44CB54DEB18"
    private static let emulator = "/Users/someone/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless"
    private static let java = "/Library/Java/bin/java"
    private static let claude = "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe"
    private static let gradle = "org.gradle.launcher.daemon.bootstrap.GradleDaemon 9.2.1"

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func hoursAgo(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }

    private func process(
        _ pid: pid_t,
        _ path: String,
        megabytes: Int64 = 500,
        parent: pid_t = 1,
        openedHoursAgo: Double = 48,
        seconds: TimeInterval = 100,
        terminal: Bool = false,
        canSignal: Bool = true
    ) -> RunningProcess {
        RunningProcess(
            pid: pid,
            name: (path as NSString).lastPathComponent,
            path: path,
            footprintBytes: megabytes * 1_000_000,
            processorSeconds: seconds,
            startTime: hoursAgo(openedHoursAgo).timeIntervalSince1970,
            canSignal: canSignal,
            hasTerminal: terminal,
            parentPID: parent
        )
    }

    private func look(
        _ processes: [RunningProcess],
        busy: [pid_t: TimeInterval] = [:],
        launches: [pid_t: ProcessLaunch] = [:],
        sessions: [pid_t: ClaudeSession] = [:],
        daemons: [pid_t: MemoryHolder.Activity] = [:],
        simulatorUsed: Date? = nil,
        androidTouched: Date? = nil,
        ports: [pid_t: [UInt16]] = [:],
        lastInFront: [String: Date] = [:]
    ) -> ReliefFindings {
        let earlier = processes.map { process in
            RunningProcess(
                pid: process.pid, name: process.name, path: process.path, footprintBytes: process.footprintBytes,
                processorSeconds: (process.processorSeconds ?? 0) - (busy[process.pid] ?? 0),
                startTime: process.startTime, canSignal: process.canSignal, parentPID: process.parentPID
            )
        }
        return ReliefFinder(
            details: ProcessDetails(
                launch: { launches[$0] ?? ProcessLaunch() },
                workingDirectory: { _ in nil },
                simulator: { _ in SimulatorLabel(name: "iPhone 18", runtimeIdentifier: nil) },
                claudeSession: { process, _ in sessions[process.pid] },
                gradleDaemon: { pid, _ in daemons[pid] }
            ),
            devices: DeviceUse(simulator: { _ in simulatorUsed }, android: { _ in androidTouched }),
            listeningPorts: { ports[$0] ?? [] },
            own: 99_999
        ).look(
            at: processes,
            since: ProcessorUse(earlier, at: now.addingTimeInterval(-10)),
            lastInFront: lastInFront,
            now: now
        )
    }

    // MARK: - Phones

    private func phone(appOpenedHoursAgo: Double = 30) -> [RunningProcess] {
        [
            process(10, Self.runtime + "/sbin/launchd_sim", megabytes: 20),
            process(11, Self.runtime + "/usr/libexec/backboardd", megabytes: 900, parent: 10),
            process(
                12, "\(Self.devices)/\(Self.udid)/data/Containers/Bundle/Application/9B/App.app/App",
                megabytes: 700, parent: 10, openedHoursAgo: appOpenedHoursAgo
            ),
        ]
    }

    private let phoneLaunch: [pid_t: ProcessLaunch] = [
        10: ProcessLaunch(arguments: ["launchd_sim", "\(devices)/\(udid)/data/var/run/launchd_bootstrap.plist"]),
    ]

    func testAPhoneNobodyHasUsedForHoursIsOfferedWithATick() throws {
        let findings = look(phone(), launches: phoneLaunch, simulatorUsed: hoursAgo(4))

        let candidate = try XCTUnwrap(findings.candidates.first)
        XCTAssertEqual(findings.candidates.count, 1)
        XCTAssertEqual(candidate.holder.name, "iPhone 18")
        XCTAssertEqual(candidate.reason, .unused(since: hoursAgo(4)))
        XCTAssertTrue(candidate.isIdle)
        XCTAssertEqual(findings.idleBytes, 1_620_000_000)
        XCTAssertTrue(findings.inUse.isEmpty)
    }

    func testAPhoneInUseIsCountedAndNeverOffered() {
        let used = look(phone(), launches: phoneLaunch, simulatorUsed: hoursAgo(0.5))
        XCTAssertTrue(used.candidates.isEmpty)
        XCTAssertEqual(used.inUse.map(\.count), [1])
        XCTAssertEqual(used.inUse.first?.bytes, 1_620_000_000)

        let opened = look(phone(appOpenedHoursAgo: 0.2), launches: phoneLaunch, simulatorUsed: hoursAgo(4))
        XCTAssertTrue(opened.candidates.isEmpty, "an application opened on it twelve minutes ago")

        let working = look(phone(), busy: [12: 5], launches: phoneLaunch, simulatorUsed: hoursAgo(4))
        XCTAssertTrue(working.candidates.isEmpty, "its application uses half a core")

        let silent = look(phone(), launches: phoneLaunch, simulatorUsed: nil)
        XCTAssertEqual(silent.candidates.map(\.reason), [.unused(since: hoursAgo(30))], "the application on it still says")
        let nothing = look(Array(phone().dropLast()), launches: phoneLaunch, simulatorUsed: nil)
        XCTAssertTrue(nothing.candidates.isEmpty, "nothing says when it was used")
    }

    func testAPhoneLeftOpenOnAnApplicationIsStillUnused() {
        let findings = look(phone(), busy: [11: 4, 12: 1], launches: phoneLaunch, simulatorUsed: hoursAgo(4))
        XCTAssertEqual(findings.candidates.map(\.isIdle), [true])
    }

    func testAPhoneIsNotTickedWhileItsWindowsAreBeingUsed() {
        let path = "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"
        let used = look(phone(), launches: phoneLaunch, simulatorUsed: hoursAgo(4), lastInFront: [path: hoursAgo(0.3)])
        XCTAssertEqual(used.candidates.map(\.isIdle), [false])
        let left = look(phone(), launches: phoneLaunch, simulatorUsed: hoursAgo(4), lastInFront: [path: hoursAgo(3)])
        XCTAssertEqual(left.candidates.map(\.isIdle), [true])
    }

    func testAnAndroidPhoneIsAskedWhenItWasLastTouched() {
        let phone = process(40, Self.emulator, megabytes: 8_000)
        let bridge = process(41, "/Users/someone/Library/Android/sdk/platform-tools/adb", megabytes: 10)
        let launches = [pid_t(40): ProcessLaunch(arguments: [Self.emulator, "-avd", "tablet", "-port", "5600"])]

        XCTAssertEqual(
            look([phone, bridge], launches: launches, androidTouched: hoursAgo(5)).candidates.map(\.reason),
            [.unused(since: hoursAgo(5))]
        )
        XCTAssertTrue(look([phone, bridge], launches: launches, androidTouched: hoursAgo(0.1)).candidates.isEmpty)
        XCTAssertTrue(look([phone, bridge], launches: launches, androidTouched: nil).candidates.isEmpty, "it did not answer")
        XCTAssertTrue(
            look([phone], launches: launches, androidTouched: hoursAgo(5)).candidates.isEmpty,
            "asking would start Android's bridge"
        )
    }

    func testAPhoneSwitchedOnAMomentAgoIsWaitingToBeUsed() {
        let phone = process(40, Self.emulator, megabytes: 8_000, openedHoursAgo: 0.2)
        let bridge = process(41, "/sdk/platform-tools/adb", megabytes: 10)
        let launches = [pid_t(40): ProcessLaunch(arguments: [Self.emulator, "-avd", "tablet"])]
        XCTAssertTrue(look([phone, bridge], launches: launches, androidTouched: hoursAgo(9)).candidates.isEmpty)
    }

    // MARK: - Chats

    func testAChatIsOfferedOnceItWaitsAndTickedOnlyAfterADay() {
        func chat(_ activity: MemoryHolder.Activity?, busy: TimeInterval = 0) -> ReliefFindings {
            look(
                [
                    process(60, Self.claude, terminal: true),
                    process(61, "/opt/homebrew/bin/node", megabytes: 60, parent: 60, terminal: true),
                ],
                busy: [61: busy],
                sessions: [60: ClaudeSession(title: "a chat", activity: activity)]
            )
        }
        XCTAssertEqual(chat(.idle(since: hoursAgo(30))).candidates.map(\.isIdle), [true])
        XCTAssertEqual(chat(.idle(since: hoursAgo(3))).candidates.map(\.isIdle), [false])
        XCTAssertTrue(chat(.idle(since: hoursAgo(0.5))).candidates.isEmpty)
        XCTAssertTrue(chat(.working).candidates.isEmpty)
        XCTAssertTrue(chat(nil).candidates.isEmpty, "one that does not say is not closed")
        XCTAssertTrue(chat(.idle(since: hoursAgo(30)), busy: 2).candidates.isEmpty, "something it started works")
        XCTAssertEqual(chat(.working).inUse.map(\.count), [1])
    }

    func testAChatWithoutAWindowIsNotALeftoverWhileItWorks() {
        func chat(_ activity: MemoryHolder.Activity) -> ReliefFindings {
            look([process(60, Self.claude)], sessions: [60: ClaudeSession(title: "a chat", activity: activity)])
        }
        XCTAssertTrue(chat(.working).candidates.isEmpty)
        XCTAssertEqual(chat(.idle(since: hoursAgo(30))).candidates.map(\.reason), [.leftBehind])
        XCTAssertEqual(chat(.idle(since: hoursAgo(30))).candidates.map(\.isIdle), [false])
    }

    // MARK: - Compilers

    func testACompilerIsOfferedOnlyWhileNothingIsBeingBuilt() {
        let daemon = process(70, Self.java, megabytes: 2_000)
        let launches = [pid_t(70): ProcessLaunch(arguments: [Self.java, Self.gradle])]
        XCTAssertEqual(look([daemon], launches: launches).candidates.map(\.reason), [.resting])
        XCTAssertTrue(look([daemon], busy: [70: 3], launches: launches).candidates.isEmpty)

        let build = process(71, Self.java, megabytes: 80)
        let building = launches.merging([
            71: ProcessLaunch(arguments: [Self.java, "-classpath", "gradle-wrapper.jar", "org.gradle.wrapper.GradleWrapperMain", "assemble"]),
        ]) { first, _ in first }
        XCTAssertTrue(look([daemon, build], launches: building).candidates.isEmpty)

        let fresh = process(70, Self.java, megabytes: 2_000, openedHoursAgo: 0.1)
        XCTAssertTrue(look([fresh], launches: launches).candidates.isEmpty)
    }

    func testACompilerThatSaysItIsIdleIsOfferedDuringAnotherBuild() {
        let processes = [
            process(70, Self.java, megabytes: 4_000),
            process(72, Self.java, megabytes: 3_000),
            process(73, Self.java, megabytes: 2_000),
        ]
        let launches: [pid_t: ProcessLaunch] = [
            70: ProcessLaunch(arguments: [Self.java, Self.gradle]),
            72: ProcessLaunch(arguments: [Self.java, Self.gradle]),
            73: ProcessLaunch(arguments: [Self.java, "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"]),
        ]
        func offered(_ first: MemoryHolder.Activity, busy: [pid_t: TimeInterval] = [:]) -> [Int64] {
            look(processes, busy: busy, launches: launches, daemons: [70: first, 72: .working]).candidates.map(\.bytes)
        }
        XCTAssertEqual(offered(.idle(since: hoursAgo(1))), [4_000_000_000], "neither the busy one nor Kotlin, which does not say")
        XCTAssertTrue(offered(.idle(since: hoursAgo(0.1))).isEmpty, "its build ended six minutes ago")
        XCTAssertTrue(offered(.idle(since: hoursAgo(1)), busy: [70: 3]).isEmpty, "it works all the same")
        XCTAssertTrue(offered(.working).isEmpty)
    }

    func testKotlinRestsOnlyOnceTheLastBuildIsBehindIt() {
        let processes = [process(70, Self.java, megabytes: 4_000), process(73, Self.java, megabytes: 2_000)]
        let launches: [pid_t: ProcessLaunch] = [
            70: ProcessLaunch(arguments: [Self.java, Self.gradle]),
            73: ProcessLaunch(arguments: [Self.java, "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"]),
        ]
        func offered(_ hours: Double) -> Int {
            look(processes, launches: launches, daemons: [70: .idle(since: hoursAgo(hours))]).candidates.count
        }
        XCTAssertEqual(offered(0.1), 0)
        XCTAssertEqual(offered(1), 2)
    }

    // MARK: - Applications

    func testALargeApplicationNobodyHasLookedAtWaitsForTheirTick() {
        let path = "/Applications/Figma.app"
        let figma = process(80, path + "/Contents/MacOS/Figma", megabytes: 1_200)
        XCTAssertEqual(look([figma], lastInFront: [path: hoursAgo(9)]).candidates.map(\.isIdle), [false])
        XCTAssertTrue(look([figma], lastInFront: [path: hoursAgo(2)]).candidates.isEmpty)
        XCTAssertTrue(look([figma]).candidates.isEmpty, "nobody knows when it was last in front")
        let small = process(80, path + "/Contents/MacOS/Figma", megabytes: 200)
        XCTAssertTrue(look([small], lastInFront: [path: hoursAgo(9)]).candidates.isEmpty)
    }

    func testAnApplicationSomethingElseRunsUnderIsNotOffered() {
        let path = "/Applications/iTerm.app"
        let findings = look([
            process(90, path + "/Contents/MacOS/iTerm2", megabytes: 900),
            process(91, "/bin/zsh", megabytes: 5, parent: 90),
            process(92, Self.claude, parent: 91),
        ], sessions: [92: ClaudeSession(title: "a chat", activity: .working)], lastInFront: [path: hoursAgo(20)])
        XCTAssertTrue(findings.candidates.isEmpty)
    }

    // MARK: - Leftovers

    func testABrowserNothingCanReachIsTickedAndOneOnAKnownPortIsNot() {
        let path = "/Users/someone/Library/Caches/ms-playwright/chromium-1234/Chromium.app/Contents/MacOS/Chromium"
        let browser = [process(100, path, megabytes: 300), process(101, path + " Helper", megabytes: 200, parent: 100)]
        let driven = [pid_t(100): ProcessLaunch(arguments: [path, "--headless", "--remote-debugging-pipe"])]
        let open = [pid_t(100): ProcessLaunch(arguments: [path, "--headless", "--remote-debugging-port=9222"])]

        let left = look(browser, launches: driven)
        XCTAssertEqual(left.candidates.map(\.isIdle), [true])
        XCTAssertEqual(left.candidates.map(\.bytes), [500_000_000], "with everything under it, and counted once")
        XCTAssertEqual(look(browser, launches: open).candidates.map(\.isIdle), [false])
        XCTAssertEqual(look(browser, busy: [100: 6], launches: driven).candidates.map(\.isIdle), [false])
    }

    func testAServerASessionLeftRunningWaitsForTheTick() {
        let server = process(110, "/opt/homebrew/bin/node", megabytes: 600)
        let launch = ProcessLaunch(
            arguments: ["node", "vite"],
            environment: ["CLAUDECODE": "1", "CLAUDE_CODE_MESSAGING_SOCKET": "/tmp/cc-socks/4242.sock"]
        )
        let findings = look([server], launches: [110: launch], ports: [110: [5173]])
        XCTAssertEqual(findings.candidates.map(\.reason), [.leftBehind])
        XCTAssertEqual(findings.candidates.map(\.isIdle), [false])
    }

    // MARK: - What it leaves out

    func testNothingSmallAndNothingOfAnotherUserIsOffered() {
        let small = [
            process(10, Self.runtime + "/sbin/launchd_sim", megabytes: 20),
        ]
        XCTAssertTrue(look(small, launches: phoneLaunch, simulatorUsed: hoursAgo(40)).candidates.isEmpty)
        let foreign = phone().map {
            RunningProcess(
                pid: $0.pid, name: $0.name, path: $0.path, footprintBytes: $0.footprintBytes,
                processorSeconds: 100, startTime: $0.startTime, canSignal: false, parentPID: $0.parentPID
            )
        }
        XCTAssertTrue(look(foreign, launches: phoneLaunch, simulatorUsed: hoursAgo(40)).candidates.isEmpty)
    }

    // MARK: - Readers

    func testTheHomeScreensRecordSaysWhenAPhoneWasLastUsed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let records = folder.appendingPathComponent("data/Library/FrontBoard")
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(SimulatorUse.lastUsed(deviceFolder: folder))

        for (name, date) in [("applicationState.db", hoursAgo(9)), ("applicationState.db-wal", hoursAgo(4))] {
            let file = records.appendingPathComponent(name)
            try Data().write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        XCTAssertEqual(SimulatorUse.lastUsed(deviceFolder: folder), hoursAgo(4))
    }

    func testAndroidsReportIsReadForTheLatestTouch() throws {
        let report = """
          mWakefulness=Awake
          lastUserActivityTime=77239305 (19925766 ms ago)
          lastUserActivityTimeNoChangeLights=78726310 (18438761 ms ago)
          mLastSleepTime=0 (97165071 ms ago)
        """
        XCTAssertEqual(AndroidUse.millisecondsSinceTouch(in: report), 18_438_761)
        XCTAssertNil(AndroidUse.millisecondsSinceTouch(in: "error: device offline"))
        XCTAssertNil(AndroidUse.millisecondsSinceTouch(in: "lastUserActivityTime=0 (never)"))
    }

    func testAProgramThatNeverAnswersIsStopped() throws {
        let started = Date()
        let output = try CommandRunner(timeLimit: 0.3).run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["600"])
        XCTAssertFalse(output.succeeded)
        XCTAssertLessThan(Date().timeIntervalSince(started), 300)
    }
}
