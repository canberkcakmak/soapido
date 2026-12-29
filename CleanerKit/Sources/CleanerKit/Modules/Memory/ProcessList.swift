import Darwin
import Foundation

public struct RunningProcess: Sendable, Identifiable {
    public var id: pid_t { pid }
    public let pid: pid_t
    public let name: String
    public let path: String
    public let footprintBytes: Int64?
    public let processorSeconds: TimeInterval?
    public let startTime: TimeInterval
    public let canSignal: Bool
    public let hasTerminal: Bool
    /// Zero when unknown; 1 is launchd, the parent of an orphan.
    public let parentPID: pid_t
    /// The process macOS holds accountable for this one; its own pid when there is none.
    public let responsiblePID: pid_t

    public init(
        pid: pid_t,
        name: String,
        path: String,
        footprintBytes: Int64?,
        processorSeconds: TimeInterval? = nil,
        startTime: TimeInterval,
        canSignal: Bool,
        hasTerminal: Bool = true,
        parentPID: pid_t = 0,
        responsiblePID: pid_t? = nil
    ) {
        self.pid = pid
        self.name = name
        self.path = path
        self.footprintBytes = footprintBytes
        self.processorSeconds = processorSeconds
        self.startTime = startTime
        self.canSignal = canSignal
        self.hasTerminal = hasTerminal
        self.parentPID = parentPID
        self.responsiblePID = responsiblePID ?? pid
    }
}

public protocol ProcessNode {
    var pid: pid_t { get }
    var parentPID: pid_t { get }
}

extension RunningProcess: ProcessNode {}

public struct ProcessIdentity: ProcessNode, Hashable, Sendable {
    public let pid: pid_t
    public let parentPID: pid_t
    public let startTime: TimeInterval
}

public struct ProcessLaunch: Sendable, Equatable {
    public let arguments: [String]
    public let environment: [String: String]

    public init(arguments: [String] = [], environment: [String: String] = [:]) {
        self.arguments = arguments
        self.environment = environment
    }
}

public enum ProcessListError: Error {
    case sysctlFailed(errno: Int32)
}

extension ProcessListError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .sysctlFailed(let errno):
            return L("error.process_list", errno)
        }
    }
}

public enum ProcessList {
    /// The kernel pads its size answer only slightly, so a growing table can overrun.
    private static let headroomEntries = 128
    private static let attemptLimit = 3

    static func processTable() throws -> ArraySlice<kinfo_proc> {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        let stride = MemoryLayout<kinfo_proc>.stride
        var lastErrno = ENOMEM

        for _ in 0..<attemptLimit {
            var sized = 0
            guard sysctl(&name, 4, nil, &sized, nil, 0) == 0 else {
                throw ProcessListError.sysctlFailed(errno: errno)
            }

            // An overrun fails with ENOMEM and reports zero length, so the size is asked again.
            var length = sized + headroomEntries * stride
            var entries = [kinfo_proc](repeating: kinfo_proc(), count: length / stride)
            if sysctl(&name, 4, &entries, &length, nil, 0) == 0 {
                return entries.prefix(length / stride)
            }

            lastErrno = errno
            guard lastErrno == ENOMEM else {
                throw ProcessListError.sysctlFailed(errno: lastErrno)
            }
        }
        throw ProcessListError.sysctlFailed(errno: lastErrno)
    }

    public static func snapshot() throws -> [RunningProcess] {
        try processTable().compactMap(process(from:))
    }

    public static func identities() throws -> [ProcessIdentity] {
        try processTable().compactMap { entry in
            guard entry.kp_proc.p_pid > 0 else { return nil }
            return ProcessIdentity(pid: entry.kp_proc.p_pid, parentPID: entry.kp_eproc.e_ppid, startTime: startTime(of: entry))
        }
    }

    public static func isAnyRunning(_ processes: [RunningProcess]) -> Bool {
        let started = Dictionary(processes.map { ($0.pid, $0.startTime) }, uniquingKeysWith: { first, _ in first })
        do {
            return try processTable().contains { entry in
                Int32(entry.kp_proc.p_stat) != SZOMB && started[entry.kp_proc.p_pid] == startTime(of: entry)
            }
        } catch {
            CleanerLog.memory.error("could not check what still runs: \(error.localizedDescription, privacy: .public)")
            return true
        }
    }

    private static func startTime(of entry: kinfo_proc) -> TimeInterval {
        TimeInterval(entry.kp_proc.p_starttime.tv_sec) + TimeInterval(entry.kp_proc.p_starttime.tv_usec) / 1_000_000
    }

    public static func descendants<Node: ProcessNode>(of pid: pid_t, in processes: [Node]) -> [Node] {
        descendants(of: pid, children: children(in: processes))
    }

    public static func children<Node: ProcessNode>(in processes: [Node]) -> [pid_t: [Node]] {
        Dictionary(grouping: processes, by: \.parentPID)
    }

    public static func descendants<Node: ProcessNode>(of pid: pid_t, children: [pid_t: [Node]]) -> [Node] {
        var found: [Node] = []
        var queue = children[pid] ?? []
        while let next = queue.popLast() {
            found.append(next)
            queue.append(contentsOf: children[next.pid] ?? [])
        }
        return found
    }

    static func displayName(path: String, fallback: String) -> String {
        let lastComponent = (path as NSString).lastPathComponent
        return lastComponent.isEmpty ? fallback : lastComponent
    }

    private static func process(from entry: kinfo_proc) -> RunningProcess? {
        let pid = entry.kp_proc.p_pid
        guard pid > 0 else { return nil }

        var comm = entry.kp_proc.p_comm
        let shortName = withUnsafePointer(to: &comm) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) {
                String(cString: $0)
            }
        }

        let path = resolvePath(for: pid)
        // `p_comm` is capped at MAXCOMLEN, which turns real names into "com.docker.backe" and "Brave
        // Browser He".
        let name = Self.displayName(path: path, fallback: shortName)
        let usage = resolveUsage(for: pid)

        return RunningProcess(
            pid: pid,
            name: name,
            path: path,
            footprintBytes: usage?.footprintBytes,
            processorSeconds: usage?.processorSeconds,
            startTime: startTime(of: entry),
            canSignal: kill(pid, 0) == 0,
            hasTerminal: hasTerminal(deviceID: entry.kp_eproc.e_tdev),
            parentPID: entry.kp_eproc.e_ppid,
            responsiblePID: ResponsibleProcess.pid(for: pid)
        )
    }

    static func hasTerminal(deviceID: dev_t) -> Bool { deviceID != -1 }

    /// Both empty when refused: half a command line must not be matched.
    public static func launch(for pid: pid_t) -> ProcessLaunch {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return ProcessLaunch()
        }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return ProcessLaunch() }

        var count: Int32 = 0
        withUnsafeMutableBytes(of: &count) { destination in
            buffer.withUnsafeBytes { source in
                destination.copyBytes(from: UnsafeRawBufferPointer(rebasing: source[0..<4]))
            }
        }
        guard count > 0 else { return ProcessLaunch() }

        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }

        func nextString() -> String {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            defer { index += 1 }
            return String(decoding: buffer[start..<index].map(UInt8.init(bitPattern:)), as: UTF8.self)
        }

        var arguments: [String] = []
        while index < size, arguments.count < Int(count) {
            arguments.append(nextString())
        }

        var environment: [String: String] = [:]
        while index < size {
            let entry = nextString()
            guard !entry.isEmpty else { break }
            guard let separator = entry.firstIndex(of: "=") else { continue }
            environment[String(entry[..<separator])] = String(entry[entry.index(after: separator)...])
        }
        return ProcessLaunch(arguments: arguments, environment: environment)
    }

    public static func resolvePath(for pid: pid_t) -> String {
        // PROC_PIDPATHINFO_MAXSIZE is unavailable in Swift; this is its expansion.
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let written = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard written > 0 else { return "" }
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    public static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    struct Usage {
        let footprintBytes: Int64
        let processorSeconds: TimeInterval
    }

    /// Seconds in one tick of the clock the kernel counts processor time with.
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }()

    /// Internal so tests can use known pids, such as launchd.
    static func resolveUsage(for pid: pid_t) -> Usage? {
        var usage = rusage_info_v4()
        let status: Int32 = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { reboundPointer in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, reboundPointer)
            }
        }
        guard status == 0 else { return nil }
        return Usage(
            footprintBytes: Int64(usage.ri_phys_footprint),
            processorSeconds: Double(usage.ri_user_time + usage.ri_system_time) * secondsPerTick
        )
    }
}
