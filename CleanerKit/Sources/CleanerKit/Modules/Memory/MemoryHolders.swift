import Foundation

public struct MemoryHolder: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable {
        case application(bundlePath: String)
        case simulator(udid: String, deviceSet: String)
        case androidDevice(AndroidEmulator?)
        case agentSession
        case buildHelper
        case sharedService
        case leftover
        case program
        case family
    }

    public enum Activity: Sendable, Equatable {
        case working
        case idle(since: Date)
    }

    public let id: String
    public let name: String
    public let detail: String?
    public let activity: Activity?
    public let kind: Kind
    public let processes: [RunningProcess]
    public let parts: [MemoryHolder]

    init(
        id: String,
        name: String,
        detail: String? = nil,
        activity: Activity? = nil,
        kind: Kind,
        processes: [RunningProcess],
        parts: [MemoryHolder] = []
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.activity = activity
        self.kind = kind
        self.processes = processes
        self.parts = parts
    }

    public var bundlePath: String? {
        guard case .application(let path) = kind else { return nil }
        return path
    }

    public var footprintBytes: Int64 {
        processes.reduce(0) { $0 + ($1.footprintBytes ?? 0) }
    }

    public var isPartOfSystem: Bool {
        kind == .program && processes.allSatisfy { ExecutablePath.isSystem($0.path) }
    }

    public var canEnd: Bool {
        kind != .family && kind != .sharedService && processes.allSatisfy(\.canSignal)
    }

    public func closableParts(idleBefore: Date) -> [MemoryHolder] {
        parts.filter { part in
            guard part.canEnd else { return false }
            guard part.kind == .agentSession else { return true }
            guard case .idle(let since) = part.activity else { return false }
            return since < idleBefore
        }
    }

    public var openedAt: Date? {
        processes.map(\.startTime).min().map(Date.init(timeIntervalSince1970:))
    }

    public var isDocker: Bool {
        bundlePath.flatMap { Bundle(path: $0)?.bundleIdentifier } == "com.docker.docker"
    }

    public static func == (lhs: MemoryHolder, rhs: MemoryHolder) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.processes.map(\.pid) == rhs.processes.map(\.pid)
    }
}

public enum MemoryHolders {
    private static let simulatorServicesPath = "/CoreSimulator.framework/"
    private static let simulatorServicesID = "simulators:services"

    public static func heaviest(
        _ processes: [RunningProcess],
        excluding own: pid_t = getpid(),
        details: ProcessDetails = .live,
        limit: Int = .max
    ) -> [MemoryHolder] {
        Array(
            group(processes, details: details)
                .filter { holder in holder.footprintBytes > 0 && !holder.processes.contains { $0.pid == own } }
                .sorted { $0.footprintBytes > $1.footprintBytes }
                .prefix(limit)
        )
    }

    public static func group(_ processes: [RunningProcess], details: ProcessDetails = .live) -> [MemoryHolder] {
        let roots = HolderRoots(in: processes, details: details)
        let bundles = ApplicationBundles(of: processes)
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var members: [String: [RunningProcess]] = [:]
        var rootOf: [String: HolderRoot] = [:]
        var programOf: [String: RunningProcess] = [:]
        var bundleOf: [String: String] = [:]
        var order: [String] = []

        for process in processes {
            let key: String
            if let root = roots.device(of: process) {
                key = "root:\(root.process.pid)"
                rootOf[key] = root
            } else if let bundle = bundles.named[process.pid] {
                key = bundle
                bundleOf[key] = bundle
            } else if let root = roots.tool(of: process) {
                key = "root:\(root.process.pid)"
                rootOf[key] = root
            } else if roots.hasSimulators, process.path.contains(simulatorServicesPath) {
                key = simulatorServicesID
            } else if let bundle = bundles.inferred[process.pid] {
                key = bundle
                bundleOf[key] = bundle
            } else {
                let program = starter(of: process, in: byPID)
                key = "pid:\(program.pid)"
                programOf[key] = program
            }
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(process)
        }

        var single: [MemoryHolder] = []
        var families: [HolderFamily: [MemoryHolder]] = [:]
        for key in order {
            let processes = members[key] ?? []
            if let root = rootOf[key] {
                families[root.family, default: []].append(MemoryHolder(
                    id: key,
                    name: root.name,
                    detail: root.detail,
                    activity: root.activity,
                    kind: root.kind,
                    processes: [root.process] + processes.filter { $0.pid != root.process.pid }
                ))
            } else if key == simulatorServicesID {
                families[.simulators, default: []].append(MemoryHolder(
                    id: key, name: L("memory.simulator.services"), kind: .sharedService, processes: processes
                ))
            } else if let bundle = bundleOf[key] {
                let name = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
                single.append(MemoryHolder(id: key, name: name, kind: .application(bundlePath: bundle), processes: processes))
            } else if let program = programOf[key] {
                single.append(MemoryHolder(
                    id: key,
                    name: program.name,
                    detail: project(of: program, details: details),
                    kind: .program,
                    processes: [program] + processes.filter { $0.pid != program.pid }
                ))
            }
        }
        return single + families.map { family, parts in
            let parts = parts.sorted { $0.footprintBytes > $1.footprintBytes }
            return MemoryHolder(
                id: family.id,
                name: family.name,
                kind: .family,
                processes: parts.flatMap(\.processes),
                parts: parts
            )
        }
    }

    private static func starter(of process: RunningProcess, in byPID: [pid_t: RunningProcess]) -> RunningProcess {
        var first = process
        for _ in 0..<HolderRoots.depthLimit {
            guard let parent = byPID[first.parentPID], parent.pid != first.pid,
                  !parent.path.isEmpty, parent.path == first.path
            else { return first }
            first = parent
        }
        return first
    }

    private static func project(of program: RunningProcess, details: ProcessDetails) -> String? {
        guard !ExecutablePath.isSystem(program.path), let folder = details.workingDirectory(program.pid),
              folder != "/", folder != NSHomeDirectory()
        else { return nil }
        return folder
    }
}

private struct ApplicationBundles {
    private(set) var named: [pid_t: String] = [:]
    /// After an update Chrome runs from a signed clone whose path does not name its bundle.
    private(set) var inferred: [pid_t: String] = [:]

    init(of processes: [RunningProcess]) {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        for process in processes {
            guard let bundle = ExecutablePath.outermostApplication(process.path) else { continue }
            named[process.pid] = bundle
            if process.responsiblePID != process.pid {
                inferred[process.responsiblePID] = bundle
            }
        }
        for process in processes where named[process.pid] == nil {
            if ExecutablePath.isSystemService(process.path),
               process.responsiblePID != process.pid,
               let owner = byPID[process.responsiblePID],
               let bundle = ExecutablePath.outermostApplication(owner.path) {
                named[process.pid] = bundle
            }
        }
    }
}
