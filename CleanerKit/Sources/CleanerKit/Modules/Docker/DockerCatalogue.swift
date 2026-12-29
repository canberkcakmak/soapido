import Foundation

public enum DockerGroup {
    public static let images = "docker.group.images"
    public static let containers = "docker.group.containers"
    public static let volumes = "docker.group.volumes"
    public static let buildCache = "docker.group.build-cache"
    public static let diskImage = "docker.group.disk-image"
    public static let notes = "docker.group.notes"
}

public struct DockerCatalogue: Sendable {
    private let locator: DockerDiskImageLocator

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.locator = DockerDiskImageLocator(home: home)
    }

    public func measureDiskImage() -> Result<DockerDiskImage, DockerDiskImageError> {
        locator.measure()
    }

    public func diskImageLocation(for image: DockerDiskImage) -> CleanupLocation {
        CleanupLocation(
            id: "docker.disk-image",
            groupID: DockerGroup.diskImage,
            title: L("docker.disk_image.title"),
            url: image.url,
            sizing: .reported(logicalBytes: image.logicalBytes, reclaimableBytes: nil),
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("docker.disk_image.reason")),
            reversibility: .none,
            warning: L(
                "docker.disk_image.warning",
                Self.bytes(image.logicalBytes),
                Self.bytes(image.allocatedBytes)
            ),
            showsWhenMissing: true
        )
    }

    public func diskImageLocation(for error: DockerDiskImageError) -> CleanupLocation {
        let warning: String
        switch error {
        case .notFound: warning = L("docker.disk_image.missing.warning")
        case .unreadable: warning = L("docker.disk_image.denied.warning")
        }
        return CleanupLocation(
            id: "docker.disk-image",
            groupID: DockerGroup.diskImage,
            title: L("docker.disk_image.unmeasured.title"),
            url: nil,
            sizing: .notSized,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("docker.disk_image.reason")),
            reversibility: .none,
            warning: warning,
            showsWhenMissing: true
        )
    }

    public func notes() -> [CleanupLocation] {
        [
            note(
                id: "docker.note.inside-the-image",
                title: L("docker.note.inside_image.title"),
                warning: L("docker.note.inside_image.warning"),
                reason: L("docker.note.reason")
            ),
            note(
                id: "docker.note.beyond-df",
                title: L("docker.note.beyond_df.title"),
                warning: L("docker.note.beyond_df.warning"),
                reason: L("docker.note.reason")
            ),
        ]
    }

    func note(id: String, title: String, warning: String, reason: String) -> CleanupLocation {
        CleanupLocation(
            id: id,
            groupID: DockerGroup.notes,
            title: title,
            url: nil,
            sizing: .notSized,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: reason),
            reversibility: .none,
            warning: warning,
            showsWhenMissing: true
        )
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
