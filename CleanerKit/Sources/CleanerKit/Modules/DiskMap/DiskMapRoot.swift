import Foundation

public struct DiskMapRoot: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable {
        case home
        case personalFolder
        case volume
        case chosen
    }

    public let url: URL
    public let name: String
    public let kind: Kind

    public init(url: URL, name: String, kind: Kind) {
        self.url = url
        self.name = name
        self.kind = kind
    }

    public var id: String { PathIdentity.canonical(url) }

    public var isGated: Bool { PrivacyGate.isGated(url) }
}

public enum DiskMapRoots {
    public static func offered(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        volumes: [MountedVolumes.Volume] = MountedVolumes.listed()
    ) -> [DiskMapRoot] {
        var roots = [DiskMapRoot(url: homeDirectory, name: L("map.root.home"), kind: .home)]

        for folder in ProtectedFolders.folders(inHome: homeDirectory)
        where FileManager.default.fileExists(atPath: folder.path) {
            roots.append(
                DiskMapRoot(
                    url: folder,
                    // Uses macOS's own name for the folder.
                    name: FileManager.default.displayName(atPath: folder.path),
                    kind: .personalFolder
                )
            )
        }

        for volume in volumes {
            roots.append(
                DiskMapRoot(
                    url: volume.url,
                    name: volume.name ?? volume.url.path,
                    kind: .volume
                )
            )
        }

        var seen: Set<String> = []
        return roots.filter { seen.insert($0.id).inserted }
    }
}
