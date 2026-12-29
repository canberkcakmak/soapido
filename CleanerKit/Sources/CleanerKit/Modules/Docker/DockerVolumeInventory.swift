import Foundation

public enum DockerVolumeOwner: Sendable, Equatable {
    case project(String)
    case inferredProject(String)
    case unknown
}

public enum DockerVolumeAttachment: Sendable, Equatable {
    case container(name: String, image: String, destination: String, isRunning: Bool)
    case referencedElsewhere(count: Int)
    /// Not called `none`, which would be confused with `Optional.none`.
    case unattached

    public var isAttached: Bool {
        if case .unattached = self { return false }
        return true
    }
}

public struct DockerVolumeEntry: Sendable, Equatable, Identifiable {
    public let name: String
    public let isAnonymous: Bool
    public let bytes: Int64?
    public let owner: DockerVolumeOwner
    public let attachment: DockerVolumeAttachment
    public let contents: DockerStoredData

    public var id: String { name }

    public var shortName: String {
        isAnonymous ? String(name.prefix(12)) : name
    }
}

public enum DockerVolumeInventory {
    private static let projectLabels = [
        "com.docker.compose.project",
        "com.supabase.cli.project",
        "com.docker.stack.namespace",
    ]
    private static let anonymousLabel = "com.docker.volume.anonymous"

    public static func entries(
        volumes: [DockerVolumeUsage],
        containers: [DockerContainerUsage]
    ) -> [DockerVolumeEntry] {
        let known = knownProjects(volumes: volumes, containers: containers)
        let mounts = mountIndex(of: containers)

        return volumes.map { volume in
            let attachment = mounts[volume.name] ?? unexplainedAttachment(of: volume)
            return DockerVolumeEntry(
                name: volume.name,
                isAnonymous: isAnonymous(volume),
                bytes: volume.bytes,
                owner: owner(of: volume, knownProjects: known),
                attachment: attachment,
                contents: contents(of: attachment)
            )
        }
    }

    static func isAnonymous(_ volume: DockerVolumeUsage) -> Bool {
        if volume.labels[anonymousLabel] != nil { return true }
        return volume.name.count == 64
            && volume.name.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    static func owner(
        of volume: DockerVolumeUsage,
        knownProjects: Set<String>
    ) -> DockerVolumeOwner {
        for label in projectLabels {
            if let name = volume.labels[label], !name.isEmpty { return .project(name) }
        }
        guard !isAnonymous(volume), let underscore = volume.name.firstIndex(of: "_") else {
            return .unknown
        }
        let prefix = String(volume.name[volume.name.startIndex..<underscore])
        guard knownProjects.contains(prefix) else { return .unknown }
        return .inferredProject(prefix)
    }

    private static func knownProjects(
        volumes: [DockerVolumeUsage],
        containers: [DockerContainerUsage]
    ) -> Set<String> {
        var names: Set<String> = []
        for labels in volumes.map(\.labels) + containers.map(\.labels) {
            for label in projectLabels {
                if let name = labels[label], !name.isEmpty { names.insert(name) }
            }
        }
        return names
    }

    private static func mountIndex(
        of containers: [DockerContainerUsage]
    ) -> [String: DockerVolumeAttachment] {
        var index: [String: DockerVolumeAttachment] = [:]
        for container in containers {
            for mount in container.mounts where mount.isVolume {
                guard let name = mount.name else { continue }
                if case .container(_, _, _, true) = index[name] { continue }
                index[name] = .container(
                    name: container.displayName,
                    image: container.imageReference,
                    destination: mount.destination,
                    isRunning: container.isRunning
                )
            }
        }
        return index
    }

    /// The daemon says something holds it and the container list does not show what.
    private static func unexplainedAttachment(
        of volume: DockerVolumeUsage
    ) -> DockerVolumeAttachment {
        guard let count = volume.referenceCount, count > 0 else { return .unattached }
        return .referencedElsewhere(count: count)
    }

    private static func contents(of attachment: DockerVolumeAttachment) -> DockerStoredData {
        guard case .container(_, _, let destination, _) = attachment else { return .unknown }
        return DockerStoredData.atDestination(destination)
    }
}
