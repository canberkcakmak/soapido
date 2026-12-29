import Darwin
import Foundation

public struct DockerDiskImage: Sendable, Equatable {
    public let url: URL
    public let logicalBytes: Int64
    public let allocatedBytes: Int64

    public init(url: URL, logicalBytes: Int64, allocatedBytes: Int64) {
        self.url = url
        self.logicalBytes = logicalBytes
        self.allocatedBytes = allocatedBytes
    }
}

public enum DockerDiskImageError: Error, Equatable {
    case notFound
    case unreadable(errnoValue: Int32)
}

public struct DockerDiskImageLocator: Sendable {
    static let relativePaths = [
        "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
        "Library/Containers/com.docker.docker/Data/vms/0/Docker.raw",
        "Library/Containers/com.docker.docker/Data/Docker.raw",
    ]

    private let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func candidates() -> [URL] {
        Self.relativePaths.map(home.appendingPathComponent)
    }

    public func measure() -> Result<DockerDiskImage, DockerDiskImageError> {
        var lastDenial: Int32?
        for url in candidates() {
            do {
                let facts = try FileMeasurement.facts(of: url)
                return .success(
                    DockerDiskImage(
                        url: url,
                        logicalBytes: facts.logicalBytes,
                        allocatedBytes: facts.allocatedBytes
                    )
                )
            } catch FileMeasurementError.statFailed(_, let code) where code != ENOENT {
                lastDenial = code
            } catch {
                continue
            }
        }
        if let lastDenial { return .failure(.unreadable(errnoValue: lastDenial)) }
        return .failure(.notFound)
    }
}

public enum DockerDesktop {
    static let candidates = [
        "/Applications/Docker.app",
        "/System/Volumes/Data/Applications/Docker.app",
    ]

    public static func applicationURL(
        fileSystem: FileManager = .default,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        let paths = candidates + [home.appendingPathComponent("Applications/Docker.app").path]
        return paths.first { fileSystem.fileExists(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }
}
