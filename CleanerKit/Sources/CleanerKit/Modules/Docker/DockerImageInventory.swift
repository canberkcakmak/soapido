import Foundation

public enum DockerImageUse: Sendable, Equatable {
    case runningContainer(name: String)
    case heldByStoppedContainer(name: String)
    case unused

    public var isPruned: Bool {
        if case .runningContainer = self { return false }
        return true
    }
}

public enum DockerImageOrigin: Sendable, Equatable {
    case builtHere(project: String, service: String)
    case fromRegistry(host: String)
    case unstated
}

public struct DockerImageEntry: Sendable, Equatable, Identifiable {
    public let id: String
    public let reference: DockerReference
    public let tags: [String]
    public let bytes: Int64
    public let uniqueBytes: Int64
    public let use: DockerImageUse
    public let origin: DockerImageOrigin

    public var sharesLayers: Bool { uniqueBytes < bytes }
}

public enum DockerImageInventory {
    public static func entries(
        images: [DockerImageUsage],
        containers: [DockerContainerUsage]
    ) -> [DockerImageEntry] {
        images.map { image in
            let tags = image.repoTags.filter { $0 != DockerReference.untagged }
            let reference = DockerReference.parse(tags.first ?? DockerReference.untagged)
            return DockerImageEntry(
                id: image.id,
                reference: reference,
                tags: tags,
                bytes: image.bytes,
                uniqueBytes: image.uniqueBytes,
                use: use(of: image, containers: containers),
                origin: origin(of: image, reference: reference)
            )
        }
    }

    /// Matched on the image id: the `Image` field holds what was typed, and that tag may have moved.
    static func use(
        of image: DockerImageUsage,
        containers: [DockerContainerUsage]
    ) -> DockerImageUse {
        let users = containers.filter { $0.imageID == image.id && !image.id.isEmpty }
        if let running = users.first(where: \.isRunning) {
            return .runningContainer(name: running.displayName)
        }
        if let stopped = users.first {
            return .heldByStoppedContainer(name: stopped.displayName)
        }
        if users.isEmpty && image.containerCount > 0 {
            return .heldByStoppedContainer(name: L("docker.container.unnamed"))
        }
        return .unused
    }

    static func origin(of image: DockerImageUsage, reference: DockerReference) -> DockerImageOrigin {
        if let project = image.labels["com.docker.compose.project"],
           let service = image.labels["com.docker.compose.service"],
           !project.isEmpty, !service.isEmpty {
            return .builtHere(project: project, service: service)
        }
        if let host = reference.registryHost { return .fromRegistry(host: host) }
        return .unstated
    }
}
