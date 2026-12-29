import Foundation

public struct DockerCleaner: Cleaner {
    public let id = "docker"
    public var title: String { L("docker.module.title") }
    public let dimension = ResourceDimension.disk

    public var plannedGroupIDs: [String] {
        [DockerGroup.images, DockerGroup.containers, DockerGroup.volumes, DockerGroup.buildCache]
    }

    private let catalogue: DockerCatalogue
    private let resolver: DockerEndpointResolver
    private let makeAPI: @Sendable (DockerEndpoint) -> DockerAPI
    private let findApplication: @Sendable () -> URL?

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.init(
            catalogue: DockerCatalogue(home: home),
            resolver: DockerEndpointResolver(home: home, environment: environment),
            makeAPI: { DockerAPI(transport: DockerSocketTransport(socketPath: $0.socketPath)) },
            findApplication: { DockerDesktop.applicationURL(home: home) }
        )
    }

    init(
        catalogue: DockerCatalogue,
        resolver: DockerEndpointResolver,
        makeAPI: @escaping @Sendable (DockerEndpoint) -> DockerAPI,
        findApplication: @escaping @Sendable () -> URL?
    ) {
        self.catalogue = catalogue
        self.resolver = resolver
        self.makeAPI = makeAPI
        self.findApplication = findApplication
    }

    // MARK: - Availability

    public func probe() async -> Availability {
        let diskImage = catalogue.measureDiskImage()
        do {
            let endpoint = try resolver.resolve()
            _ = try makeAPI(endpoint).ping()
            return .available
        } catch let error as DockerEndpointError {
            return .unavailable(reason: error.localizedDescription)
        } catch {
            return .unavailable(reason: stoppedReason(diskImage))
        }
    }

    private func stoppedReason(_ diskImage: Result<DockerDiskImage, DockerDiskImageError>) -> String {
        guard case .success(let image) = diskImage else {
            return findApplication() == nil
                ? L("docker.unavailable.not_installed")
                : L("docker.unavailable.stopped.unmeasured")
        }
        return L("docker.unavailable.stopped", DockerCatalogue.bytes(image.allocatedBytes))
    }

    // MARK: - Scan

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var measurer = LocationMeasurer()
        var items: [CleanupItem] = []
        var failures: [ScanFailure] = []

        func emit(_ location: CleanupLocation) {
            reporting(ScanProgress(subject: location.title, itemsFound: items.count))
            guard let item = measurer.item(for: location) else { return }
            items.append(item)
        }

        let endpoint: DockerEndpoint
        do {
            endpoint = try resolver.resolve()
        } catch {
            return diskImageOnly(
                measurer: &measurer,
                failure: ScanFailure(
                    id: "docker.failure.endpoint",
                    title: L("docker.failure.endpoint.title"),
                    detail: error.localizedDescription
                )
            )
        }

        var api = makeAPI(endpoint)
        if let daemon = try? api.ping() { api = api.speaking(daemon) }

        let usage: DockerDiskUsage
        do {
            reporting(ScanProgress(subject: L("docker.module.title"), itemsFound: 0))
            usage = try api.diskUsage()
        } catch {
            return diskImageOnly(
                measurer: &measurer,
                failure: ScanFailure(
                    id: "docker.failure.disk-usage",
                    title: L("docker.failure.disk_usage.title"),
                    detail: error.localizedDescription
                )
            )
        }

        let images = DockerImageInventory.entries(
            images: usage.images,
            containers: usage.containers
        )
        let volumes = DockerVolumeInventory.entries(
            volumes: usage.volumes,
            containers: usage.containers
        )

        let (origins, unreadImages) = readOrigins(of: usage.images, using: api, reporting: reporting)
        if unreadImages > 0 {
            failures.append(
                ScanFailure(
                    id: "docker.failure.image-configuration",
                    title: L("docker.failure.image_configuration.title"),
                    detail: L("docker.failure.image_configuration.detail")
                )
            )
        }

        for image in images.sorted(by: { $0.uniqueBytes > $1.uniqueBytes }) {
            emit(imageLocation(for: image))
        }
        if images.isEmpty { emit(emptyGroup(id: "docker.images.none", group: DockerGroup.images)) }

        for container in usage.containers.sorted(by: { $0.displayName < $1.displayName }) {
            emit(containerLocation(for: container, images: images))
        }
        if usage.containers.isEmpty {
            emit(emptyGroup(id: "docker.containers.none", group: DockerGroup.containers))
        }

        let orphans = volumes.filter(Self.isOrphanedAnonymous)
        if !orphans.isEmpty {
            emit(orphanedVolumesLocation(for: orphans, origins: origins))
        }
        for volume in volumes
            .filter({ !Self.isOrphanedAnonymous($0) })
            .sorted(by: { ($0.bytes ?? 0) > ($1.bytes ?? 0) }) {
            emit(volumeLocation(for: volume, origins: origins))
        }
        if volumes.isEmpty {
            emit(emptyGroup(id: "docker.volumes.none", group: DockerGroup.volumes))
        }

        emit(buildCacheLocation(for: usage.buildCache))
        emit(diskImageLocation())
        for note in catalogue.notes() { emit(note) }

        return ScanResult(
            items: items,
            unreadablePaths: measurer.unreadablePaths,
            unreadableFileCount: measurer.unreadableFileCount,
            failures: failures
        )
    }

    private func diskImageOnly(
        measurer: inout LocationMeasurer,
        failure: ScanFailure
    ) -> ScanResult {
        var items: [CleanupItem] = []
        if let item = measurer.item(for: diskImageLocation()) { items.append(item) }
        for note in catalogue.notes() {
            if let item = measurer.item(for: note) { items.append(item) }
        }
        return ScanResult(
            items: items,
            unreadablePaths: [],
            unreadableFileCount: 0,
            failures: [failure]
        )
    }

    private func readOrigins(
        of images: [DockerImageUsage],
        using api: DockerAPI,
        reporting: @escaping @Sendable (ScanProgress) -> Void
    ) -> (DockerVolumeOrigins, Int) {
        var declarations: [[String]] = []
        var unread = 0
        for image in images {
            reporting(ScanProgress(
                subject: image.repoTags.first ?? image.id,
                itemsFound: declarations.count
            ))
            guard let configuration = try? api.configuration(ofImage: image.id) else {
                unread += 1
                continue
            }
            declarations.append(configuration.declaredVolumeDestinations)
        }
        return (
            DockerVolumeOrigins.measure(declarations: declarations, isComplete: unread == 0),
            unread
        )
    }

    private func diskImageLocation() -> CleanupLocation {
        switch catalogue.measureDiskImage() {
        case .success(let image): return catalogue.diskImageLocation(for: image)
        case .failure(let error): return catalogue.diskImageLocation(for: error)
        }
    }

    // MARK: - Images

    func imageLocation(for image: DockerImageEntry) -> CleanupLocation {
        let tier = Self.tier(for: image)
        return CleanupLocation(
            id: "docker.image.\(PathIdentity.slug(image.id))",
            groupID: DockerGroup.images,
            title: image.reference.isUntagged
                ? L("docker.image.untagged.title", Self.shortID(image.id))
                : image.reference.text,
            url: nil,
            sizing: .reported(
                logicalBytes: image.bytes,
                reclaimableBytes: tier.isSelectable ? image.uniqueBytes : nil
            ),
            evidence: Self.evidence(for: image),
            risk: tier,
            method: tier.isSelectable
                ? .docker(Self.call(.delete, "/images/", id: image.id))
                : .notRemovable(reason: Self.inUseReason(image.use)),
            reversibility: .none,
            warning: Self.warning(for: image),
            showsWhenMissing: true
        )
    }

    static func tier(for image: DockerImageEntry) -> RiskTier {
        if case .runningContainer = image.use { return .info }
        switch image.origin {
        case .builtHere: return .locked
        case .unstated: return image.reference.isUntagged ? .off : .locked
        case .fromRegistry: return .off
        }
    }

    static func evidence(for image: DockerImageEntry) -> EvidenceLevel {
        switch image.origin {
        case .builtHere, .fromRegistry: return .certain
        case .unstated: return .weak
        }
    }

    static func inUseReason(_ use: DockerImageUse) -> String {
        guard case .runningContainer(let name) = use else { return L("docker.image.reason.unused") }
        return L("docker.image.reason.running", name)
    }

    static func warning(for image: DockerImageEntry) -> String {
        var sentences: [String] = []

        switch image.origin {
        case .builtHere(let project, _):
            sentences.append(L("docker.image.warning.built_here", project))
        case .fromRegistry(let host):
            sentences.append(L("docker.image.warning.registry", host))
        case .unstated:
            sentences.append(
                image.reference.isUntagged
                    ? L("docker.image.warning.untagged")
                    : L("docker.image.warning.unstated")
            )
        }

        switch image.use {
        case .runningContainer(let name):
            sentences.append(L("docker.image.warning.running", name))
        case .heldByStoppedContainer(let name):
            sentences.append(L("docker.image.warning.stopped_container", name))
        case .unused:
            sentences.append(L("docker.image.warning.unused"))
        }

        if image.tags.count > 1 {
            sentences.append(
                L("docker.image.warning.tags", image.tags.sorted().joined(separator: ", "))
            )
        }
        let unique = DockerCatalogue.bytes(image.uniqueBytes)
        if image.sharesLayers && unique != DockerCatalogue.bytes(image.bytes) {
            sentences.append(L("docker.image.warning.shared_layers", unique))
        }
        return sentences.joined(separator: " ")
    }

    // MARK: - Containers

    func containerLocation(
        for container: DockerContainerUsage,
        images: [DockerImageEntry]
    ) -> CleanupLocation {
        let holds = images.first {
            $0.id == container.imageID && $0.use == .heldByStoppedContainer(name: container.displayName)
        }
        return CleanupLocation(
            id: "docker.container.\(PathIdentity.slug(container.id))",
            groupID: DockerGroup.containers,
            title: L("docker.container.title", container.displayName, container.imageReference),
            url: nil,
            sizing: .reported(
                // The writable layer, not `SizeRootFs`: that one counts the image's shared layers.
                logicalBytes: container.writableBytes,
                reclaimableBytes: container.isRunning ? nil : container.writableBytes
            ),
            evidence: .certain,
            risk: container.isRunning ? .info : .off,
            method: container.isRunning
                ? .notRemovable(reason: L("docker.container.reason.running"))
                : .docker(Self.call(.delete, "/containers/", id: container.id)),
            reversibility: .none,
            warning: Self.warning(for: container, holding: holds),
            showsWhenMissing: true
        )
    }

    static func warning(
        for container: DockerContainerUsage,
        holding image: DockerImageEntry?
    ) -> String {
        var sentences = [
            container.isRunning
                ? L("docker.container.warning.running", container.status)
                : L("docker.container.warning.stopped", container.status)
        ]
        if let image, !container.isRunning {
            sentences.append(L("docker.container.warning.holds_image", image.reference.text))
        }
        return sentences.joined(separator: " ")
    }

    // MARK: - Volumes

    func volumeLocation(
        for volume: DockerVolumeEntry,
        origins: DockerVolumeOrigins
    ) -> CleanupLocation {
        // A volume the daemon did not size has no reference count either.
        let isRemovable = !volume.attachment.isAttached && volume.bytes != nil
        return CleanupLocation(
            id: "docker.volume.\(PathIdentity.slug(volume.name))",
            groupID: DockerGroup.volumes,
            title: volume.isAnonymous
                ? L("docker.volume.anonymous.title", volume.shortName)
                : volume.name,
            url: nil,
            sizing: .reported(
                logicalBytes: volume.bytes ?? 0,
                reclaimableBytes: isRemovable ? volume.bytes : nil
            ),
            evidence: Self.evidence(for: volume),
            risk: isRemovable ? .locked : .info,
            method: isRemovable
                ? .docker(Self.call(.delete, "/volumes/", id: volume.name))
                : .notRemovable(reason: volume.attachment.isAttached
                    ? L("docker.volume.reason.attached")
                    : L("docker.volume.reason.unmeasured")),
            reversibility: .none,
            warning: Self.warning(for: volume, origins: origins),
            preconditions: isRemovable ? [Self.unattachedPrecondition(volume.name)] : [],
            showsWhenMissing: true
        )
    }

    /// A volume can be attached between the plan and the run.
    static func unattachedPrecondition(_ name: String) -> Precondition {
        Precondition(
            statement: L("docker.volume.precondition.unattached"),
            isSatisfied: true,
            check: .dockerVolumeUnattached(name: name)
        )
    }

    static func evidence(for volume: DockerVolumeEntry) -> EvidenceLevel {
        volume.contents.isDatabase ? .certain : .weak
    }

    static func warning(for volume: DockerVolumeEntry, origins: DockerVolumeOrigins) -> String {
        var sentences: [String] = []

        switch volume.attachment {
        case .container(let name, _, let destination, _):
            sentences.append(
                volume.contents.isDatabase
                    ? L("docker.volume.warning.database", name, volume.contents.label)
                    : L("docker.volume.warning.attached", name, destination)
            )
        case .referencedElsewhere:
            sentences.append(L("docker.volume.warning.referenced"))
        case .unattached:
            if volume.bytes != nil { sentences.append(L("docker.volume.warning.unattached")) }
            if volume.isAnonymous && origins.everyDeclarationIsADatabase {
                sentences.append(L("docker.volume.warning.origins", origins.engineNames))
            }
        }

        switch volume.owner {
        case .project(let name):
            sentences.append(L("docker.volume.warning.project", name))
        case .inferredProject(let name):
            sentences.append(L("docker.volume.warning.inferred_project", name))
        case .unknown:
            if !volume.isAnonymous { sentences.append(L("docker.volume.warning.unlabelled")) }
        }

        sentences.append(L("docker.volume.warning.irreversible"))
        return sentences.joined(separator: " ")
    }

    // MARK: - Build cache

    func buildCacheLocation(for records: [DockerBuildCacheRecord]) -> CleanupLocation {
        let total = records.reduce(0) { $0 + $1.bytes }
        let shared = records.filter(\.isShared).reduce(0) { $0 + $1.bytes }
        let own = records
            .filter { !$0.isShared && !$0.isInUse }
            .reduce(0) { $0 + $1.bytes }

        guard !records.isEmpty else {
            return emptyGroup(id: "docker.build-cache.none", group: DockerGroup.buildCache)
        }
        return CleanupLocation(
            id: "docker.build-cache",
            groupID: DockerGroup.buildCache,
            title: L("docker.build_cache.title"),
            url: nil,
            sizing: .reported(
                logicalBytes: total,
                reclaimableBytes: own
            ),
            evidence: .certain,
            risk: .off,
            method: .docker(DockerCall(
                verb: .post,
                path: "/build/prune",
                label: "POST /build/prune"
            )),
            reversibility: .none,
            warning: L(
                "docker.build_cache.warning",
                DockerCatalogue.bytes(total),
                DockerCatalogue.bytes(shared),
                DockerCatalogue.bytes(own)
            ),
            showsWhenMissing: true
        )
    }

    // MARK: - Helpers

    func emptyGroup(id: String, group: String) -> CleanupLocation {
        catalogue.note(
            id: id,
            title: L("docker.empty.title"),
            warning: L("docker.empty.warning"),
            reason: L("docker.note.reason")
        ).movedTo(group: group)
    }

    static func call(
        _ verb: DockerCall.Verb,
        _ collection: String,
        id: String
    ) -> DockerCall {
        DockerCall(
            verb: verb,
            path: collection + DockerAPI.escape(id),
            label: "\(verb.rawValue) \(collection)\(shortID(id))"
        )
    }

    static func shortID(_ id: String) -> String {
        let digest = id.hasPrefix("sha256:") ? String(id.dropFirst("sha256:".count)) : id
        return String(digest.prefix(12))
    }
}

private extension CleanupLocation {
    func movedTo(group: String) -> CleanupLocation {
        CleanupLocation(
            id: id,
            groupID: group,
            title: title,
            url: url,
            sizing: sizing,
            evidence: evidence,
            risk: risk,
            method: method,
            reversibility: reversibility,
            warning: warning,
            preconditions: preconditions,
            removalPaths: removalPaths,
            showsWhenMissing: showsWhenMissing
        )
    }
}
