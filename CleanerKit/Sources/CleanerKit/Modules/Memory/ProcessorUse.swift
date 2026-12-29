import Foundation

public struct ProcessorUse: Sendable {
    private struct Key: Hashable {
        let pid: pid_t
        let startTime: TimeInterval
    }

    private let seconds: [Key: TimeInterval]
    private let takenAt: Date

    public init(_ processes: [RunningProcess], at takenAt: Date = Date()) {
        self.takenAt = takenAt
        seconds = Dictionary(
            processes.compactMap { process in
                process.processorSeconds.map { (Key(pid: process.pid, startTime: process.startTime), $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    public func share(
        of holder: MemoryHolder,
        since earlier: ProcessorUse,
        cores: Int = ProcessInfo.processInfo.activeProcessorCount
    ) -> Double? {
        let elapsed = takenAt.timeIntervalSince(earlier.takenAt)
        guard elapsed > 0, cores > 0 else { return nil }
        var spent: TimeInterval = 0
        var isRead = false
        for process in holder.processes {
            let key = Key(pid: process.pid, startTime: process.startTime)
            guard let now = seconds[key] else { continue }
            isRead = true
            spent += max(now - (earlier.seconds[key] ?? 0), 0)
        }
        return isRead ? min(spent / elapsed / Double(cores), 1) : nil
    }
}
