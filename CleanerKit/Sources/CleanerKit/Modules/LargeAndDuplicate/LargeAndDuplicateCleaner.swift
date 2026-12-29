import Foundation

public struct LargeAndDuplicateCleaner: Cleaner {
    public let id = "large-and-duplicate"
    public var title: String { L("large.module.title") }
    public let dimension = ResourceDimension.disk

    public var plannedGroupIDs: [String] {
        [LargeFileGroup.duplicates, LargeFileGroup.largest, LargeFileGroup.old]
    }

    public let thresholds: LargeFileThresholds
    public let removal: RemovalPreference
    public let scansPersonalFolders: Bool

    private let home: URL
    private let catalogue: LargeFileCatalogue
    private let now: @Sendable () -> Date

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        thresholds: LargeFileThresholds = .default,
        removal: RemovalPreference = .trash,
        scansPersonalFolders: Bool = false,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.home = homeDirectory
        self.thresholds = thresholds
        self.removal = removal
        self.scansPersonalFolders = scansPersonalFolders
        self.now = now
        self.catalogue = LargeFileCatalogue(
            homeDirectory: homeDirectory,
            scansPersonalFolders: scansPersonalFolders
        )
    }

    public var measuresAfterScan: Bool { true }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        let policyHeld = DatalessIOPolicy.apply()

        var measurer = LocationMeasurer()
        var items: [CleanupItem] = []

        let readable = readableRoots(items: &items, measurer: &measurer)
        let inventory = FileInventory(
            roots: readable,
            excluded: catalogue.excludedDirectories(),
            thresholds: thresholds
        ).scan { subject, found in
            reporting(ScanProgress(subject: subject, itemsFound: found))
        }

        let duplicates = DuplicateFinder().sets(in: inventory.candidates) { subject, found in
            reporting(ScanProgress(subject: subject, itemsFound: found))
        }

        var rows: [CleanupItem] = []
        var spokenFor: Set<String> = []
        let worthOffering = duplicates.sets.filter { $0.indicativeBytes > 0 }
        rows.append(contentsOf: duplicateRows(worthOffering, spokenFor: &spokenFor, measurer: &measurer))

        let sharing = sharingTheirSpace(duplicates.sets, inventory.candidates).subtracting(spokenFor)
        spokenFor.formUnion(sharing)

        let ranked = Self.largestFirst(
            inventory.candidates.filter { !spokenFor.contains(PathIdentity.canonical($0.url)) }
        )
        for file in ranked.prefix(thresholds.maximumRows) {
            spokenFor.insert(PathIdentity.canonical(file.url))
            guard let item = measurer.item(
                for: fileLocation(
                    for: file,
                    groupID: LargeFileGroup.largest,
                    idPrefix: "large.largest",
                    warning: L("large.largest.warning")
                )
            ) else { continue }
            rows.append(item)
        }

        let (oldRows, criterion) = oldFileRows(
            Array(ranked.dropFirst(thresholds.maximumRows)),
            spokenFor: &spokenFor,
            measurer: &measurer
        )
        rows.append(contentsOf: oldRows)

        items.append(contentsOf: measurer.correctingSharedBytes(in: rows))

        items.append(contentsOf: sparseRows(inventory.sparse))
        items.append(contentsOf: packageRows(inventory.packages, inventory: inventory))
        items.append(contentsOf: notes(
            inventory: inventory,
            duplicates: duplicates,
            unlisted: inventory.candidates.filter { !spokenFor.contains(PathIdentity.canonical($0.url)) },
            sharingCount: sharing.count,
            criterion: criterion,
            policyHeld: policyHeld,
            hasRemovableRow: rows.contains { $0.risk.isSelectable }
        ))

        for note in [
            measurer.externalLinkNote(id: "large.note.external-links", groupID: LargeFileGroup.notes),
            measurer.sharedCloneNote(id: "large.note.shared-clones", groupID: LargeFileGroup.notes),
            measurer.sharedBetweenRowsNote(id: "large.note.shared-rows", groupID: LargeFileGroup.notes),
        ] {
            if let note { items.append(note) }
        }

        return ScanResult(
            items: items,
            unreadablePaths: measurer.unreadablePaths + inventory.unreadable,
            unreadableFileCount: measurer.unreadableFileCount + inventory.unreadableCount,
            failures: []
        )
    }

    static func largestFirst(_ files: [ScannedFile]) -> [ScannedFile] {
        files.sorted { left, right in
            left.ownBytes == right.ownBytes
                ? left.url.path < right.url.path
                : left.ownBytes > right.ownBytes
        }
    }

    private func sharingTheirSpace(_ sets: [DuplicateSet], _ files: [ScannedFile]) -> Set<String> {
        let copies = sets.filter { $0.indicativeBytes == 0 }.flatMap(\.members).map(\.file)
        let rest = files.filter { $0.ownBytes < min($0.allocatedBytes, thresholds.minimumBytes) }
        return Set((copies + rest).map { PathIdentity.canonical($0.url) })
    }

    // MARK: - Roots

    private func readableRoots(
        items: inout [CleanupItem],
        measurer: inout LocationMeasurer
    ) -> [FileRoot] {
        var readable: [FileRoot] = []
        for root in catalogue.roots() {
            guard FileManager.default.fileExists(atPath: root.url.path) else { continue }
            guard let code = DirectoryReadability.denialCode(of: root.url) else {
                readable.append(root)
                continue
            }
            measurer.recordUnreadable(root: root.url, errnoValue: code)
            items.append(
                CleanupItem(
                    id: "large.permission.\(PathIdentity.slug(PathIdentity.canonical(root.url)))",
                    groupID: LargeFileGroup.notes,
                    title: L("large.permission.title", displayPath(of: root.url)),
                    path: root.url,
                    dimension: .disk,
                    logicalBytes: 0,
                    reclaimableBytes: nil,
                    evidence: .certain,
                    risk: .info,
                    method: .notRemovable(reason: L("large.permission.reason")),
                    reversibility: .none,
                    warning: L("large.permission.warning"),
                    preconditions: []
                )
            )
        }
        return readable
    }

    // MARK: - Copies

    private func duplicateRows(
        _ sets: [DuplicateSet],
        spokenFor: inout Set<String>,
        measurer: inout LocationMeasurer
    ) -> [CleanupItem] {
        var rows: [CleanupItem] = []
        for set in sets.prefix(thresholds.maximumRows) {
            for member in set.members { spokenFor.insert(PathIdentity.canonical(member.file.url)) }
            guard let item = measurer.item(for: duplicateLocation(for: set)) else { continue }
            rows.append(item)
        }

        let rest = sets.dropFirst(thresholds.maximumRows)
        guard !rest.isEmpty else { return rows }
        for set in rest {
            for member in set.members { spokenFor.insert(PathIdentity.canonical(member.file.url)) }
        }
        let bytes = rest.reduce(Int64(0)) { $0 + $1.indicativeBytes }
        rows.append(
            remainder(
                id: "large.duplicates.remainder",
                groupID: LargeFileGroup.duplicates,
                title: L("large.remainder.duplicates.title", rest.count),
                bytes: bytes
            )
        )
        return rows
    }

    private func duplicateLocation(for set: DuplicateSet) -> CleanupLocation {
        let kept = set.members[0]
        let isFamily = set.cloneFamily != nil
        let removed = isFamily ? set.members : Array(set.members.dropFirst())
        let store = set.contentAddressedStore

        return CleanupLocation(
            id: "large.duplicate.\(PathIdentity.slug(PathIdentity.canonical(kept.file.url)))",
            groupID: LargeFileGroup.duplicates,
            title: isFamily
                ? L("large.clone.title", kept.file.url.lastPathComponent, set.members.count)
                : L("large.duplicate.title", kept.file.url.lastPathComponent, set.members.count),
            url: kept.file.url,
            sizing: .measured,
            evidence: .certain,
            risk: store == nil ? .off : .locked,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: duplicateWarning(for: set, store: store),
            preconditions: set.members.map { member in
                Precondition(
                    statement: L("large.file.precondition", displayPath(of: member.file.url)),
                    isSatisfied: true,
                    check: .contentUnchanged(
                        url: member.file.url,
                        modifiedAt: member.modifiedAt,
                        allocatedBytes: member.file.allocatedBytes
                    )
                )
            },
            removalPaths: removed.map(\.file.url)
        )
    }

    private func duplicateWarning(
        for set: DuplicateSet,
        store: ContentAddressedStore?
    ) -> String {
        var sentences: [String] = []
        if set.cloneFamily != nil {
            sentences.append(
                L("large.clone.warning", bytes(set.members[0].file.allocatedBytes))
            )
        } else {
            sentences.append(
                L("large.duplicate.warning", displayPath(of: set.members[0].file.url))
            )
        }
        if let store { sentences.append(L("large.duplicate.store.warning", store.label)) }
        if set.hasDifferingAttributes { sentences.append(L("large.duplicate.attributes.warning")) }
        if set.hasResourceFork { sentences.append(L("large.duplicate.resource_fork.warning")) }
        sentences.append(L("large.duplicate.members", memberList(of: set)))
        return sentences.joined(separator: " ")
    }

    private func memberList(of set: DuplicateSet) -> String {
        let shown = set.members.prefix(Self.listedMembers).map { displayPath(of: $0.file.url) }
        let hidden = set.members.count - shown.count
        let joined = shown.joined(separator: " · ")
        return hidden > 0 ? joined + " " + L("large.duplicate.members.more", hidden) : joined
    }

    private static let listedMembers = 6

    // MARK: - Large and old files

    private func oldFileRows(
        _ files: [ScannedFile],
        spokenFor: inout Set<String>,
        measurer: inout LocationMeasurer
    ) -> (rows: [CleanupItem], criterion: AgeCriterion) {
        let cutoff = now().addingTimeInterval(-thresholds.ageWindow)
        var aged: [(file: ScannedFile, age: FileAge)] = []
        var usedModificationDate = false
        for file in files where !catalogue.belongsToAProgram(file.url) {
            guard let age = FileAgeReader.age(of: file.url), age.date < cutoff else { continue }
            usedModificationDate = usedModificationDate || age.usedModificationDate
            aged.append((file, age))
        }
        let ranked = Self.largestFirst(aged.map(\.file))
        let byPath = Dictionary(aged.map { ($0.file.url.path, $0.age) }, uniquingKeysWith: { first, _ in first })

        var rows: [CleanupItem] = []
        for file in ranked.prefix(thresholds.maximumRows) {
            guard let age = byPath[file.url.path] else { continue }
            spokenFor.insert(PathIdentity.canonical(file.url))
            guard let item = measurer.item(
                for: fileLocation(
                    for: file,
                    groupID: LargeFileGroup.old,
                    idPrefix: "large.old",
                    warning: L("large.old.warning", DurationText.days(now().timeIntervalSince(age.date)))
                )
            ) else { continue }
            rows.append(item)
        }
        return (rows, AgeCriterion(usedModificationDate: usedModificationDate))
    }

    struct AgeCriterion {
        let usedModificationDate: Bool
    }

    private func fileLocation(
        for file: ScannedFile,
        groupID: String,
        idPrefix: String,
        warning: String
    ) -> CleanupLocation {
        let store = ContentAddressedStore.owning(file.url)
        return CleanupLocation(
            id: "\(idPrefix).\(PathIdentity.slug(PathIdentity.canonical(file.url)))",
            groupID: groupID,
            title: file.url.lastPathComponent,
            url: file.url,
            sizing: .measured,
            evidence: .certain,
            risk: store == nil ? .off : .locked,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: [
                warning,
                store.map { L("large.duplicate.store.warning", $0.label) },
                L("large.file.location", displayPath(of: file.url)),
            ].compactMap { $0 }.joined(separator: " "),
            preconditions: [
                Precondition(
                    statement: L("large.file.precondition", displayPath(of: file.url)),
                    isSatisfied: true,
                    check: .contentUnchanged(
                        url: file.url,
                        modifiedAt: FileDates.modificationDate(of: file.url),
                        allocatedBytes: file.allocatedBytes
                    )
                )
            ]
        )
    }

    // MARK: - Rows that are not offers

    private func sparseRows(_ files: [ScannedFile]) -> [CleanupItem] {
        var rows: [CleanupItem] = Self.largestFirst(files).prefix(thresholds.maximumRows).map { file in
            CleanupItem(
                id: "large.sparse.\(PathIdentity.slug(PathIdentity.canonical(file.url)))",
                groupID: LargeFileGroup.virtualDisks,
                title: file.url.lastPathComponent,
                path: file.url,
                dimension: .disk,
                logicalBytes: file.logicalBytes,
                reclaimableBytes: nil,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("large.sparse.reason")),
                reversibility: .none,
                warning: L(
                    "large.sparse.warning",
                    bytes(file.logicalBytes),
                    bytes(file.allocatedBytes),
                    displayPath(of: file.url)
                ),
                preconditions: []
            )
        }
        guard !rows.isEmpty else { return [] }
        rows.append(
            note(
                id: "large.note.sparse",
                title: L("large.note.sparse.title", files.count),
                warning: L(
                    "large.note.sparse.warning",
                    bytes(files.reduce(0) { $0 + $1.logicalBytes }),
                    bytes(files.reduce(0) { $0 + $1.allocatedBytes })
                )
            )
        )
        return rows
    }

    private func packageRows(
        _ packages: [ScannedPackage],
        inventory: FileInventoryResult
    ) -> [CleanupItem] {
        guard !packages.isEmpty else { return [] }
        let ranked = packages
            .filter { $0.allocatedBytes >= thresholds.minimumBytes }
            .sorted { left, right in
                left.allocatedBytes == right.allocatedBytes
                    ? left.url.path < right.url.path
                    : left.allocatedBytes > right.allocatedBytes
            }

        var rows: [CleanupItem] = ranked.prefix(thresholds.maximumRows).map { package in
            CleanupItem(
                id: "large.package.\(PathIdentity.slug(PathIdentity.canonical(package.url)))",
                groupID: LargeFileGroup.packages,
                title: package.url.lastPathComponent,
                path: package.url,
                dimension: .disk,
                logicalBytes: package.logicalBytes,
                reclaimableBytes: nil,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("large.package.reason")),
                reversibility: .none,
                warning: L(
                    "large.package.warning",
                    package.fileCount,
                    bytes(package.allocatedBytes),
                    displayPath(of: package.url)
                ),
                preconditions: []
            )
        }
        rows.append(
            note(
                id: "large.note.packages",
                title: L("large.note.packages.title", packages.count),
                warning: L(
                    "large.note.packages.warning",
                    inventory.filesInPackages,
                    bytes(inventory.bytesInPackages)
                )
            )
        )
        return rows
    }

    private func notes(
        inventory: FileInventoryResult,
        duplicates: DuplicateFinderResult,
        unlisted: [ScannedFile],
        sharingCount: Int,
        criterion: AgeCriterion,
        policyHeld: Bool,
        hasRemovableRow: Bool
    ) -> [CleanupItem] {
        var notes: [CleanupItem] = [
            note(
                id: "large.note.scope",
                title: L("large.note.scope.title", inventory.filesRead),
                warning: L(
                    "large.note.scope.warning",
                    bytes(thresholds.minimumBytes),
                    DurationText.days(thresholds.ageWindow)
                )
            )
        ]

        if !unlisted.isEmpty {
            notes.append(
                note(
                    id: "large.note.unlisted",
                    title: L("large.note.unlisted.title", unlisted.count),
                    warning: L(
                        "large.note.unlisted.warning",
                        bytes(unlisted.reduce(0) { $0 + $1.ownBytes }),
                        thresholds.maximumRows
                    )
                )
            )
        }
        if sharingCount > 0 {
            notes.append(
                note(
                    id: "large.note.shared",
                    title: L("large.note.shared.title", sharingCount),
                    warning: L("large.note.shared.warning")
                )
            )
        }

        let unscanned = catalogue.unscannedPersonalFolders()
        if !unscanned.isEmpty {
            notes.append(
                note(
                    id: "large.note.personal",
                    title: L("large.note.personal.title"),
                    warning: L(
                        "large.note.personal.warning",
                        unscanned.map { displayPath(of: $0) }.joined(separator: " · ")
                    )
                )
            )
        }
        if criterion.usedModificationDate {
            notes.append(
                note(
                    id: "large.note.criterion",
                    title: L("large.note.criterion.title"),
                    warning: L("large.note.criterion.warning")
                )
            )
        }
        if inventory.symbolicLinks > 0 {
            notes.append(
                note(
                    id: "large.note.symlinks",
                    title: L("large.note.symlinks.title", inventory.symbolicLinks),
                    warning: L("large.note.symlinks.warning")
                )
            )
        }
        if inventory.datalessFiles > 0 {
            notes.append(
                note(
                    id: "large.note.dataless",
                    title: L("large.note.dataless.title", inventory.datalessFiles),
                    warning: L("large.note.dataless.warning")
                )
            )
        }
        if inventory.hardLinkedNames > 0 {
            notes.append(
                note(
                    id: "large.note.hardlinks",
                    title: L("large.note.hardlinks.title", inventory.hardLinkedNames),
                    warning: L("large.note.hardlinks.warning")
                )
            )
        }
        if !duplicates.unreadable.isEmpty {
            notes.append(
                note(
                    id: "large.note.unread",
                    title: L("large.note.unread.title", duplicates.unreadable.count),
                    warning: L("large.note.unread.warning")
                )
            )
        }
        if !policyHeld {
            notes.append(
                note(
                    id: "large.note.policy",
                    title: L("large.note.policy.title"),
                    warning: L("large.note.policy.warning")
                )
            )
        }
        if !hasRemovableRow {
            notes.append(
                note(
                    id: "large.note.nothing",
                    title: L("large.note.nothing.title"),
                    warning: L("large.note.nothing.warning", bytes(thresholds.minimumBytes))
                )
            )
        }
        return notes
    }

    // MARK: - Shapes

    private func note(id: String, title: String, warning: String) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: LargeFileGroup.notes,
            title: title,
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("large.note.reason")),
            reversibility: .full,
            warning: warning,
            preconditions: []
        )
    }

    private func remainder(id: String, groupID: String, title: String, bytes: Int64) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: groupID,
            title: title,
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("large.remainder.reason")),
            reversibility: .none,
            warning: L("large.remainder.warning", self.bytes(bytes), thresholds.maximumRows),
            preconditions: []
        )
    }

    private func displayPath(of url: URL) -> String {
        HomeRelativePath.display(of: url, in: home)
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
