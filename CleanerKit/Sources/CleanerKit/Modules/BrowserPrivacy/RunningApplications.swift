import Darwin
import Foundation

public enum RunningApplications {
    public static func isRunning(bundlePath: String) -> Bool {
        let prefix = bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/"
        return executablePaths().contains { $0.hasPrefix(prefix) }
    }

    static func executablePaths() -> [String] {
        guard let table = try? ProcessList.processTable() else { return [] }
        return table.compactMap { entry in
            let pid = entry.kp_proc.p_pid
            guard pid > 0 else { return nil }
            let path = ProcessList.resolvePath(for: pid)
            return path.isEmpty ? nil : path
        }
    }
}
