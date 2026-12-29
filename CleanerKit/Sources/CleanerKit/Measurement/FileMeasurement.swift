import Foundation

public struct FileFacts: Sendable, Equatable {
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
    public let isSparse: Bool
    public let isDataless: Bool
    public let isDirectory: Bool
    public let isRegularFile: Bool
    public let isSymbolicLink: Bool
    public let device: Int32
    public let inode: UInt64
    public let linkCount: UInt16
}

public enum FileMeasurementError: Error {
    case statFailed(path: String, errno: Int32)
}

extension FileMeasurementError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .statFailed(let path, let errno):
            return L("error.file.stat_failed", path, errno)
        }
    }
}

public enum FileMeasurement {
    /// SF_DATALESS is not exposed to Swift; the value comes from sys/stat.h.
    private static let datalessFlag: UInt32 = 0x4000_0000
    private static let compressedFlag: UInt32 = 0x0000_0020

    public static func facts(of url: URL) throws -> FileFacts {
        var status = stat()
        guard lstat(url.path, &status) == 0 else {
            throw FileMeasurementError.statFailed(path: url.path, errno: errno)
        }
        return facts(from: status)
    }

    /// Separate from `facts(of:)` for tests: chflags cannot set SF_DATALESS or UF_COMPRESSED.
    static func facts(from status: stat) -> FileFacts {
        let logical = Int64(status.st_size)
        let allocated = Int64(status.st_blocks) * 512
        let dataless = (status.st_flags & datalessFlag) != 0
        // A compressed file also occupies less than its logical size, so it is excluded from the sparse test.
        let compressed = (status.st_flags & compressedFlag) != 0

        let isRegular = (status.st_mode & S_IFMT) == S_IFREG
        let sparse = isRegular && !dataless && !compressed && logical > 0 && allocated < logical
        let directory = (status.st_mode & S_IFMT) == S_IFDIR

        return FileFacts(
            logicalBytes: logical,
            allocatedBytes: allocated,
            isSparse: sparse,
            isDataless: dataless,
            isDirectory: directory,
            isRegularFile: isRegular,
            isSymbolicLink: (status.st_mode & S_IFMT) == S_IFLNK,
            device: status.st_dev,
            inode: status.st_ino,
            linkCount: status.st_nlink
        )
    }
}
