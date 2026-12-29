import Foundation

public struct AccessProbe: Sendable {
    private let fileSystem: AccessFileSystem
    private let currentUserID: uid_t

    public init(fileSystem: AccessFileSystem = .live, currentUserID: uid_t = getuid()) {
        self.fileSystem = fileSystem
        self.currentUserID = currentUserID
    }

    public func classify(_ path: UnreadablePath) -> AccessObstacle? {
        switch fileSystem.inspect(path.url) {
        case .failure(let code):
            switch code {
            case ENOENT, ENOTDIR:
                return nil
            case EPERM, EACCES:
                return obstacle(path, kind: .systemProtected, errnoValue: code)
            default:
                return obstacle(path, kind: .unknown, errnoValue: code)
            }

        case .facts(let facts):
            if facts.flags & UInt32(SF_RESTRICTED) != 0 {
                return obstacle(path, kind: .systemProtected, errnoValue: path.errnoValue)
            }
            guard let code = fileSystem.read(path.url, facts.isDirectory) else { return nil }
            switch code {
            case EPERM, EACCES:
                guard ownsAndMayRead(facts) else {
                    return obstacle(path, kind: .ownership, errnoValue: code)
                }
                return obstacle(path, kind: .privacyControl, errnoValue: code)
            default:
                return obstacle(path, kind: .unknown, errnoValue: code)
            }
        }
    }

    public func report(
        for paths: [UnreadablePath],
        unreadableFileCount: Int,
        fullDiskAccess: FullDiskAccessStatus,
        codeSignature: CodeSignatureStatus
    ) -> AccessReport {
        var obstacles: [AccessObstacle] = []
        var seen: Set<String> = []

        for path in paths {
            guard seen.insert(Self.canonicalPath(path.url)).inserted else { continue }
            guard let obstacle = classify(path) else { continue }
            obstacles.append(obstacle)
        }

        return AccessReport(
            fullDiskAccess: fullDiskAccess,
            codeSignature: codeSignature,
            obstacles: obstacles,
            unreadableFileCount: unreadableFileCount,
            isTruncated: unreadableFileCount > paths.count
        )
    }

    private func ownsAndMayRead(_ facts: AccessFacts) -> Bool {
        guard facts.userID == currentUserID else { return false }
        let required = facts.isDirectory ? mode_t(S_IRUSR | S_IXUSR) : mode_t(S_IRUSR)
        return facts.mode & required == required
    }

    private func obstacle(
        _ path: UnreadablePath,
        kind: AccessObstacle.Kind,
        errnoValue: Int32?
    ) -> AccessObstacle {
        AccessObstacle(url: path.url, root: path.root, kind: kind, errnoValue: errnoValue)
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardized.path
    }
}
