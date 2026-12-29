import Foundation

extension DockerCleaner {
    static func isOrphanedAnonymous(_ volume: DockerVolumeEntry) -> Bool {
        volume.isAnonymous && volume.attachment == .unattached && volume.bytes != nil
    }

    func orphanedVolumesLocation(
        for volumes: [DockerVolumeEntry],
        origins: DockerVolumeOrigins
    ) -> CleanupLocation {
        let bytes = volumes.reduce(0) { $0 + ($1.bytes ?? 0) }
        return CleanupLocation(
            id: "docker.volumes.orphaned-anonymous",
            groupID: DockerGroup.volumes,
            title: L("docker.volume.orphans.title", volumes.count),
            url: nil,
            sizing: .reported(logicalBytes: bytes, reclaimableBytes: bytes),
            evidence: volumes.map { Self.evidence(for: $0) }.min() ?? .weak,
            risk: .locked,
            method: .calls(volumes.map(Self.removal(of:))),
            reversibility: .none,
            warning: Self.warning(forOrphans: volumes, origins: origins),
            showsWhenMissing: true
        )
    }

    private static func removal(of volume: DockerVolumeEntry) -> CallTarget {
        CallTarget(
            call: .docker(call(.delete, "/volumes/", id: volume.name)),
            title: L("docker.volume.anonymous.title", volume.shortName),
            estimatedBytes: volume.bytes,
            preconditions: [unattachedPrecondition(volume.name)]
        )
    }

    static func warning(forOrphans volumes: [DockerVolumeEntry], origins: DockerVolumeOrigins) -> String {
        var sentences = [L("docker.volume.orphans.warning")]
        if origins.everyDeclarationIsADatabase {
            sentences.append(L("docker.volume.orphans.warning.origins", origins.engineNames))
        }
        let projects = Set(volumes.compactMap { volume -> String? in
            guard case .project(let name) = volume.owner else { return nil }
            return name
        })
        if !projects.isEmpty {
            sentences.append(
                L("docker.volume.orphans.warning.projects", projects.sorted().joined(separator: ", "))
            )
        }
        sentences.append(L("docker.volume.warning.irreversible"))
        return sentences.joined(separator: " ")
    }
}
