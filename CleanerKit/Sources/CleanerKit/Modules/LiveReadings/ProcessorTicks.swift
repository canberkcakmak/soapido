import Darwin
import Foundation

public enum ProcessorTicksError: Error {
    case hostStatisticsFailed(kern_return_t)
}

extension ProcessorTicksError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .hostStatisticsFailed(let code):
            return L("error.processor.statistics", code)
        }
    }
}

public struct ProcessorTicks: Equatable, Sendable {
    public let busy: UInt64
    public let idle: UInt64

    public init(busy: UInt64, idle: UInt64) {
        self.busy = busy
        self.idle = idle
    }

    public static func current() throws -> ProcessorTicks {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        )
        // Every mach_host_self() call adds a send right to the task port, so it is released here.
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics(host, HOST_CPU_LOAD_INFO, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            throw ProcessorTicksError.hostStatisticsFailed(result)
        }

        let user = UInt64(info.cpu_ticks.0)
        let system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2)
        let nice = UInt64(info.cpu_ticks.3)
        return ProcessorTicks(busy: user &+ system &+ nice, idle: idle)
    }

    public func busyFraction(since earlier: ProcessorTicks) -> Double? {
        guard busy >= earlier.busy, idle >= earlier.idle else { return nil }
        let workedTicks = busy - earlier.busy
        let idledTicks = idle - earlier.idle
        let total = workedTicks + idledTicks
        guard total > 0 else { return nil }
        return Double(workedTicks) / Double(total)
    }
}
