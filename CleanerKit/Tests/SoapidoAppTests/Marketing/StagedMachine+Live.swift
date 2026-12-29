@testable import CleanerKit
import Foundation
@testable import SoapidoApp

extension StagedMachine {
    // MARK: - Processes

    struct StagedProcess {
        let process: RunningProcess
        let ports: [UInt16]
        let launch: ProcessLaunch
    }

    static func holderDetails(of staged: [StagedProcess]) -> ProcessDetails {
        let launches = Dictionary(uniqueKeysWithValues: staged.map { ($0.process.pid, $0.launch) })
        let idleSince = Date().addingTimeInterval(-52 * 3_600)
        return ProcessDetails(
            launch: { launches[$0] ?? ProcessLaunch() },
            workingDirectory: { _ in nil },
            simulator: { folder in
                simulators.first { folder.hasSuffix($0.udid) }.map {
                    SimulatorLabel(name: $0.name, runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-26-4")
                }
            },
            claudeSession: { process, _ in
                process.pid == 3012
                    ? ClaudeSession(title: "weather-app forecast", activity: .working)
                    : ClaudeSession(title: "photo-import", activity: .idle(since: idleSince))
            }
        )
    }

    static let holderCloser = HolderCloser(runner: NoCommands())

    private struct NoCommands: CommandRunning {
        func run(executable: URL, arguments: [String]) throws -> CommandOutput {
            CommandOutput(standardOutput: Data(), standardError: "", exitCode: 0)
        }
    }

    static func reliefReaders(of staged: [StagedProcess], logIn file: URL, now: Date) throws -> ReliefReaders {
        let ports = Dictionary(uniqueKeysWithValues: staged.map { ($0.process.pid, $0.ports) })
        let log = ReliefLog(file: file)
        try log.append(ReliefRecord(
            closed: [ReliefRecord.Closed(name: "iPhone 17 Pro, iOS 26.4", bytes: 5_120 * mega)],
            before: MemoryLoad(usedBytes: 45_300 * mega, totalBytes: installedMemory, spilledBytes: 9_800 * mega),
            after: MemoryLoad(usedBytes: 41_900 * mega, totalBytes: installedMemory, spilledBytes: 8_300 * mega),
            timestamp: now.addingTimeInterval(-3 * 86_400)
        ))
        let measured = TickCounter()
        return ReliefReaders(
            devices: DeviceUse(
                simulator: { folder in
                    now.addingTimeInterval(folder.lastPathComponent == simulators[0].udid ? -9 * 3_600 : -51 * 3_600)
                },
                android: { _ in nil }
            ),
            listeningPorts: { ports[$0] ?? [] },
            lastInFront: { [:] },
            load: {
                let snapshot = memorySnapshot(usedShift: measured.next() > 1 ? -6_300 * mega : 0)
                return MemoryLoad(MemoryReading(snapshot, installedBytes: installedMemory))
            },
            areRunning: { _ in false },
            log: log,
            wait: { try await Task.sleep(for: $0 < MemoryRelief.interval ? .milliseconds(20) : $0) }
        )
    }

    private static let simulators = [
        (name: "iPhone 17 Pro", udid: "6E1A4C52-0D5B-4F0E-9B1D-2C7A51E3F001"),
        (name: "iPad mini", udid: "6E1A4C52-0D5B-4F0E-9B1D-2C7A51E3F002"),
    ]

    static func processes(home: URL, now: Date) -> [StagedProcess] {
        func started(hoursAgo hours: Double) -> TimeInterval {
            now.timeIntervalSince1970 - hours * 3_600
        }
        func process(
            _ pid: pid_t,
            _ name: String,
            _ path: String,
            megabytes: Int64,
            hoursAgo: Double,
            terminal: Bool = false,
            parent: pid_t = 1,
            ports: [UInt16] = [],
            arguments: [String] = [],
            environment: [String: String] = [:]
        ) -> StagedProcess {
            StagedProcess(
                process: RunningProcess(
                    pid: pid,
                    name: name,
                    path: path,
                    footprintBytes: megabytes * mega,
                    startTime: started(hoursAgo: hoursAgo),
                    canSignal: true,
                    hasTerminal: terminal,
                    parentPID: parent
                ),
                ports: ports,
                launch: ProcessLaunch(arguments: arguments.isEmpty ? [path] : arguments, environment: environment)
            )
        }

        let chrome = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers"
        let playwright = home.appendingPathComponent(
            "Library/Caches/ms-playwright/chromium-1179/chrome-mac/Chromium.app/Contents/MacOS"
        ).path
        let weatherApp = home.appendingPathComponent("Developer/weather-app").path
        let python = "/opt/homebrew/Cellar/python@3.13/3.13.7/Frameworks/Python.framework/Versions/3.13/Resources/Python.app/Contents/MacOS/Python"
        let launcher = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/launchd_sim"
        let devices = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices").path
        let claude = home.appendingPathComponent(".local/bin/claude").path
        func simulator(_ pid: pid_t, _ udid: String, megabytes: Int64, hoursAgo: Double) -> StagedProcess {
            process(
                pid, "launchd_sim", launcher, megabytes: megabytes, hoursAgo: hoursAgo,
                arguments: ["launchd_sim", "\(devices)/\(udid)/data/var/run/launchd_bootstrap.plist"]
            )
        }

        return [
            simulator(2214, simulators[0].udid, megabytes: 4_260, hoursAgo: 25),
            simulator(2216, simulators[1].udid, megabytes: 3_140, hoursAgo: 71),
            process(812, "Xcode", "/Applications/Xcode.app/Contents/MacOS/Xcode", megabytes: 3_420, hoursAgo: 26),
            process(1406, "Google Chrome Helper (Renderer)", chrome + "/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)", megabytes: 1_410, hoursAgo: 30, parent: 1402),
            process(2210, "Simulator", "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator", megabytes: 1_180, hoursAgo: 25),
            process(2391, "Code Helper (Renderer)", "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Renderer).app/Contents/MacOS/Code Helper (Renderer)", megabytes: 884, hoursAgo: 51, parent: 2380),
            process(52310, "node", "/opt/homebrew/bin/node", megabytes: 642, hoursAgo: 74, ports: [5173], arguments: ["node", weatherApp + "/node_modules/.bin/vite", "--port", "5173"]),
            process(1402, "Google Chrome", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", megabytes: 512, hoursAgo: 30),
            process(60117, "Chromium", playwright + "/Chromium", megabytes: 437, hoursAgo: 49, ports: [9222], arguments: [playwright + "/Chromium", "--headless=new", "--remote-debugging-port=9222", "--user-data-dir=/var/folders/q7/T/playwright_chromiumdev_profile-x8Kz2"], environment: ["CLAUDECODE": "1"]),
            process(60121, "Chromium Helper (Renderer)", playwright + "/Chromium Helper (Renderer)", megabytes: 284, hoursAgo: 49, parent: 60117, arguments: ["Chromium Helper (Renderer)", "--type=renderer"]),
            process(60125, "Chromium Helper (GPU)", playwright + "/Chromium Helper (GPU)", megabytes: 96, hoursAgo: 49, parent: 60117, arguments: ["Chromium Helper (GPU)", "--type=gpu-process"]),
            process(3012, "claude", claude, megabytes: 721, hoursAgo: 3, terminal: true, parent: 3011),
            process(3240, "claude", claude, megabytes: 518, hoursAgo: 60, terminal: true, parent: 3239),
            process(1180, "Mail", "/System/Applications/Mail.app/Contents/MacOS/Mail", megabytes: 292, hoursAgo: 98),
            process(1290, "Safari", "/Applications/Safari.app/Contents/MacOS/Safari", megabytes: 268, hoursAgo: 98),
            process(2988, "Terminal", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", megabytes: 211, hoursAgo: 98),
            process(1188, "Music", "/System/Applications/Music.app/Contents/MacOS/Music", megabytes: 182, hoursAgo: 98),
            process(501, "Finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", megabytes: 154, hoursAgo: 103),
            process(41872, "Python", python, megabytes: 46, hoursAgo: 266, ports: [8000], arguments: ["python3", "-m", "http.server", "8000"]),
            process(3011, "zsh", "/bin/zsh", megabytes: 4, hoursAgo: 3, terminal: true, parent: 2988),
        ]
    }

    static func memorySnapshot(usedShift: Int64 = 0) -> MemorySnapshot {
        MemorySnapshot(
            pageSize: 16_384,
            freeBytes: 3_100 * mega,
            activeBytes: 19_600 * mega + usedShift,
            inactiveBytes: 14_900 * mega,
            wiredBytes: 4_100 * mega,
            compressedBytes: 6_200 * mega,
            swapTotalBytes: 2_147_483_648,
            swapUsedBytes: 429_496_730,
            pressure: .normal
        )
    }

    // MARK: - Gauges

    static func liveProbe() -> LiveReadingProbe {
        let script = GaugeScript()
        return LiveReadingProbe(
            processorTicks: { script.processorTicks() },
            memory: { script.memory() },
            installedMemoryBytes: { installedMemory },
            networkCounters: { script.networkCounters() },
            disk: { DiskReading(freeBytes: availableBytes, totalBytes: totalBytes) },
            graphics: { script.graphics() },
            battery: {
                BatteryReading(
                    chargeFraction: 0.84,
                    isCharging: false,
                    isOnPower: true,
                    healthFraction: 0.97,
                    cycleCount: 142,
                    temperatureCelsius: 31.5
                )
            }
        )
    }

    @MainActor
    static func gaugeClock() -> LiveGaugeClock {
        let ticks = TickCounter()
        return LiveGaugeClock(
            sampler: LiveReadingSampler(probe: liveProbe()),
            interval: .milliseconds(25),
            primingInterval: .milliseconds(25),
            wait: { duration in
                if ticks.next() > LiveGaugeClock.historyLength + 2 {
                    try await Task.sleep(for: .seconds(3_600))
                } else {
                    try await Task.sleep(for: duration)
                }
            }
        )
    }

    // MARK: - Network

    @MainActor
    static func networkModel(home: URL) -> NetworkModel {
        let paths: [pid_t: String] = [
            1290: "/Applications/Safari.app/Contents/MacOS/Safari",
            3012: home.appendingPathComponent(".local/bin/claude").path,
            812: "/Applications/Xcode.app/Contents/MacOS/Xcode",
            1188: "/System/Applications/Music.app/Contents/MacOS/Music",
            1180: "/System/Applications/Mail.app/Contents/MacOS/Mail",
        ]
        return NetworkModel(
            makeSource: { onSample, _ in StagedTraffic(onSample: onSample) },
            executablePath: { paths[$0] ?? "" }
        )
    }

    static func traffic(at second: Int64) -> [ProcessTraffic] {
        func flow(_ port: UInt16, _ address: String, _ remotePort: UInt16, inPerSecond: Int64, outPerSecond: Int64) -> TrafficFlow {
            TrafficFlow(
                localPort: port,
                remoteAddress: address,
                remotePort: remotePort,
                bytesIn: inPerSecond * (40 + second),
                bytesOut: outPerSecond * (40 + second)
            )
        }
        let applications: [(pid: pid_t, name: String, flows: [TrafficFlow])] = [
            (1290, "Safari", [
                flow(51_210, "142.250.184.206", 443, inPerSecond: 1_460_000, outPerSecond: 61_000),
                flow(51_214, "17.253.144.10", 443, inPerSecond: 420_000, outPerSecond: 18_000),
                flow(51_219, "104.16.132.229", 443, inPerSecond: 310_000, outPerSecond: 12_000),
            ]),
            (3012, "claude", [
                flow(52_002, "160.79.104.10", 443, inPerSecond: 182_000, outPerSecond: 96_000),
                flow(52_007, "140.82.112.4", 443, inPerSecond: 64_000, outPerSecond: 21_000),
            ]),
            (812, "Xcode", [
                flow(53_118, "17.248.205.67", 443, inPerSecond: 236_000, outPerSecond: 14_000),
                flow(53_121, "140.82.112.3", 443, inPerSecond: 88_000, outPerSecond: 9_000),
            ]),
            (1188, "Music", [
                flow(54_301, "17.253.37.204", 443, inPerSecond: 168_000, outPerSecond: 3_000),
            ]),
            (1180, "Mail", [
                flow(55_412, "17.42.251.41", 993, inPerSecond: 22_000, outPerSecond: 6_000),
                flow(55_418, "142.250.102.108", 993, inPerSecond: 12_000, outPerSecond: 4_000),
            ]),
        ]
        return applications.map { application in
            ProcessTraffic(
                pid: application.pid,
                shortName: application.name,
                bytesIn: application.flows.reduce(0) { $0 + $1.bytesIn },
                bytesOut: application.flows.reduce(0) { $0 + $1.bytesOut },
                flows: application.flows
            )
        }
    }

    // MARK: - The home folder's map

    static func homeMap(home: URL, measuredAt: Date) -> DiskMapTree {
        func node(_ path: String, _ gigabytes: Double, _ kind: DiskMapNode.Kind = .folded, children: [DiskMapNode] = []) -> DiskMapNode {
            let url = home.appendingPathComponent(path)
            let bytes = children.isEmpty
                ? Int64(gigabytes * Double(giga))
                : children.reduce(0) { $0 + $1.allocatedBytes }
            return DiskMapNode(
                url: url,
                name: url.lastPathComponent,
                allocatedBytes: bytes,
                kind: children.isEmpty ? kind : .directory,
                children: children.sorted { $0.allocatedBytes > $1.allocatedBytes }
            )
        }
        func rest(_ parent: String, _ gigabytes: Double, items: Int) -> DiskMapNode {
            DiskMapNode(
                url: nil,
                name: parent,
                allocatedBytes: Int64(gigabytes * Double(giga)),
                kind: .rest(items: items)
            )
        }

        let children = [
            node("Library", 0, children: [
                node("Library/Containers", 91.6),
                node("Library/Developer", 68.2),
                node("Library/Application Support", 36.4),
                node("Library/Caches", 19.6),
                node("Library/Mobile Documents", 11.8),
                node("Library/Group Containers", 5.9),
                rest("Library", 3.9, items: 61),
            ]),
            node("Movies", 0, children: [
                node("Movies/Final Cut Projects", 67.5),
                node("Movies/Screen Recordings", 24.9),
            ]),
            node("Pictures", 0, children: [
                node("Pictures/Photos Library.photoslibrary", 78.6, .package),
                node("Pictures/Exports", 5.6),
            ]),
            node("Documents", 0, children: [
                node("Documents/Projects", 41.8),
                node("Documents/Archive", 21.3),
            ]),
            node("Developer", 0, children: [
                node("Developer/rust-cli", 17.6),
                node("Developer/ml-notebooks", 15.9),
                node("Developer/weather-app", 13.2),
                node("Developer/api-server", 7.2),
                node("Developer/landing-page", 4.5),
            ]),
            node("Downloads", 28.9),
            node("Music", 0, children: [
                node("Music/Logic", 11.2),
                node("Music/Music", 6.2),
            ]),
            node(".ollama", 0, children: [node(".ollama/models", 9.34)]),
            node(".cache", 0, children: [
                node(".cache/huggingface", 6.12),
                node(".cache/whisper", 1.62),
                node(".cache/pre-commit", 0.86),
            ]),
            node("Desktop", 6.2),
            rest("home", 4.4, items: 214),
        ]
        let root = DiskMapNode(
            url: home,
            name: L("map.root.home"),
            allocatedBytes: children.reduce(0) { $0 + $1.allocatedBytes },
            kind: .directory,
            children: children.sorted { $0.allocatedBytes > $1.allocatedBytes }
        )
        return DiskMapTree(
            root: root,
            rootURL: home,
            isComplete: true,
            filesCounted: 2_614_302,
            measuredAt: measuredAt
        )
    }

    // MARK: - What has been removed so far

    static func removalLog(in directory: URL, home: URL, now: Date) throws -> RemovalLog {
        let log = RemovalLog(directory: directory)
        let entries: [(path: String, bytes: Int64, daysAgo: Double)] = [
            ("Library/Developer/Xcode/DerivedData", 21_300 * mega, 41),
            ("Library/Caches/Homebrew", 2_900 * mega, 41),
            ("/Applications/Skype.app", 1_140 * mega, 33),
            (".npm/_cacache", 4_200 * mega, 26),
            ("Library/Developer/CoreSimulator/Devices/9C2F1A44", 6_800 * mega, 18),
            (".Trash", 8_700 * mega, 9),
            ("Library/Developer/Xcode/iOS DeviceSupport", 3_600 * mega, 9),
            (".cache/huggingface/hub/models--old", 3_200 * mega, 3),
        ]
        for entry in entries {
            let path = entry.path.hasPrefix("/") ? entry.path : home.appendingPathComponent(entry.path).path
            try log.append(RemovalRecord(
                path: path,
                logicalBytes: entry.bytes,
                allocatedBytes: entry.bytes,
                unreadableFiles: 0,
                cloneStatusUnknownFiles: 0,
                evidence: .certain,
                method: "trash",
                trashedURL: nil,
                timestamp: now.addingTimeInterval(-entry.daysAgo * 86_400)
            ))
        }
        return log
    }
}

private final class GaugeScript: @unchecked Sendable {
    private let lock = NSLock()
    private var tick = 0
    private var busy: UInt64 = 0
    private var idle: UInt64 = 0
    private var received: UInt64 = 0
    private var sent: UInt64 = 0
    private var lastNetworkRead = ContinuousClock.now

    private static let load: [Double] = [
        0.14, 0.12, 0.18, 0.21, 0.16, 0.11, 0.13, 0.24, 0.31, 0.27, 0.19, 0.15, 0.12, 0.14,
        0.17, 0.22, 0.36, 0.41, 0.29, 0.18, 0.13, 0.12, 0.15, 0.19, 0.16, 0.14, 0.21, 0.26,
        0.18, 0.13, 0.12, 0.17, 0.23, 0.19, 0.14, 0.16, 0.22, 0.18, 0.15, 0.17, 0.2, 0.18,
    ]
    private static let downlink: [Double] = [
        2.1, 2.4, 3.1, 2.8, 1.9, 1.6, 2.2, 3.6, 4.1, 3.3, 2.5, 2.2, 1.8, 2.0, 2.6, 3.0, 2.7,
        2.2, 1.9, 2.3, 2.9, 3.4, 3.8, 3.1, 2.4, 2.0, 1.7, 2.1, 2.6, 2.8, 2.5, 2.2, 2.4, 3.0,
        3.3, 2.9, 2.6, 2.3, 2.5, 2.7, 2.6, 2.6,
    ]

    private func step<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func processorTicks() -> ProcessorTicks {
        step {
            let load = Self.load[tick % Self.load.count]
            tick += 1
            busy += UInt64(load * 10_000)
            idle += UInt64((1 - load) * 10_000)
            return ProcessorTicks(busy: busy, idle: idle)
        }
    }

    func memory() -> MemorySnapshot {
        step { StagedMachine.memorySnapshot(usedShift: Int64(tick % 7) * 40 * StagedMachine.mega) }
    }

    func graphics() -> Double {
        step { 0.06 + Self.load[tick % Self.load.count] * 0.4 }
    }

    func networkCounters() -> NetworkCounters {
        step {
            let now = ContinuousClock.now
            let elapsed = (now - lastNetworkRead).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            lastNetworkRead = now
            let megabytesPerSecond = Self.downlink[tick % Self.downlink.count]
            received += UInt64(megabytesPerSecond * 1_000_000 * seconds)
            sent += UInt64(megabytesPerSecond * 92_000 * seconds)
            return NetworkCounters(interfaces: ["en0": InterfaceCounters(receivedBytes: received, sentBytes: sent)])
        }
    }
}

private final class TickCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}

final class StagedTraffic: TrafficSource {
    private let onSample: @Sendable ([ProcessTraffic], Date) -> Void

    init(onSample: @escaping @Sendable ([ProcessTraffic], Date) -> Void) {
        self.onSample = onSample
    }

    func start() {
        let first = Date().addingTimeInterval(-5)
        onSample(StagedMachine.traffic(at: 0), first)
        onSample(StagedMachine.traffic(at: 5), first.addingTimeInterval(5))
    }

    func stop() {}
}
