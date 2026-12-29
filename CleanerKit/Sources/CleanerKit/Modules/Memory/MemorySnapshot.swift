import Darwin
import Foundation

public enum MemoryPressure: Int, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4
    /// A value the kernel returned that isn't one of the three known levels.
    case unknown = -1

    public var label: String {
        switch self {
        case .normal: return L("memory.pressure.normal")
        case .warning: return L("memory.pressure.urgent")
        case .critical: return L("memory.pressure.critical")
        case .unknown: return L("memory.pressure.unknown")
        }
    }

    /// An unknown level must not fall back to `.normal`.
    static func fromKernelLevel(_ level: Int32) -> MemoryPressure {
        MemoryPressure(rawValue: Int(level)) ?? .unknown
    }
}

public struct MemorySnapshot: Sendable {
    public let pageSize: Int64
    public let freeBytes: Int64
    public let activeBytes: Int64
    public let inactiveBytes: Int64
    public let wiredBytes: Int64
    public let compressedBytes: Int64
    public let swapTotalBytes: Int64
    public let swapUsedBytes: Int64
    public let pressure: MemoryPressure
}

public enum MemorySnapshotError: Error {
    case hostStatisticsFailed(kern_return_t)
    case sysctlFailed(name: String, errno: Int32)
    case sysctlSizeMismatch(name: String, expected: Int, actual: Int)
}

extension MemorySnapshotError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .hostStatisticsFailed(let code):
            return L("error.memory.statistics", code)
        case .sysctlFailed(let name, let errno):
            return L("error.memory.sysctl", name, errno)
        case .sysctlSizeMismatch(let name, let expected, let actual):
            return L("error.memory.sysctl_size", name, actual, expected)
        }
    }
}

extension MemorySnapshot {
    public static func current() throws -> MemorySnapshot {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        // Every mach_host_self() call adds a send right to the task port, so it is released here.
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics64(host, HOST_VM_INFO64, reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            throw MemorySnapshotError.hostStatisticsFailed(result)
        }

        let pageSize = Int64(getpagesize())

        let swap: xsw_usage = try sysctlValue(name: "vm.swapusage")
        let level: Int32 = try sysctlValue(name: "kern.memorystatus_vm_pressure_level")

        return MemorySnapshot(
            pageSize: pageSize,
            freeBytes: Int64(stats.free_count) * pageSize,
            activeBytes: Int64(stats.active_count) * pageSize,
            inactiveBytes: Int64(stats.inactive_count) * pageSize,
            wiredBytes: Int64(stats.wire_count) * pageSize,
            compressedBytes: Int64(stats.compressor_page_count) * pageSize,
            swapTotalBytes: Int64(swap.xsu_total),
            swapUsedBytes: Int64(swap.xsu_used),
            pressure: MemoryPressure.fromKernelLevel(level)
        )
    }

    private static func sysctlValue<T>(name: String) throws -> T {
        let expectedSize = MemoryLayout<T>.size
        var size = expectedSize
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard sysctlbyname(name, value, &size, nil, 0) == 0 else {
            throw MemorySnapshotError.sysctlFailed(name: name, errno: errno)
        }
        // The buffer is uninitialised, so a short write has to fail.
        guard size == expectedSize else {
            throw MemorySnapshotError.sysctlSizeMismatch(name: name, expected: expectedSize, actual: size)
        }
        return value.pointee
    }
}
