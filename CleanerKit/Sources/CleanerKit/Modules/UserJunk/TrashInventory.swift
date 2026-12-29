import Foundation

public struct TrashCandidate: Sendable, Equatable {
    public let url: URL
    public let volumeName: String?
    public let isHomeTrash: Bool
}

public struct TrashBin: Sendable, Equatable {
    public let url: URL
    public let volumeName: String?
    public let isHomeTrash: Bool
    public let entries: [URL]
}

public struct TrashInventory: Sendable {
    public typealias MountedVolume = MountedVolumes.Volume

    private let home: URL
    private let userID: uid_t
    private let volumes: @Sendable () -> [MountedVolume]

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        userID: uid_t = getuid(),
        volumes: @escaping @Sendable () -> [MountedVolume] = MountedVolumes.listed
    ) {
        self.home = homeDirectory
        self.userID = userID
        self.volumes = volumes
    }

    /// A read-only volume's trash cannot be emptied, so offering it would be a button that does nothing.
    static func eligibleVolumes(from candidates: [MountedVolume]) -> [(url: URL, name: String?)] {
        candidates.filter { !$0.isReadOnly }.map { (url: $0.url, name: $0.name) }
    }

    public func candidates() -> [TrashCandidate] {
        var candidates = [
            TrashCandidate(
                url: home.appendingPathComponent(".Trash"),
                volumeName: nil,
                isHomeTrash: true
            )
        ]
        for volume in Self.eligibleVolumes(from: volumes()) {
            // Built as a path: `.Trashes` on an external disk denies listing even to its owner.
            candidates.append(
                TrashCandidate(
                    url: volume.url.appendingPathComponent(".Trashes/\(userID)"),
                    volumeName: volume.name,
                    isHomeTrash: false
                )
            )
        }

        var seen: Set<String> = []
        return candidates
            .filter { seen.insert(PathIdentity.canonical($0.url)).inserted }
            .sorted { $0.url.path < $1.url.path }
    }

    public func bin(at candidate: TrashCandidate) -> TrashBin? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: candidate.url,
            includingPropertiesForKeys: nil,
            options: []
        ), !entries.isEmpty else { return nil }

        return TrashBin(
            url: candidate.url,
            volumeName: candidate.volumeName,
            isHomeTrash: candidate.isHomeTrash,
            entries: entries.sorted { $0.path < $1.path }
        )
    }
}
