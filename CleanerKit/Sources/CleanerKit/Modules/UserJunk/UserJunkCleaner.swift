import Foundation

public struct UserJunkCleaner: Cleaner {
    public struct Sections: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let trash = Sections(rawValue: 1 << 0)
        public static let deviceBackups = Sections(rawValue: 1 << 1)
        public static let mail = Sections(rawValue: 1 << 2)
        public static let staleDownloads = Sections(rawValue: 1 << 3)

        public static let `default`: Sections = [.trash, .deviceBackups, .mail]
        public static let all: Sections = [.trash, .deviceBackups, .mail, .staleDownloads]
    }

    public let id = "user-junk"
    public var title: String { L("junk.module.title") }
    public let dimension = ResourceDimension.disk

    public let sections: Sections
    public let removal: RemovalPreference

    public var plannedGroupIDs: [String] {
        var ids: [String] = []
        if sections.contains(.trash) { ids.append(JunkGroup.trash) }
        if sections.contains(.deviceBackups) {
            ids.append(JunkGroup.deviceBackups)
            ids.append(JunkGroup.firmware)
        }
        if sections.contains(.mail) { ids.append(JunkGroup.mail) }
        if sections.contains(.staleDownloads) {
            ids.append(JunkGroup.installers)
            ids.append(JunkGroup.downloads)
        }
        return ids
    }

    private let home: URL
    private let catalogue: UserJunkCatalogue
    private let trash: TrashInventory
    private let backups: DeviceBackupInventory
    private let downloads: DownloadsInventory
    private let firmware: FirmwareInventory
    private let attachedImages: @Sendable () -> Set<String>

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        sections: Sections = .default,
        removal: RemovalPreference = .trash,
        trash: TrashInventory? = nil,
        backups: DeviceBackupInventory? = nil,
        downloads: DownloadsInventory? = nil,
        firmware: FirmwareInventory? = nil,
        attachedImages: @escaping @Sendable () -> Set<String> = AttachedDiskImages.paths,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.home = homeDirectory
        self.sections = sections
        self.removal = removal
        self.catalogue = UserJunkCatalogue(homeDirectory: homeDirectory)
        self.trash = trash ?? TrashInventory(homeDirectory: homeDirectory)
        self.backups = backups ?? DeviceBackupInventory(homeDirectory: homeDirectory)
        self.firmware = firmware ?? FirmwareInventory(homeDirectory: homeDirectory)
        self.attachedImages = attachedImages
        self.downloads = downloads ?? DownloadsInventory(
            downloadsDirectory: homeDirectory.appendingPathComponent("Downloads"),
            now: now
        )
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var measurer = LocationMeasurer()
        var items: [CleanupItem] = []

        func emit(_ location: CleanupLocation) {
            reporting(ScanProgress(
                subject: location.url?.path ?? location.title,
                itemsFound: items.count
            ))
            guard let item = measurer.item(for: location) else { return }
            items.append(item)
        }

        if sections.contains(.trash) {
            for candidate in trash.candidates() {
                guard guardRoot(
                    candidate.url,
                    groupID: JunkGroup.trash,
                    items: &items,
                    measurer: &measurer
                ) else { continue }
                guard let bin = trash.bin(at: candidate) else { continue }
                emit(trashLocation(for: bin))
            }
        }

        if sections.contains(.deviceBackups),
           guardRoot(
               backups.directory,
               groupID: JunkGroup.deviceBackups,
               items: &items,
               measurer: &measurer
           ) {
            for backup in backups.backups() { emit(backupLocation(for: backup)) }
        }

        if sections.contains(.deviceBackups) {
            for directory in firmware.directories where guardRoot(
                directory,
                groupID: JunkGroup.firmware,
                items: &items,
                measurer: &measurer
            ) {
                for image in firmware.images(in: directory) { emit(firmwareLocation(for: image)) }
            }
        }

        if sections.contains(.mail) {
            for location in catalogue.locations() {
                if location.sizing == .measured, let url = location.url, !guardRoot(
                    url,
                    groupID: location.groupID,
                    items: &items,
                    measurer: &measurer
                ) { continue }
                emit(location)
            }
        }

        var downloadRows: [CleanupItem] = []
        var staleEntries: [StaleDownload] = []
        if sections.contains(.staleDownloads) {
            if guardRoot(
                downloads.downloadsDirectory,
                groupID: JunkGroup.downloads,
                items: &items,
                measurer: &measurer
            ) {
                let installers = downloads.installers()
                let attached = installers.isEmpty ? [] : attachedImages()
                for installer in installers {
                    emit(installerLocation(for: installer, isAttached: attached.contains(
                        PathIdentity.canonical(installer)
                    )))
                }
                let listed = Set(installers.map(PathIdentity.canonical))
                staleEntries = downloads.staleEntries().filter { !listed.contains(PathIdentity.canonical($0.url)) }
                downloadRows = measuredDownloads(
                    staleEntries,
                    reporting: reporting,
                    measurer: &measurer
                )
            }
        } else {
            items.append(skippedDownloadsItem())
        }

        items = measurer.correctingSharedBytes(in: items)
        items.append(contentsOf: downloadItems(
            from: measurer.correctingSharedBytes(in: downloadRows),
            entries: staleEntries
        ))

        if let note = measurer.externalLinkNote(
            id: "junk.note.external-links",
            groupID: JunkGroup.notes
        ) {
            items.append(note)
        }
        if let note = measurer.sharedCloneNote(
            id: "junk.note.shared-clones",
            groupID: JunkGroup.notes
        ) {
            items.append(note)
        }
        if let note = measurer.sharedBetweenRowsNote(
            id: "junk.note.shared-rows",
            groupID: JunkGroup.notes
        ) {
            items.append(note)
        }

        return ScanResult(
            items: items,
            unreadablePaths: measurer.unreadablePaths,
            unreadableFileCount: measurer.unreadableFileCount,
            failures: []
        )
    }

    // MARK: - Roots

    private func guardRoot(
        _ url: URL,
        groupID: String,
        items: inout [CleanupItem],
        measurer: inout LocationMeasurer
    ) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let code = DirectoryReadability.denialCode(of: url) else { return true }

        measurer.recordUnreadable(root: url, errnoValue: code)
        items.append(
            CleanupItem(
                id: "junk.permission.\(PathIdentity.slug(PathIdentity.canonical(url)))",
                groupID: groupID,
                title: L("junk.permission.title", displayPath(of: url)),
                path: url,
                dimension: .disk,
                logicalBytes: 0,
                reclaimableBytes: nil,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("junk.permission.reason")),
                reversibility: .none,
                warning: L("junk.permission.warning"),
                preconditions: []
            )
        )
        return false
    }

    // MARK: - Trash

    private func trashLocation(for bin: TrashBin) -> CleanupLocation {
        CleanupLocation(
            id: "junk.trash.\(PathIdentity.slug(PathIdentity.canonical(bin.url)))",
            groupID: JunkGroup.trash,
            title: bin.isHomeTrash
                ? L("junk.trash.home.title")
                : L("junk.trash.volume.title", bin.volumeName ?? bin.url.path),
            url: bin.url,
            sizing: .measured,
            evidence: .certain,
            risk: .off,
            method: .permanent,
            reversibility: .none,
            warning: L("junk.trash.warning"),
            // Empties the folder and keeps it: Finder needs `.Trash` to exist.
            removalPaths: bin.entries
        )
    }

    // MARK: - Device backups

    private func backupLocation(for backup: DeviceBackup) -> CleanupLocation {
        let title: String
        if let name = backup.deviceName {
            let detail = [
                backup.productName ?? backup.productVersion,
                backup.lastBackupDate.map(DateText.day),
            ].compactMap { $0 }.joined(separator: " · ")
            title = detail.isEmpty
                ? L("junk.backup.title.bare", name)
                : L("junk.backup.title", name, detail)
        } else {
            title = L("junk.backup.title.unknown", backup.url.lastPathComponent)
        }

        return CleanupLocation(
            id: "junk.backup.\(PathIdentity.slug(backup.url.lastPathComponent))",
            groupID: JunkGroup.deviceBackups,
            title: title,
            url: backup.url,
            sizing: .measured,
            evidence: backup.hasMetadata ? .certain : .strong,
            risk: .locked,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: Self.warning(forEncryption: backup.isEncrypted),
            preconditions: [
                Precondition(
                    statement: L("junk.backup.precondition"),
                    isSatisfied: backup.isFinished,
                    // Read again before removal: a phone plugged in since then may be backing up into this
                    // folder.
                    check: .fileUnchanged(
                        url: backup.statusURL,
                        modifiedAt: backup.statusModificationDate
                    )
                )
            ]
        )
    }

    private static func warning(forEncryption isEncrypted: Bool?) -> String {
        switch isEncrypted {
        case .some(true): return L("junk.backup.warning.encrypted")
        case .some(false): return L("junk.backup.warning")
        case .none: return L("junk.backup.warning.unknown_encryption")
        }
    }

    // MARK: - Device software

    private func firmwareLocation(for image: DeviceFirmware) -> CleanupLocation {
        let title: String
        if let device = image.device, let version = image.version {
            title = L("junk.firmware.title", device, version)
        } else {
            title = image.url.lastPathComponent
        }
        return CleanupLocation(
            id: "junk.firmware.\(PathIdentity.slug(PathIdentity.canonical(image.url)))",
            groupID: JunkGroup.firmware,
            title: title,
            url: image.url,
            sizing: .measured,
            evidence: .certain,
            risk: .off,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: L("junk.firmware.warning")
        )
    }

    // MARK: - Installers

    private func installerLocation(for url: URL, isAttached: Bool) -> CleanupLocation {
        CleanupLocation(
            id: "junk.installer.\(PathIdentity.slug(PathIdentity.canonical(url)))",
            groupID: JunkGroup.installers,
            title: url.lastPathComponent,
            url: url,
            sizing: .measured,
            evidence: .strong,
            risk: .off,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: L("junk.installer.warning"),
            preconditions: isAttached
                ? [Precondition(statement: L("junk.installer.precondition"), isSatisfied: false)]
                : []
        )
    }

    // MARK: - Downloads

    private func measuredDownloads(
        _ entries: [StaleDownload],
        reporting: @escaping @Sendable (ScanProgress) -> Void,
        measurer: inout LocationMeasurer
    ) -> [CleanupItem] {
        var rows: [CleanupItem] = []
        for entry in entries {
            reporting(ScanProgress(subject: entry.url.path, itemsFound: rows.count))
            guard let item = measurer.item(for: downloadLocation(for: entry)) else { continue }
            rows.append(item)
        }
        return rows
    }

    private func downloadItems(from rows: [CleanupItem], entries: [StaleDownload]) -> [CleanupItem] {
        guard !entries.isEmpty else { return [] }

        let ranked = rows.sorted { ($0.reclaimableBytes ?? 0) > ($1.reclaimableBytes ?? 0) }
        var items = Array(ranked.prefix(DownloadsInventory.maximumRows))
        let remainder = ranked.dropFirst(DownloadsInventory.maximumRows)
        if !remainder.isEmpty {
            items.append(remainderItem(for: Array(remainder)))
        }
        items.append(
            criterionItem(usedModificationDate: entries.contains(where: \.usedModificationDate))
        )
        return items
    }

    private func skippedDownloadsItem() -> CleanupItem {
        CleanupItem(
            id: "junk.downloads.off",
            groupID: JunkGroup.downloads,
            title: L("junk.downloads.off.title"),
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("junk.downloads.off.reason")),
            reversibility: .none,
            warning: L(
                "junk.downloads.off.warning",
                DurationText.days(DownloadsInventory.staleAge)
            ),
            preconditions: []
        )
    }

    private func downloadLocation(for entry: StaleDownload) -> CleanupLocation {
        CleanupLocation(
            // Slugged from the canonical path: two entries can share a file name.
            id: "junk.downloads.\(PathIdentity.slug(PathIdentity.canonical(entry.url)))",
            groupID: JunkGroup.downloads,
            title: entry.url.lastPathComponent,
            url: entry.url,
            sizing: .measured,
            evidence: .weak,
            risk: .off,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: L(
                "junk.downloads.warning",
                DurationText.days(Double(entry.ageDays) * 24 * 60 * 60)
            )
        )
    }

    private func remainderItem(for rows: [CleanupItem]) -> CleanupItem {
        let bytes = rows.compactMap(\.reclaimableBytes).reduce(0, +)
        return CleanupItem(
            id: "junk.downloads.remainder",
            groupID: JunkGroup.downloads,
            title: L("junk.downloads.remainder.title", rows.count),
            path: downloads.downloadsDirectory,
            dimension: .disk,
            logicalBytes: rows.map(\.logicalBytes).reduce(0, +),
            reclaimableBytes: nil,
            evidence: .weak,
            risk: .info,
            method: .notRemovable(reason: L("junk.downloads.remainder.reason")),
            reversibility: .none,
            warning: L(
                "junk.downloads.remainder.warning",
                ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file),
                DownloadsInventory.maximumRows
            ),
            preconditions: []
        )
    }

    private func criterionItem(usedModificationDate: Bool) -> CleanupItem {
        let window = DurationText.days(DownloadsInventory.staleAge)
        return CleanupItem(
            id: "junk.downloads.criterion",
            groupID: JunkGroup.downloads,
            title: usedModificationDate
                ? L("junk.downloads.criterion.modified.title", window)
                : L("junk.downloads.criterion.added.title", window),
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("junk.downloads.criterion.reason")),
            reversibility: .none,
            warning: usedModificationDate ? L("junk.downloads.criterion.modified.warning") : nil,
            preconditions: []
        )
    }

    // MARK: - Helpers

    private func displayPath(of url: URL) -> String {
        HomeRelativePath.display(of: url, in: home)
    }
}
