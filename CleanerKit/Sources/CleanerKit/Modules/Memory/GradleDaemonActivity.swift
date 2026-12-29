import Foundation

enum GradleDaemonActivity {
    private static let mark = Data("Marking the daemon as ".utf8)
    private static let lineBreak = UInt8(ascii: "\n")

    static func read(pid: pid_t, workingDirectory: String?) -> MemoryHolder.Activity? {
        guard let workingDirectory else { return nil }
        let log = URL(fileURLWithPath: workingDirectory).appendingPathComponent("daemon-\(pid).out.log")
        // Mapped, because the log of a long day of builds runs to many megabytes.
        guard let data = try? Data(contentsOf: log, options: .alwaysMapped) else { return nil }
        return latest(in: data)
    }

    static func latest(in log: Data) -> MemoryHolder.Activity? {
        guard let found = log.range(of: mark, options: .backwards) else { return nil }
        let state = String(decoding: log[found.upperBound...].prefix { $0 != UInt8(ascii: ",") && $0 != lineBreak }, as: UTF8.self)
        guard state == "idle" else { return .working }
        let start = log[..<found.lowerBound].lastIndex(of: lineBreak).map { $0 + 1 } ?? log.startIndex
        let stamp = String(decoding: log[start..<found.lowerBound].prefix { $0 != UInt8(ascii: " ") }, as: UTF8.self)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return formatter.date(from: stamp).map { .idle(since: $0) }
    }
}
