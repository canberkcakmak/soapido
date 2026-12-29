import Foundation

public struct ProcessDetails: Sendable {
    let launch: @Sendable (pid_t) -> ProcessLaunch
    let workingDirectory: @Sendable (pid_t) -> String?
    let simulator: @Sendable (_ deviceFolder: String) -> SimulatorLabel?
    let claudeSession: @Sendable (_ process: RunningProcess, _ environment: [String: String]) -> ClaudeSession?
    var gradleDaemon: @Sendable (_ pid: pid_t, _ workingDirectory: String?) -> MemoryHolder.Activity? = { _, _ in nil }

    public static let live = ProcessDetails(
        launch: { ProcessList.launch(for: $0) },
        workingDirectory: { ProcessList.workingDirectory(of: $0) },
        simulator: { SimulatorLabel(deviceFolder: $0) },
        claudeSession: { ClaudeSession(running: $0, environment: $1) },
        gradleDaemon: { GradleDaemonActivity.read(pid: $0, workingDirectory: $1) }
    )
}

struct SimulatorLabel: Equatable, Sendable {
    let name: String
    let system: String?

    init(name: String, runtimeIdentifier: String?) {
        self.name = name
        system = runtimeIdentifier.flatMap(Self.system(from:))
    }

    init?(deviceFolder: String) {
        let url = URL(fileURLWithPath: deviceFolder).appendingPathComponent("device.plist")
        guard let data = try? Data(contentsOf: url),
              let device = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let name = device["name"] as? String
        else { return nil }
        self.init(name: name, runtimeIdentifier: device["runtime"] as? String)
    }

    private static func system(from identifier: String) -> String? {
        let parts = (identifier.split(separator: ".").last ?? "").split(separator: "-")
        guard parts.count > 1 else { return nil }
        return "\(parts[0]) \(parts.dropFirst().joined(separator: "."))"
    }
}

struct ClaudeSession: Equatable, Sendable {
    let identifier: String?
    let title: String?
    let activity: MemoryHolder.Activity?

    private static let slack: TimeInterval = 60

    init(identifier: String? = nil, title: String?, activity: MemoryHolder.Activity?) {
        self.identifier = identifier
        self.title = title
        self.activity = activity
    }

    init?(
        running process: RunningProcess,
        environment: [String: String],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        let folder = environment["CLAUDE_CONFIG_DIR"].map(URL.init(fileURLWithPath:)) ?? home.appendingPathComponent(".claude")
        let file = folder.appendingPathComponent("sessions/\(process.pid).json")
        guard let data = try? Data(contentsOf: file),
              let note = try? JSONDecoder().decode(Note.self, from: data),
              note.startedAt / 1000 >= process.startTime - Self.slack
        else { return nil }
        identifier = note.sessionId
        title = note.name
        activity = switch note.status {
        case nil: nil
        case "idle": note.statusUpdatedAt.map { .idle(since: Date(timeIntervalSince1970: $0 / 1000)) }
        default: .working
        }
    }

    private static let carriedTools: Set<String> = ["bfs", "rg", "ugrep"]

    static func isHelper(_ launch: ProcessLaunch) -> Bool {
        let name = launch.arguments.first.map { ($0 as NSString).lastPathComponent }
        return name.map(carriedTools.contains) == true || launch.arguments.contains("--chrome-native-host")
    }

    private struct Note: Decodable {
        let sessionId: String?
        let startedAt: Double
        let name: String?
        let status: String?
        let statusUpdatedAt: Double?
    }
}

public struct AndroidEmulator: Sendable, Equatable {
    public let serial: String
    public let adb: URL

    /// `-port` names the console; without it the first emulator takes 5554.
    init?(executable: String, arguments: [String]) {
        guard let tools = executable.range(of: ExecutablePath.androidEmulatorFolder) else { return nil }
        let port = Self.value(after: "-port", in: arguments).flatMap(Int.init) ?? 5554
        serial = "emulator-\(port)"
        adb = URL(fileURLWithPath: String(executable[..<tools.lowerBound])).appendingPathComponent("platform-tools/adb")
    }

    static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    static func deviceName(in arguments: [String]) -> String? {
        value(after: "-avd", in: arguments)
            ?? arguments.first { $0.hasPrefix("@") }.map { String($0.dropFirst()) }
    }

    static func title(ofDeviceNamed name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ")
    }

    public static func runningDeviceNames() -> Set<String>? {
        guard let processes = try? ProcessList.identities() else { return nil }
        return Set(processes.compactMap { process in
            guard ExecutablePath.isAndroidEmulator(ProcessList.resolvePath(for: process.pid)) else { return nil }
            return deviceName(in: ProcessList.launch(for: process.pid).arguments)
        })
    }
}

struct HolderRoot: Sendable {
    let process: RunningProcess
    let family: HolderFamily
    let kind: MemoryHolder.Kind
    let name: String
    var detail: String?
    var activity: MemoryHolder.Activity?
}

enum HolderFamily: Hashable, Sendable {
    case simulators
    case androidDevices
    case sessions(agent: String)
    case buildHelpers

    var id: String {
        switch self {
        case .simulators: return "family:simulators"
        case .androidDevices: return "family:android"
        case .sessions(let agent): return "family:sessions:\(agent)"
        case .buildHelpers: return "family:build-helpers"
        }
    }

    var name: String {
        switch self {
        case .simulators: return L("memory.family.simulators")
        case .androidDevices: return L("memory.family.android")
        case .sessions(let agent): return L("memory.family.sessions", agent)
        case .buildHelpers: return L("memory.family.build_helpers")
        }
    }
}

struct HolderRoots {
    private static let simulatorLauncher = "launchd_sim"
    private static let emulatorPrefix = "qemu-system-"
    private static let gradle = "org.gradle.launcher.daemon.bootstrap.GradleDaemon"
    private static let kotlin = "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"
    static let depthLimit = 64

    private let devices: [pid_t: HolderRoot]
    private let tools: [pid_t: HolderRoot]
    private let parents: [pid_t: pid_t]

    var hasSimulators: Bool { devices.values.contains { $0.family == .simulators } }

    init(in processes: [RunningProcess], details: ProcessDetails) {
        var devices: [pid_t: HolderRoot] = [:]
        var tools: [pid_t: HolderRoot] = [:]
        var parents: [pid_t: pid_t] = [:]
        for process in processes {
            parents[process.pid] = process.parentPID
            if let device = Self.device(process, details: details) {
                devices[process.pid] = device
            } else if let tool = Self.tool(process, details: details) {
                tools[process.pid] = tool
            }
        }
        self.devices = devices
        self.tools = tools
        self.parents = parents
    }

    func device(of process: RunningProcess) -> HolderRoot? { nearest(devices, to: process) }

    func tool(of process: RunningProcess) -> HolderRoot? { nearest(tools, to: process) }

    private func nearest(_ roots: [pid_t: HolderRoot], to process: RunningProcess) -> HolderRoot? {
        guard !roots.isEmpty else { return nil }
        var pid = process.pid
        for _ in 0..<Self.depthLimit {
            if let root = roots[pid] { return root }
            guard let parent = parents[pid], parent > 1, parent != pid else { return nil }
            pid = parent
        }
        return nil
    }

    private static func device(_ process: RunningProcess, details: ProcessDetails) -> HolderRoot? {
        if process.name == simulatorLauncher {
            guard let folder = details.launch(process.pid).arguments.lazy.compactMap(deviceFolder(in:)).first else { return nil }
            let label = details.simulator(folder)
            let place = URL(fileURLWithPath: folder)
            return HolderRoot(
                process: process,
                family: .simulators,
                kind: .simulator(udid: place.lastPathComponent, deviceSet: place.deletingLastPathComponent().path),
                name: label?.name ?? L("memory.simulator.unnamed"),
                detail: label?.system
            )
        }
        if process.name.hasPrefix(emulatorPrefix) {
            let arguments = details.launch(process.pid).arguments
            return HolderRoot(
                process: process,
                family: .androidDevices,
                kind: .androidDevice(AndroidEmulator(executable: process.path, arguments: arguments)),
                name: AndroidEmulator.deviceName(in: arguments).map(AndroidEmulator.title(ofDeviceNamed:))
                    ?? L("memory.android.unnamed")
            )
        }
        return nil
    }

    private static func deviceFolder(in argument: String) -> String? {
        guard let devices = argument.range(of: "Devices/") else { return nil }
        let udid = argument[devices.upperBound...].prefix { $0 != "/" }
        guard UUID(uuidString: String(udid)) != nil else { return nil }
        return String(argument[..<devices.upperBound]) + udid
    }

    private static func tool(_ process: RunningProcess, details: ProcessDetails) -> HolderRoot? {
        if process.name == "java" {
            let arguments = details.launch(process.pid).arguments
            if let main = arguments.firstIndex(where: { $0.hasPrefix(gradle) }) {
                let version = arguments[main...].joined(separator: " ").split(separator: " ").dropFirst().first
                return buildHelper(
                    process,
                    name: ["Gradle", version.map(String.init)].compactMap { $0 }.joined(separator: " "),
                    activity: details.gradleDaemon(process.pid, details.workingDirectory(process.pid))
                )
            }
            return arguments.contains { $0.hasPrefix(kotlin) } ? buildHelper(process, name: "Kotlin") : nil
        }
        guard let agent = CodingAgent.session(of: process) else { return nil }
        var session: ClaudeSession?
        if agent == .claudeCode {
            let launch = details.launch(process.pid)
            guard !ClaudeSession.isHelper(launch) else { return nil }
            session = details.claudeSession(process, launch.environment)
        }
        let folder = details.workingDirectory(process.pid)
        return HolderRoot(
            process: process,
            family: .sessions(agent: agent.title),
            kind: .agentSession,
            name: session?.title ?? folder.map { ($0 as NSString).lastPathComponent } ?? agent.title,
            detail: folder,
            activity: session?.activity
        )
    }

    private static func buildHelper(
        _ process: RunningProcess, name: String, activity: MemoryHolder.Activity? = nil
    ) -> HolderRoot {
        HolderRoot(process: process, family: .buildHelpers, kind: .buildHelper, name: name, activity: activity)
    }
}
