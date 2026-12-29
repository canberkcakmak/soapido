import Darwin
import Foundation

public enum MemoryCleanerError: Error {
    case processReplaced(pid: pid_t)
    case signalFailed(pid: pid_t, errno: Int32)
}

extension MemoryCleanerError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .processReplaced(let pid):
            return L("error.memory.process_replaced", pid)
        case .signalFailed(let pid, let errno):
            return L("error.memory.signal_failed", pid, errno)
        }
    }
}

public struct MemoryCleaner: Cleaner {
    public static let pressureItemID = "memory.pressure"
    public static let swapItemID = "memory.swap"
    public static let unmeasuredItemID = "memory.unmeasured-processes"

    public let id = "memory"
    public let title = L("memory.module.title")
    public let dimension = ResourceDimension.memory

    private let readSnapshot: @Sendable () throws -> MemorySnapshot
    private let readProcesses: @Sendable () throws -> [RunningProcess]

    public init() {
        self.init(readSnapshot: MemorySnapshot.current, readProcesses: ProcessList.snapshot)
    }

    init(
        readSnapshot: @escaping @Sendable () throws -> MemorySnapshot = MemorySnapshot.current,
        readProcesses: @escaping @Sendable () throws -> [RunningProcess] = ProcessList.snapshot
    ) {
        self.readSnapshot = readSnapshot
        self.readProcesses = readProcesses
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var items: [CleanupItem] = []

        do {
            let snapshot = try readSnapshot()
            items.append(pressureRow(snapshot))
            items.append(swapRow(snapshot))
            reporting(ScanProgress(subject: L("group.memory.status"), itemsFound: items.count))
        } catch {
            CleanerLog.memory.error("memory snapshot failed: \(error.localizedDescription, privacy: .private)")
            items.append(memorySnapshotFailureRow())
        }

        let processes: [RunningProcess]
        do {
            processes = try readProcesses()
        } catch {
            CleanerLog.memory.error("process list failed: \(error.localizedDescription, privacy: .private)")
            processes = []
            items.append(processListFailureRow())
        }
        let unmeasuredCount = processes.filter { $0.footprintBytes == nil }.count
        reporting(ScanProgress(subject: L("group.memory.processes"), itemsFound: items.count))

        if unmeasuredCount > 0 {
            items.append(unmeasuredRow(count: unmeasuredCount))
        }

        return ScanResult(items: items)
    }

    private func pressureRow(_ snapshot: MemorySnapshot) -> CleanupItem {
        CleanupItem(
            id: Self.pressureItemID,
            groupID: CleanupGroups.memoryStatus,
            title: L("memory.pressure.title", snapshot.pressure.label),
            path: nil,
            dimension: .memory,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("memory.measurement.reason")),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }

    private func swapRow(_ snapshot: MemorySnapshot) -> CleanupItem {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        // Otherwise zero is printed as the English word "Zero".
        formatter.allowsNonnumericFormatting = false
        return CleanupItem(
            id: Self.swapItemID,
            groupID: CleanupGroups.memoryStatus,
            title: L("memory.swap.title", formatter.string(fromByteCount: snapshot.swapUsedBytes)),
            path: nil,
            dimension: .memory,
            logicalBytes: snapshot.swapUsedBytes,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("memory.swap.reason")),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }

    private func unmeasuredRow(count: Int) -> CleanupItem {
        CleanupItem(
            id: Self.unmeasuredItemID,
            groupID: CleanupGroups.memoryProcesses,
            title: L("memory.unmeasured.title", count),
            path: nil,
            dimension: .memory,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("memory.unmeasured.reason")),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }

    private func memorySnapshotFailureRow() -> CleanupItem {
        CleanupItem(
            id: "memory.snapshot-failed",
            groupID: CleanupGroups.memoryStatus,
            title: L("memory.snapshot_failed.title"),
            path: nil,
            dimension: .memory,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("memory.snapshot_failed.reason")),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }

    private func processListFailureRow() -> CleanupItem {
        CleanupItem(
            id: "memory.process-list-failed",
            groupID: CleanupGroups.memoryProcesses,
            title: L("memory.process_list_failed.title"),
            path: nil,
            dimension: .memory,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("memory.process_list_failed.reason")),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }

    public static func terminate(pid: pid_t, startTime: TimeInterval) throws {
        try send(SIGTERM, to: pid, startTime: startTime)
    }

    public static func forceTerminate(pid: pid_t, startTime: TimeInterval) throws {
        try send(SIGKILL, to: pid, startTime: startTime)
    }

    public static func terminateTree(pid: pid_t, startTime: TimeInterval, grace: Duration = .seconds(5)) throws {
        let table = try ProcessList.identities()
        let root = try verified(pid: pid, startTime: startTime, in: table)
        try end(root, with: ProcessList.descendants(of: pid, in: table), grace: grace)
    }

    static func terminate(_ processes: [RunningProcess], grace: Duration? = .seconds(5)) throws {
        guard let first = processes.first else { return }
        let table = try ProcessList.identities()
        let root = try verified(pid: first.pid, startTime: first.startTime, in: table)
        let listed = Set(processes.dropFirst().map { Survivor(pid: $0.pid, startTime: $0.startTime) })
        let rest = table.filter { listed.contains(Survivor(pid: $0.pid, startTime: $0.startTime)) }
        try end(root, with: rest, grace: grace)
    }

    private static func end(_ root: ProcessIdentity, with others: [ProcessIdentity], grace: Duration?) throws {
        try signal(SIGTERM, to: root)
        for process in others where kill(process.pid, SIGTERM) != 0 && errno != ESRCH {
            CleanerLog.memory.error("could not end \(process.pid, privacy: .public): errno \(errno, privacy: .public)")
        }
        guard let grace else { return }
        Task.detached(priority: .utility) {
            do {
                try await Task.sleep(for: grace)
            } catch {
                return
            }
            forceSurvivors(of: [root] + others)
        }
    }

    private static func forceSurvivors(of tree: [ProcessIdentity]) {
        do {
            let running = Set(try ProcessList.identities().map { Survivor(pid: $0.pid, startTime: $0.startTime) })
            for process in tree where running.contains(Survivor(pid: process.pid, startTime: process.startTime)) {
                if kill(process.pid, SIGKILL) != 0 && errno != ESRCH {
                    CleanerLog.memory.error("could not force \(process.pid, privacy: .public): errno \(errno, privacy: .public)")
                }
            }
        } catch {
            CleanerLog.memory.error("could not check what is left to force: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Ignores the parent: a process that outlives it is still the same process.
    private struct Survivor: Hashable {
        let pid: pid_t
        let startTime: TimeInterval
    }

    private static func send(_ signal: Int32, to pid: pid_t, startTime: TimeInterval) throws {
        try Self.signal(signal, to: verified(pid: pid, startTime: startTime, in: ProcessList.identities()))
    }

    private static func verified(pid: pid_t, startTime: TimeInterval, in table: [ProcessIdentity]) throws -> ProcessIdentity {
        guard let current = table.first(where: { $0.pid == pid }), current.startTime == startTime else {
            throw MemoryCleanerError.processReplaced(pid: pid)
        }
        return current
    }

    private static func signal(_ signal: Int32, to process: ProcessIdentity) throws {
        guard kill(process.pid, signal) == 0 else {
            throw MemoryCleanerError.signalFailed(pid: process.pid, errno: errno)
        }
    }
}
