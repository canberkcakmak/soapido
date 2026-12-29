import XCTest
@testable import CleanerKit

final class HolderFamiliesTests: XCTestCase {
    private static let runtime = "/private/var/run/com.apple.security.cryptexd/mnt/com.apple.iPhoneOS.SimulatorRuntime-v24.3.64.0.kSlNLn/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.3.simruntime/Contents/Resources/RuntimeRoot"
    private static let devices = "/Users/someone/Library/Developer/CoreSimulator/Devices"
    private static let iPad = "02A851B3-518F-4A31-80D4-F44CB54DEB18"
    private static let iPhone = "C8C06082-57B4-4F34-ABA2-D2FF36E4D019"
    private static let launcher = runtime + "/sbin/launchd_sim"
    private static let emulator = "/Users/someone/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless"
    private static let java = "/Users/someone/Library/Java/JavaVirtualMachines/ms-21.0.9/Contents/Home/bin/java"
    private static let claude = "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe"
    private static let renderer = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/SimRenderingServices.simdeviceio/Contents/XPCServices/SimRenderServer.xpc/Contents/MacOS/SimRenderServer"

    private func process(
        _ pid: pid_t,
        _ path: String,
        megabytes: Int64 = 100,
        parent: pid_t = 1,
        responsible: pid_t? = nil,
        seconds: TimeInterval? = nil,
        canSignal: Bool = true
    ) -> RunningProcess {
        RunningProcess(
            pid: pid,
            name: (path as NSString).lastPathComponent,
            path: path,
            footprintBytes: megabytes * 1_000_000,
            processorSeconds: seconds,
            startTime: TimeInterval(pid),
            canSignal: canSignal,
            parentPID: parent,
            responsiblePID: responsible
        )
    }

    private func details(
        arguments: [pid_t: [String]] = [:],
        folders: [pid_t: String] = [:],
        simulators: [String: SimulatorLabel] = [:],
        sessions: [pid_t: ClaudeSession] = [:]
    ) -> ProcessDetails {
        ProcessDetails(
            launch: { ProcessLaunch(arguments: arguments[$0] ?? []) },
            workingDirectory: { folders[$0] },
            simulator: { simulators[$0] },
            claudeSession: { process, _ in sessions[process.pid] }
        )
    }

    private func simulatorArguments(_ udid: String) -> [String] {
        ["launchd_sim", "\(Self.devices)/\(udid)/data/var/run/launchd_bootstrap.plist"]
    }

    // MARK: - Simulators

    func testEverySimulatorIsCountedWithAllThatRunsOnIt() throws {
        let app = "\(Self.devices)/\(Self.iPad)/data/Containers/Bundle/Application/9B/Sketchbook.app/Sketchbook"
        let holders = MemoryHolders.group([
            process(10, Self.launcher, megabytes: 20),
            process(11, Self.runtime + "/System/Library/CoreServices/SpringBoard.app/SpringBoard", megabytes: 900, parent: 10),
            process(12, app, megabytes: 700, parent: 10),
            process(13, Self.runtime + "/usr/libexec/helper", megabytes: 80, parent: 12),
            process(20, Self.launcher, megabytes: 10),
            process(21, Self.runtime + "/usr/libexec/backboardd", megabytes: 90, parent: 20),
        ], details: details(
            arguments: [10: simulatorArguments(Self.iPad), 20: simulatorArguments(Self.iPhone)],
            simulators: [
                "\(Self.devices)/\(Self.iPad)": SimulatorLabel(
                    name: "gadget iPad", runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-3"
                ),
            ]
        ))

        XCTAssertEqual(holders.count, 1, "an application inside a simulator is not an application of this Mac")
        let family = try XCTUnwrap(holders.first)
        XCTAssertEqual(family.kind, .family)
        XCTAssertEqual(family.name, L("memory.family.simulators"))
        XCTAssertEqual(family.footprintBytes, 1_800_000_000)
        XCTAssertFalse(family.canEnd)

        XCTAssertEqual(family.parts.map(\.kind), [
            .simulator(udid: Self.iPad, deviceSet: Self.devices), .simulator(udid: Self.iPhone, deviceSet: Self.devices),
        ])
        let iPad = family.parts[0]
        XCTAssertEqual(iPad.name, "gadget iPad")
        XCTAssertEqual(iPad.detail, "iOS 27.3")
        XCTAssertEqual(iPad.processes.map(\.pid), [10, 11, 12, 13])
        XCTAssertTrue(iPad.canEnd)
        XCTAssertEqual(family.parts[1].name, L("memory.simulator.unnamed"))
    }

    func testWhatSimulatorsShareIsCountedWithThemAndNotOffered() throws {
        let processes = [
            process(10, Self.launcher, megabytes: 500),
            process(30, Self.renderer, megabytes: 200),
            process(31, Self.renderer, megabytes: 100),
        ]
        let family = try XCTUnwrap(MemoryHolders.group(
            processes, details: details(arguments: [10: simulatorArguments(Self.iPad)])
        ).first)

        XCTAssertEqual(family.footprintBytes, 800_000_000)
        let shared = try XCTUnwrap(family.parts.last)
        XCTAssertEqual(shared.kind, .sharedService)
        XCTAssertEqual(shared.processes.map(\.pid), [30, 31])
        XCTAssertFalse(shared.canEnd)

        let withoutDevice = MemoryHolders.group(Array(processes.dropFirst()), details: details())
        XCTAssertFalse(withoutDevice.contains { $0.kind == .family })
    }

    func testASimulatorIsNamedByItsOwnDescription() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let description: [String: Any] = ["name": "gadget iPad", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-3"]
        try PropertyListSerialization.data(fromPropertyList: description, format: .binary, options: 0)
            .write(to: folder.appendingPathComponent("device.plist"))

        XCTAssertEqual(
            SimulatorLabel(deviceFolder: folder.path),
            SimulatorLabel(name: "gadget iPad", runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-3")
        )
        XCTAssertNil(SimulatorLabel(deviceFolder: folder.path + "-gone"))
    }

    // MARK: - Android

    func testAnAndroidPhoneCarriesItsNameAndHowToSwitchItOff() throws {
        let holders = MemoryHolders.group([
            process(40, Self.emulator, megabytes: 8_000),
            process(41, "/Users/someone/Library/Android/sdk/emulator/netsimd", megabytes: 50, parent: 40),
            process(50, Self.emulator, megabytes: 4_000),
        ], details: details(arguments: [
            40: [Self.emulator, "-avd", "sketch_pad_tablet", "-port", "5600", "-no-window"],
            50: [Self.emulator, "-avd", "maps-phone"],
        ]))

        let family = try XCTUnwrap(holders.first)
        XCTAssertEqual(family.name, L("memory.family.android"))
        XCTAssertEqual(family.parts.map(\.name), ["sketch pad tablet", "maps-phone"])
        XCTAssertEqual(family.parts[0].processes.map(\.pid), [40, 41])
        guard case .androidDevice(let tablet?) = family.parts[0].kind,
              case .androidDevice(let phone?) = family.parts[1].kind
        else { return XCTFail("\(family.parts.map(\.kind))") }
        XCTAssertEqual(tablet.serial, "emulator-5600")
        XCTAssertEqual(tablet.adb.path, "/Users/someone/Library/Android/sdk/platform-tools/adb")
        XCTAssertEqual(phone.serial, "emulator-5554")
    }

    // MARK: - Agent sessions

    func testASessionIsCountedWithTheToolsItStartedButNotWithAPhoneOrAnApplication() throws {
        let browser = "/Users/someone/Library/Caches/ms-playwright/chromium-1234/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
        let idleSince = Date(timeIntervalSince1970: 1_000)
        let holders = MemoryHolders.group([
            process(60, Self.claude, megabytes: 300),
            process(61, "/opt/homebrew/bin/node", megabytes: 60, parent: 60),
            process(62, "/bin/zsh", megabytes: 5, parent: 60),
            process(63, Self.emulator, megabytes: 4_000, parent: 62),
            process(64, browser, megabytes: 200, parent: 61, responsible: 60),
            process(65, Self.claude, megabytes: 3, parent: 62),
            process(70, Self.claude, megabytes: 250),
            process(80, Self.claude, megabytes: 20),
        ], details: details(
            arguments: [
                60: ["claude", "--resume", "03f4d359"],
                63: [Self.emulator, "-avd", "puzzle-qa"],
                65: ["ugrep", "-G", "--hidden"],
                80: [Self.claude, "--chrome-native-host"],
            ],
            folders: [60: "/Users/someone/Documents", 70: "/Users/someone/Documents/sketch-pad"],
            sessions: [
                60: ClaudeSession(title: "Disk cleanup", activity: .idle(since: idleSince)),
                70: ClaudeSession(title: nil, activity: .working),
            ]
        ))

        let sessions = try XCTUnwrap(holders.first { $0.name == L("memory.family.sessions", "Claude Code") })
        XCTAssertEqual(sessions.parts.map(\.name), ["Disk cleanup", "sketch-pad"])
        XCTAssertEqual(
            sessions.parts[0].processes.map(\.pid), [60, 61, 62, 65],
            "a search the session runs from its own file is not another session"
        )
        XCTAssertEqual(sessions.parts[0].detail, "/Users/someone/Documents")
        XCTAssertEqual(sessions.parts[0].activity, .idle(since: idleSince))
        XCTAssertEqual(
            sessions.closableParts(idleBefore: idleSince.addingTimeInterval(1)).map(\.name), ["Disk cleanup"],
            "a session that works is never closed with the others"
        )
        XCTAssertEqual(sessions.closableParts(idleBefore: idleSince).count, 0)

        XCTAssertEqual(holders.first { $0.name == L("memory.family.android") }?.parts.map(\.name), ["puzzle-qa"])
        XCTAssertEqual(
            holders.first { $0.bundlePath != nil }?.name, "Google Chrome for Testing",
            "the session must not take the name of a browser it started"
        )
    }

    func testASessionsNoteIsReadOnlyWhenItIsAboutThisProcess() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let other = home.appendingPathComponent(".claude3")
        for folder in [home.appendingPathComponent(".claude"), other] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: home) }
        func write(_ note: String, to folder: URL) throws {
            try Data(note.utf8).write(to: folder.appendingPathComponent("sessions/60.json"))
        }
        let running = RunningProcess(
            pid: 60, name: "claude.exe", path: Self.claude, footprintBytes: nil, startTime: 1_000_000, canSignal: true
        )
        func read(_ environment: [String: String] = [:]) -> ClaudeSession? {
            ClaudeSession(running: running, environment: environment, home: home)
        }

        XCTAssertNil(read())
        try write(#"{"sessionId": "03f4d359", "startedAt": 1000002000, "name": "Disk", "status": "idle", "statusUpdatedAt": 1000500000}"#, to: home.appendingPathComponent(".claude"))
        XCTAssertEqual(read(), ClaudeSession(
            identifier: "03f4d359", title: "Disk", activity: .idle(since: Date(timeIntervalSince1970: 1_000_500))
        ))
        try write(#"{"startedAt": 1000002000, "status": "busy", "statusUpdatedAt": 1000500000}"#, to: other)
        XCTAssertEqual(read(["CLAUDE_CONFIG_DIR": other.path]), ClaudeSession(title: nil, activity: .working))
        try write(#"{"startedAt": 900000000, "name": "Older"}"#, to: home.appendingPathComponent(".claude"))
        XCTAssertNil(read(), "left from another process with the same number")
        try write("not a note", to: home.appendingPathComponent(".claude"))
        XCTAssertNil(read())
    }

    // MARK: - Build helpers

    func testKeptCompilersAreOneFamilyAndOtherJavaIsNot() throws {
        let holders = MemoryHolders.group([
            process(80, Self.java, megabytes: 3_000),
            process(81, Self.java, megabytes: 900, parent: 80),
            process(82, Self.java, megabytes: 400, parent: 80),
            process(83, Self.java, megabytes: 700),
        ], details: details(arguments: [
            80: [Self.java, "-Xmx4g", "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "8.13"],
            81: [Self.java, "-cp", "kotlin.jar", "org.jetbrains.kotlin.daemon.KotlinCompileDaemon", "--daemon-runFilesPath"],
            82: [Self.java, "worker.org.gradle.process.internal.worker.GradleWorkerMain"],
            83: [Self.java, "-jar", "server.jar"],
        ]))

        let helpers = try XCTUnwrap(holders.first { $0.name == L("memory.family.build_helpers") })
        XCTAssertEqual(helpers.parts.map(\.name), ["Gradle 8.13", "Kotlin"])
        XCTAssertEqual(helpers.parts[0].processes.map(\.pid), [80, 82], "a worker belongs to the Gradle that started it")
        XCTAssertEqual(holders.first { $0.kind == .program }?.processes.map(\.pid), [83])
    }

    func testAProcessTableWithALoopIsWalkedOnlySoFar() {
        let holders = MemoryHolders.group([
            process(90, "/usr/bin/one", parent: 91),
            process(91, "/usr/bin/two", parent: 90),
            process(92, Self.launcher),
        ], details: details(arguments: [92: simulatorArguments(Self.iPad)]))

        XCTAssertEqual(holders.filter { $0.kind == .program }.count, 2)
    }

    // MARK: - Closing

    private final class RecordingRunner: CommandRunning, @unchecked Sendable {
        let exitCode: Int32
        private(set) var asked: [[String]] = []

        init(exitCode: Int32 = 0) { self.exitCode = exitCode }

        func run(executable: URL, arguments: [String]) throws -> CommandOutput {
            asked.append([executable.path] + arguments)
            return CommandOutput(standardOutput: Data(), standardError: "no such device", exitCode: exitCode)
        }
    }

    private final class Ended: @unchecked Sendable {
        var pids: [[pid_t]] = []
    }

    func testAPhoneIsSwitchedOffByItsOwnTools() throws {
        let holders = MemoryHolders.group([
            process(10, Self.launcher), process(40, Self.emulator), process(41, "/usr/bin/netsimd", parent: 40),
        ], details: details(arguments: [
            10: ["launchd_sim", "/Users/someone/Library/Developer/Xcode/UserData/Previews/Simulator Devices/\(Self.iPad)/data/x.plist"],
            40: [Self.emulator, "-avd", "phone", "-port", "5600"],
        ]))
        let simulator = try XCTUnwrap(holders.first { $0.name == L("memory.family.simulators") }?.parts.first)
        let phone = try XCTUnwrap(holders.first { $0.name == L("memory.family.android") }?.parts.first)
        let adb = "/Users/someone/Library/Android/sdk/platform-tools/adb"
        let runner = RecordingRunner()
        let ended = Ended()
        let closer = HolderCloser(runner: runner, end: { ended.pids.append($0.map(\.pid)) })

        try closer.close(simulator)
        try closer.close(phone)

        XCTAssertEqual(runner.asked, [
            [
                "/usr/bin/xcrun", "simctl", "--set",
                "/Users/someone/Library/Developer/Xcode/UserData/Previews/Simulator Devices", "shutdown", Self.iPad,
            ],
            [adb, "-s", "emulator-5600", "emu", "kill"],
        ])
        XCTAssertEqual(ended.pids, [])

        let refusing = HolderCloser(runner: RecordingRunner(exitCode: 1), end: { ended.pids.append($0.map(\.pid)) })
        XCTAssertThrowsError(try refusing.close(simulator), "nothing else switches a simulator off cleanly")
        try refusing.close(phone)
        XCTAssertEqual(ended.pids, [[40, 41]], "a phone adb cannot reach is ended as a program")
    }

    func testAProgramIsAskedToStopAndNotForced() throws {
        let program = try XCTUnwrap(MemoryHolders.group(
            [process(50, "/usr/local/bin/train"), process(51, "/usr/local/bin/train", parent: 50)], details: details()
        ).first)
        let asked = Ended()
        let ended = Ended()

        try HolderCloser(
            runner: RecordingRunner(), ask: { asked.pids.append($0.map(\.pid)) }, end: { ended.pids.append($0.map(\.pid)) }
        ).close(program)

        XCTAssertEqual(asked.pids, [[50, 51]])
        XCTAssertEqual(ended.pids, [])
    }

    func testEndingAGroupLeavesWhatWasNotListedRunning() throws {
        func sleeper() throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["60"]
            try process.run()
            return process
        }
        let children = try (0..<3).map { _ in try sleeper() }
        defer { children.filter(\.isRunning).forEach { $0.terminate() } }
        let listed = try ProcessList.snapshot().filter { running in
            children.prefix(2).contains { $0.processIdentifier == running.pid }
        }
        XCTAssertEqual(listed.count, 2)

        try MemoryCleaner.terminate(listed, grace: .milliseconds(10))

        children.prefix(2).forEach { $0.waitUntilExit() }
        XCTAssertTrue(children[2].isRunning)
        XCTAssertThrowsError(try MemoryCleaner.terminate(listed), "the first has gone")
    }

    func testAProgramThatIgnoresTheRequestIsForcedOnlyAfterAGrace() throws {
        let stubborn = Process()
        let said = Pipe()
        stubborn.executableURL = URL(fileURLWithPath: "/bin/sh")
        stubborn.arguments = ["-c", "trap '' TERM; echo ready; while :; do sleep 0.05; done"]
        stubborn.standardOutput = said
        try stubborn.run()
        defer { if stubborn.isRunning { kill(stubborn.processIdentifier, SIGKILL) } }
        _ = said.fileHandleForReading.availableData
        let listed = try ProcessList.snapshot().filter { $0.pid == stubborn.processIdentifier }

        try MemoryCleaner.terminate(listed, grace: nil)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(stubborn.isRunning)

        try MemoryCleaner.terminate(listed, grace: .milliseconds(10))
        stubborn.waitUntilExit()
        XCTAssertEqual(stubborn.terminationReason, .uncaughtSignal)
    }

    // MARK: - Programs

    func testAProgramIsCountedWithItsWorkersAndToldApartByItsFolder() throws {
        let node = "/opt/homebrew/Cellar/node/26.13.0_2/bin/node"
        let holders = MemoryHolders.group([
            process(72, node, megabytes: 900, parent: 71),
            process(71, node, megabytes: 700, parent: 70),
            process(70, node, megabytes: 180),
            process(73, "/opt/homebrew/bin/esbuild", parent: 70),
            process(90, node),
        ], details: details(folders: [70: "/Users/someone/Documents/site", 73: "/", 90: NSHomeDirectory()]))

        let run = try XCTUnwrap(holders.first { $0.id == "pid:70" })
        XCTAssertEqual(run.processes.map(\.pid), [70, 72, 71], "the one the others run under comes first")
        XCTAssertEqual(run.detail, "/Users/someone/Documents/site")
        XCTAssertEqual(holders.map(\.name).sorted(), ["esbuild", "node", "node"])
        XCTAssertEqual(holders.filter { $0.id != "pid:70" }.compactMap(\.detail), [], "these folders say nothing")
    }

    // MARK: - Processor

    func testAHoldersShareIsWhatItsProcessesUsedInBetween() throws {
        let start = Date(timeIntervalSince1970: 0)
        let before = ProcessorUse([
            process(10, Self.launcher, seconds: 100), process(11, "/usr/bin/a", parent: 10, seconds: 50),
        ], at: start)
        let now = [
            process(10, Self.launcher, seconds: 101),
            process(11, "/usr/bin/a", parent: 10, seconds: 54),
            process(12, "/usr/bin/new", parent: 10, seconds: 3),
        ]
        let holder = try XCTUnwrap(MemoryHolders.group(
            now, details: details(arguments: [10: simulatorArguments(Self.iPad)])
        ).first)
        let after = ProcessorUse(now, at: start.addingTimeInterval(2))

        XCTAssertEqual(try XCTUnwrap(after.share(of: holder, since: before, cores: 10)), 0.4, accuracy: 0.001)
        XCTAssertNil(after.share(of: holder, since: after, cores: 10), "no time has passed")
    }

    func testThisProcessReportsItsOwnProcessorTime() throws {
        var usage = rusage()
        func own() -> Double {
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let least = own()
        let read = try XCTUnwrap(ProcessList.resolveUsage(for: getpid())?.processorSeconds)
        XCTAssertGreaterThanOrEqual(read, least * 0.99)
        XCTAssertLessThanOrEqual(read, own() * 1.01 + 0.01)
    }

    func testTheFolderAProcessWorksInIsRead() {
        XCTAssertEqual(
            ProcessList.workingDirectory(of: getpid()).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path
        )
        XCTAssertNil(ProcessList.workingDirectory(of: 1))
    }
}
