import Darwin
import Foundation

public extension AccessObstacle {
    var systemReason: String? {
        guard let errnoValue else { return nil }
        switch errnoValue {
        case EPERM, EACCES: return L("access.cause.denied")
        case ENOENT, ENOTDIR: return L("access.cause.missing")
        default: return L("access.cause.other", Self.systemMessage(for: errnoValue))
        }
    }

    static func causesDiffer(among obstacles: [AccessObstacle]) -> Bool {
        Set(obstacles.map { $0.errnoValue }).count > 1
    }

    /// `strerror` returns shared storage, and the scan reports from several threads.
    private static func systemMessage(for code: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        strerror_r(code, &buffer, buffer.count)
        let message = String(cString: buffer)
        return message.isEmpty ? String(code) : message
    }
}
