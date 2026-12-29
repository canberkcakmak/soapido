import Foundation

public enum RunningStatus: Sendable, Equatable {
    case running(name: String)
    case notRunning
    case unknown
}

public enum RunningPrograms {
    public static func status(under directory: URL) -> RunningStatus {
        guard let processes = processes(under: directory) else { return .unknown }
        return processes.first.map { .running(name: $0.name) } ?? .notRunning
    }

    public static func processes(under directory: URL) -> [RunningProcess]? {
        let root = PathIdentity.canonical(directory)
        guard let processes = try? ProcessList.snapshot() else { return nil }
        return processes.filter { process in
            guard !process.path.isEmpty else { return false }
            let path = PathIdentity.canonical(URL(fileURLWithPath: process.path))
            return path == root || path.hasPrefix(root + "/")
        }
    }

    public static func isRunning(under directory: URL) -> Bool {
        status(under: directory) != .notRunning
    }
}
