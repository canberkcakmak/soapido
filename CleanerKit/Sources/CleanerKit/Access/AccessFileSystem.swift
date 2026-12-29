import Foundation

public struct AccessFacts: Sendable, Equatable {
    public let userID: uid_t
    public let mode: mode_t
    public let flags: UInt32
    public let isDirectory: Bool

    public init(userID: uid_t, mode: mode_t, flags: UInt32, isDirectory: Bool) {
        self.userID = userID
        self.mode = mode
        self.flags = flags
        self.isDirectory = isDirectory
    }
}

public enum AccessInspection: Sendable, Equatable {
    case facts(AccessFacts)
    case failure(errnoValue: Int32)
}

public struct AccessFileSystem: Sendable {
    public var inspect: @Sendable (URL) -> AccessInspection
    public var read: @Sendable (URL, Bool) -> Int32?

    public init(
        inspect: @escaping @Sendable (URL) -> AccessInspection,
        read: @escaping @Sendable (URL, Bool) -> Int32?
    ) {
        self.inspect = inspect
        self.read = read
    }

    public static let live = AccessFileSystem(
        inspect: { url in
            var status = stat()
            guard lstat(url.path, &status) == 0 else { return .failure(errnoValue: errno) }
            return .facts(
                AccessFacts(
                    userID: status.st_uid,
                    mode: status.st_mode & 0o7777,
                    flags: status.st_flags,
                    isDirectory: (status.st_mode & S_IFMT) == S_IFDIR
                )
            )
        },
        read: { url, isDirectory in
            if isDirectory {
                guard let handle = opendir(url.path) else { return errno }
                closedir(handle)
                return nil
            }
            let descriptor = open(url.path, O_RDONLY)
            guard descriptor >= 0 else { return errno }
            close(descriptor)
            return nil
        }
    )
}
