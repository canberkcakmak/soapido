import Foundation

public struct CacheCleaner: Cleaner {
    public let id = "cache"
    public let title = L("cache.module.title")
    public let dimension = ResourceDimension.disk
    public let plannedGroupIDs = [
        CacheGroup.xcode,
        CacheGroup.simulator,
        CacheGroup.androidDevices,
        CacheGroup.packageManagers,
        CacheGroup.systemCaches,
        CacheGroup.temporary,
    ]

    public let thresholds: TemporaryThresholds
    public let removal: RemovalPreference
    public let scansProtectedFolders: Bool
    public let scansExternalDisks: Bool

    private let home: URL
    private let temporaryDirectories: [URL]
    private let catalogue: CacheCatalogue
    private let discovery: DerivedDataDiscovery
    private let inventory: SimulatorInventory
    private let runningAndroidDevices: @Sendable () -> Set<String>?
    private let externalDisk: @Sendable (URL) -> ExternalDisk?
    private let now: @Sendable () -> Date

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/"),
        temporaryDirectories: [URL] = CacheCleaner.defaultTemporaryDirectories,
        thresholds: TemporaryThresholds = .default,
        removal: RemovalPreference = .trash,
        scansProtectedFolders: Bool = false,
        scansExternalDisks: Bool = false,
        discovery: DerivedDataDiscovery = DerivedDataDiscovery(),
        inventory: SimulatorInventory = SimulatorInventory(),
        runningAndroidDevices: @escaping @Sendable () -> Set<String>? = AndroidEmulator.runningDeviceNames,
        externalDisk: @escaping @Sendable (URL) -> ExternalDisk? = ExternalDisk.holding,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.home = homeDirectory
        self.temporaryDirectories = temporaryDirectories
        self.thresholds = thresholds
        self.removal = removal
        self.scansProtectedFolders = scansProtectedFolders
        self.scansExternalDisks = scansExternalDisks
        self.catalogue = CacheCatalogue(
            homeDirectory: homeDirectory,
            systemRoot: systemRoot,
            removal: removal
        )
        self.discovery = discovery
        self.inventory = inventory
        self.runningAndroidDevices = runningAndroidDevices
        self.externalDisk = externalDisk
        self.now = now
    }

    public static var defaultTemporaryDirectories: [URL] {
        [URL(fileURLWithPath: NSTemporaryDirectory()), URL(fileURLWithPath: "/private/tmp")]
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        async let measuredDevices = measureDevices()
        var measurer = LocationMeasurer()
        var items: [CleanupItem] = []
        var failures: [ScanFailure] = []
        let claimedElsewhere = AIResidueCatalogue.claimedPaths(homeDirectory: home)
        var claimedPaths = Set(claimedElsewhere.map(Self.canonicalPath))

        var elsewhere = Set<ExternalPlace>()

        func emit(_ location: CleanupLocation) {
            if let place = externalPlace(of: location), !scansExternalDisks {
                elsewhere.insert(place)
                if let url = location.url { claimedPaths.insert(Self.canonicalPath(url)) }
                return
            }
            reporting(ScanProgress(
                subject: location.url?.path ?? location.title,
                itemsFound: items.count
            ))
            guard let item = measurer.item(for: neverPreselectedElsewhere(location)) else { return }
            if let url = location.url {
                claimedPaths.insert(Self.canonicalPath(url))
            }
            items.append(item)
        }

        for location in derivedDataLocations() { emit(location) }
        for location in catalogue.locations() { emit(location) }
        if let location = xdgCacheLocation(claiming: claimedPaths) { emit(location) }
        for location in cachesChildLocations(claiming: claimedPaths) { emit(location) }
        for location in temporaryLocations() { emit(location) }

        if let note = Self.handedOverNote(claimedElsewhere, under: [
            catalogue.cachesDirectory,
            home.appendingPathComponent(".cache"),
        ]) {
            items.append(note)
        }

        items = measurer.withoutEmptyFolders(measurer.correctingSharedBytes(in: items))

        reporting(ScanProgress(subject: L("memory.family.simulators"), itemsFound: items.count))
        let devices = await measuredDevices
        items += externalRows(elsewhere.union(devices.elsewhere))
        items += devices.items
        failures += devices.failures
        measurer.join(devices.measurer)

        if let note = measurer.externalLinkNote(
            id: "cache.note.external-links",
            groupID: CacheGroup.notes
        ) {
            items.append(note)
        }
        if let note = measurer.sharedCloneNote(
            id: "cache.note.shared-clones",
            groupID: CacheGroup.notes
        ) {
            items.append(note)
        }
        if let note = measurer.sharedBetweenRowsNote(
            id: "cache.note.shared-rows",
            groupID: CacheGroup.notes
        ) {
            items.append(note)
        }

        return ScanResult(
            items: items,
            unreadablePaths: measurer.unreadablePaths,
            unreadableFileCount: measurer.unreadableFileCount,
            failures: failures
        )
    }

    private struct MeasuredDevices: Sendable {
        let items: [CleanupItem]
        let failures: [ScanFailure]
        let measurer: LocationMeasurer
        let elsewhere: Set<ExternalPlace>
    }

    private func measureDevices() async -> MeasuredDevices {
        var measurer = LocationMeasurer()
        var failures: [ScanFailure] = []
        let locations = simulatorLocations(failures: &failures) + androidDeviceLocations()
        let places = scansExternalDisks ? [] : locations.compactMap(externalPlace)
        let items = locations
            .filter { scansExternalDisks || externalPlace(of: $0) == nil }
            .compactMap { measurer.item(for: neverPreselectedElsewhere($0)) }
        return MeasuredDevices(
            items: measurer.correctingSharedBytes(in: items),
            failures: failures,
            measurer: measurer,
            elsewhere: Set(places)
        )
    }

    // MARK: - Other disks

    private struct ExternalPlace: Hashable, Sendable {
        let groupID: String
        let disk: ExternalDisk
    }

    private func externalPlace(of location: CleanupLocation) -> ExternalPlace? {
        guard location.sizing == .measured,
              let url = location.url,
              let disk = externalDisk(url),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return ExternalPlace(groupID: location.groupID, disk: disk)
    }

    private func neverPreselectedElsewhere(_ location: CleanupLocation) -> CleanupLocation {
        guard location.risk == .on, externalPlace(of: location) != nil else { return location }
        return location.with(risk: .off)
    }

    private func externalRows(_ places: Set<ExternalPlace>) -> [CleanupItem] {
        var measurer = LocationMeasurer()
        return places
            .sorted { ($0.groupID, $0.disk.name) < ($1.groupID, $1.disk.name) }
            .compactMap { place in
                measurer.item(for: CleanupLocation(
                    id: "cache.external.\(place.groupID).\(Self.slug(place.disk.name))",
                    groupID: place.groupID,
                    title: L("cache.external.title", place.disk.name),
                    url: place.disk.root,
                    sizing: .notSized,
                    evidence: .certain,
                    risk: .info,
                    method: .notRemovable(reason: L("cache.external.reason")),
                    reversibility: .none,
                    warning: L("cache.external.warning"),
                    showsWhenMissing: true
                ))
            }
    }

    // MARK: - DerivedData

    private func derivedDataLocations() -> [CleanupLocation] {
        discovery.roots().map { root in
            guard scansProtectedFolders || !ProtectedFolders.contains(root.url, inHome: home) else {
                return skippedDerivedDataLocation(for: root)
            }
            return CleanupLocation(
                id: "cache.deriveddata.\(Self.slug(Self.canonicalPath(root.url)))",
                groupID: CacheGroup.xcode,
                title: root.title,
                url: root.url,
                sizing: .measured,
                evidence: .certain,
                risk: .on,
                method: removal.method,
                reversibility: removal.reversibility
            )
        }
    }

    private func skippedDerivedDataLocation(for root: DerivedDataRoot) -> CleanupLocation {
        CleanupLocation(
            id: "cache.deriveddata.\(Self.slug(Self.canonicalPath(root.url)))",
            groupID: CacheGroup.xcode,
            title: L("cache.deriveddata.protected.title", root.title),
            url: root.url,
            sizing: .notSized,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("cache.deriveddata.protected.reason")),
            reversibility: .none,
            warning: L("cache.deriveddata.protected.warning")
        )
    }

    // MARK: - What another module answers for

    private static func handedOverNote(_ claimed: [URL], under parents: [URL]) -> CleanupItem? {
        let parentPaths = Set(parents.map(canonicalPath))
        let here = claimed.filter {
            FileManager.default.fileExists(atPath: $0.path)
                && parentPaths.contains(canonicalPath($0.deletingLastPathComponent()))
        }
        guard !here.isEmpty else { return nil }

        return CleanupItem(
            id: "cache.note.ai",
            groupID: CacheGroup.notes,
            title: L("cache.note.ai.title", here.count),
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("cache.note.ai.reason")),
            reversibility: .none,
            warning: L("cache.note.ai.warning"),
            preconditions: []
        )
    }

    // MARK: - ~/.cache

    private func xdgCacheLocation(claiming claimedPaths: Set<String>) -> CleanupLocation? {
        let directory = home.appendingPathComponent(".cache")
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        )) ?? []
        let kept = children
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .filter { !claimedPaths.contains(Self.canonicalPath($0)) }
        guard !kept.isEmpty else { return nil }

        return CleanupLocation(
            id: "cache.package.xdg-cache",
            groupID: CacheGroup.packageManagers,
            title: L("cache.xdg.title"),
            url: directory,
            sizing: .measured,
            evidence: .certain,
            risk: .on,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: kept.count == children.count ? nil : L("cache.xdg.excluded.warning"),
            removalPaths: kept
        )
    }

    // MARK: - ~/Library/Caches

    private static let refetchedCachePrefixes = [
        "ms-playwright", "SiriTTS", "textunderstandingd", "callintelligenced",
    ]
    private static let cloudCachePrefixes = ["CloudKit", "com.apple.cloudkit", "icloudmailagent"]
    private static let versionedCachePrefixes = ["ms-playwright"]

    private func cachesChildLocations(claiming claimedPaths: Set<String>) -> [CleanupLocation] {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: catalogue.cachesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        return children
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .filter { !claimedPaths.contains(Self.canonicalPath($0)) }
            .flatMap { url -> [CleanupLocation] in
                let name = url.lastPathComponent
                guard !MediaLibraryCaches.isGated(childNamed: name) else {
                    return [mediaLibraryCacheLocation(for: url)]
                }
                guard Self.versionedCachePrefixes.contains(where: name.hasPrefix) else {
                    return [cacheChildLocation(for: url, removalPaths: [])]
                }
                return versionedCacheLocations(for: url)
            }
    }

    private func cacheChildLocation(for url: URL, removalPaths: [URL]) -> CleanupLocation {
        let name = url.lastPathComponent
        return CleanupLocation(
            id: "cache.caches.\(Self.slug(name))",
            groupID: CacheGroup.systemCaches,
            title: name,
            url: url,
            sizing: .measured,
            evidence: .strong,
            risk: .off,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: Self.cacheChildWarning(name: name),
            removalPaths: removalPaths
        )
    }

    private func versionedCacheLocations(for url: URL) -> [CleanupLocation] {
        let children = ((try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil
        )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }

        var newest: [String: (version: Int, url: URL)] = [:]
        var superseded: [URL] = []
        var current: [URL] = []

        for child in children {
            guard let parsed = Self.versionedName(child.lastPathComponent) else {
                current.append(child)
                continue
            }
            guard let held = newest[parsed.name] else {
                newest[parsed.name] = (parsed.version, child)
                continue
            }
            if parsed.version > held.version {
                newest[parsed.name] = (parsed.version, child)
                superseded.append(held.url)
            } else {
                superseded.append(child)
            }
        }
        current.append(contentsOf: newest.values.map(\.url))

        guard !superseded.isEmpty else { return [cacheChildLocation(for: url, removalPaths: [])] }
        let name = url.lastPathComponent
        return [
            cacheChildLocation(
                for: url,
                removalPaths: current.sorted { $0.lastPathComponent < $1.lastPathComponent }
            ),
            CleanupLocation(
                id: "cache.caches.\(Self.slug(name)).superseded",
                groupID: CacheGroup.systemCaches,
                title: L("cache.child.superseded.title", name),
                url: nil,
                sizing: .measured,
                evidence: .strong,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("cache.child.superseded.warning"),
                removalPaths: superseded.sorted { $0.lastPathComponent < $1.lastPathComponent }
            ),
        ]
    }

    static func versionedName(_ name: String) -> (name: String, version: Int)? {
        guard let separator = name.lastIndex(of: "-") else { return nil }
        let trailing = name[name.index(after: separator)...]
        guard !trailing.isEmpty, let version = Int(trailing) else { return nil }
        let stem = String(name[name.startIndex..<separator])
        guard !stem.isEmpty else { return nil }
        return (stem, version)
    }

    private func mediaLibraryCacheLocation(for url: URL) -> CleanupLocation {
        CleanupLocation(
            id: "cache.caches.\(Self.slug(url.lastPathComponent))",
            groupID: CacheGroup.systemCaches,
            title: L("cache.child.media.title", url.lastPathComponent),
            url: url,
            sizing: .notSized,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("cache.child.media.reason")),
            reversibility: .none,
            warning: L("cache.child.media.warning")
        )
    }

    private static func cacheChildWarning(name: String) -> String {
        if cloudCachePrefixes.contains(where: name.hasPrefix) {
            return L("cache.child.cloud.warning")
        }
        if refetchedCachePrefixes.contains(where: name.hasPrefix) {
            return L("cache.child.refetched.warning")
        }
        return L("cache.child.unknown.warning")
    }

    // MARK: - Temporary files

    private func temporaryLocations() -> [CleanupLocation] {
        let reference = now()

        return temporaryDirectories.flatMap { directory -> [CleanupLocation] in
            let children = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: []
            )) ?? []

            var stale: [URL] = []
            var active: [URL] = []

            for url in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate else { continue }
                let age = reference.timeIntervalSince(modified)

                if age < thresholds.activeAge {
                    active.append(url)
                } else if age >= thresholds.staleAge {
                    stale.append(url)
                }
            }

            var locations: [CleanupLocation] = []
            if !stale.isEmpty {
                locations.append(staleTemporaryLocation(in: directory, entries: stale))
            }
            if !active.isEmpty {
                locations.append(activeTemporaryLocation(in: directory, entries: active))
            }
            return locations
        }
    }

    private func staleTemporaryLocation(in directory: URL, entries: [URL]) -> CleanupLocation {
        CleanupLocation(
            id: "cache.temp.stale.\(Self.slug(Self.canonicalPath(directory)))",
            groupID: CacheGroup.temporary,
            title: L(
                "cache.temp.stale.title",
                directory.lastPathComponent,
                DurationText.days(thresholds.staleAge),
                entries.count
            ),
            url: directory,
            sizing: .measured,
            evidence: .strong,
            risk: .off,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: L("cache.temp.stale.warning", DurationText.days(thresholds.staleAge)),
            // Checked again before removal, so an entry written to since the scan is skipped.
            preconditions: [
                Precondition(
                    statement: L(
                        "cache.temp.stale.precondition",
                        DurationText.days(thresholds.staleAge)
                    ),
                    isSatisfied: true,
                    check: .untouchedFor(seconds: thresholds.staleAge)
                )
            ],
            removalPaths: entries
        )
    }

    private func activeTemporaryLocation(in directory: URL, entries: [URL]) -> CleanupLocation {
        CleanupLocation(
            id: "cache.temp.active.\(Self.slug(Self.canonicalPath(directory)))",
            groupID: CacheGroup.temporary,
            title: L("cache.temp.active.title", directory.lastPathComponent, entries.count),
            url: directory,
            sizing: .notSized,
            evidence: .strong,
            risk: .locked,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: L("cache.temp.active.warning", DurationText.hours(thresholds.activeAge)),
            preconditions: [
                Precondition(
                    statement: L(
                        "cache.temp.active.precondition",
                        DurationText.hours(thresholds.activeAge)
                    ),
                    isSatisfied: false,
                    check: .untouchedFor(seconds: thresholds.activeAge)
                )
            ],
            removalPaths: entries
        )
    }

    // MARK: - Simulators

    private func simulatorLocations(failures: inout [ScanFailure]) -> [CleanupLocation] {
        guard inventory.isAvailable() else { return [] }

        let sets: [SimulatorDeviceSet] = [
            .default,
            .previews(userDataDirectory: catalogue.xcodeDirectory.appendingPathComponent("UserData")),
            .interfaceBuilder(userDataDirectory: catalogue.xcodeDirectory.appendingPathComponent("UserData")),
        ]

        var locations: [CleanupLocation] = []
        for set in sets {
            locations.append(contentsOf: deviceLocations(in: set, failures: &failures))
        }
        locations.append(contentsOf: runtimeLocations(failures: &failures))
        return locations
    }

    private func deviceLocations(
        in set: SimulatorDeviceSet,
        failures: inout [ScanFailure]
    ) -> [CleanupLocation] {
        let devices: [SimulatorDevice]
        do {
            devices = try inventory.devices(in: set)
        } catch {
            CleanerLog.measurement.error(
                "simulator device list failed: \(error.localizedDescription, privacy: .private)"
            )
            failures.append(
                ScanFailure(
                    id: "cache.failure.devices.\(set.id)",
                    title: L("cache.failure.devices.title", set.title),
                    detail: error.localizedDescription
                )
            )
            return []
        }

        return devices.map { device in
            let unavailable = !device.isAvailable
            let system = SimulatorLabel(name: device.name, runtimeIdentifier: device.runtimeIdentifier).system
            let place = [system, set == .default ? nil : set.title].compactMap { $0 }
            return CleanupLocation(
                id: "cache.simulator.device.\(set.id).\(device.udid)",
                groupID: CacheGroup.simulator,
                title: unavailable
                    ? L("cache.device.unavailable.title", device.name, set.title)
                    : device.name + (place.isEmpty ? "" : " (\(place.joined(separator: ", ")))"),
                url: device.dataPath,
                sizing: .measured,
                evidence: .certain,
                risk: unavailable ? .on : .off,
                method: .command(RemovalCommand(
                    executable: SimulatorInventory.xcrun,
                    arguments: ["simctl"] + set.arguments + ["delete", device.udid]
                )),
                reversibility: .none,
                warning: unavailable
                    ? L("cache.device.unavailable.warning")
                    : L("cache.device.warning"),
                preconditions: [
                    Precondition(
                        statement: L("cache.device.precondition"),
                        isSatisfied: !device.isBooted
                    )
                ],
                showsWhenMissing: true,
                lastUsedAt: device.isBooted ? nil : device.lastUsedAt
            )
        }
    }

    private func runtimeLocations(failures: inout [ScanFailure]) -> [CleanupLocation] {
        let runtimes: [SimulatorRuntime]
        do {
            runtimes = try inventory.runtimes()
        } catch {
            CleanerLog.measurement.error(
                "simulator runtime list failed: \(error.localizedDescription, privacy: .private)"
            )
            failures.append(
                ScanFailure(
                    id: "cache.failure.runtimes",
                    title: L("cache.failure.runtimes.title"),
                    detail: error.localizedDescription
                )
            )
            return []
        }

        return runtimes.map { runtime in
            let arguments = ["simctl", "runtime", "delete"]
                + (runtime.isBackedByMobileAsset ? [] : ["--keep-asset"])
                + [runtime.identifier]

            return CleanupLocation(
                id: "cache.simulator.runtime.\(runtime.identifier)",
                groupID: CacheGroup.simulator,
                title: L("cache.runtime.title", runtime.displayName),
                url: runtime.assetPath,
                sizing: .reported(logicalBytes: runtime.sizeBytes, reclaimableBytes: runtime.sizeBytes),
                evidence: .strong,
                risk: .off,
                method: runtime.isDeletable
                    ? .command(RemovalCommand(
                        executable: SimulatorInventory.xcrun,
                        arguments: arguments
                    ))
                    : .notRemovable(reason: L("cache.runtime.not_removable")),
                reversibility: .none,
                warning: L("cache.runtime.warning"),
                showsWhenMissing: true
            )
        }
    }

    // MARK: - Android emulators

    private func androidDeviceLocations() -> [CleanupLocation] {
        let devices = AndroidDeviceInventory(homeDirectory: home).devices()
        guard !devices.isEmpty else { return [] }
        let running = runningAndroidDevices()
        return devices.map { device in
            let isOff = running.map { !$0.contains(device.name) } ?? false
            return CleanupLocation(
                id: "cache.android.device.\(Self.slug(device.name))",
                groupID: CacheGroup.androidDevices,
                title: device.title,
                url: device.folder,
                sizing: .measured,
                evidence: .certain,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("cache.android.warning"),
                preconditions: [
                    Precondition(
                        statement: L("cache.android.precondition"),
                        isSatisfied: isOff,
                        check: .androidDeviceOff(name: device.name)
                    )
                ],
                removalPaths: [device.folder, device.entry],
                lastUsedAt: isOff ? device.lastUsedAt : nil
            )
        }
    }

    // MARK: - Helpers

    static func canonicalPath(_ url: URL) -> String { PathIdentity.canonical(url) }

    static func slug(_ text: String) -> String { PathIdentity.slug(text) }
}
