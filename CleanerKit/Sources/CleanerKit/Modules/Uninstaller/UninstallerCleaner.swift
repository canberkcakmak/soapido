import Foundation

public struct UninstallerCleaner: Cleaner {
    public let id = "uninstaller"
    public var title: String { L("uninstall.module.title") }
    public let dimension = ResourceDimension.disk
    public let joinsDimensionCleanup = false

    public let targets: [URL]
    public let removal: RemovalPreference

    private let home: URL
    private let systemRoot: URL
    private let catalogue: UninstallerCatalogue
    private let residueInventory: ResidueInventory
    private let leftoverInventory: LeftoverInventory
    private let keychain: KeychainInventory
    private let applicationDirectories: [URL]
    private let readsSignatures: Bool
    private let rememberedIdentifiers: [String: [String]]
    private let otherCopies: [URL]

    public init(
        targets: [URL] = [],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/"),
        removal: RemovalPreference = .trash,
        applicationDirectories: [URL]? = nil,
        keychain: KeychainInventory = KeychainInventory(),
        readsSignatures: Bool = true,
        rememberedIdentifiers: [String: [String]] = [:],
        otherCopies: [URL] = []
    ) {
        self.targets = targets
        self.home = homeDirectory
        self.systemRoot = systemRoot
        self.removal = removal
        self.catalogue = UninstallerCatalogue(homeDirectory: homeDirectory)
        self.residueInventory = ResidueInventory(
            homeDirectory: homeDirectory,
            claimedByOtherModules: AIResidueCatalogue.claimedPaths(homeDirectory: homeDirectory)
        )
        self.leftoverInventory = LeftoverInventory(homeDirectory: homeDirectory)
        self.keychain = keychain
        self.applicationDirectories = applicationDirectories
            ?? SecurityCatalogue.applicationDirectories(
                homeDirectory: homeDirectory,
                systemRoot: systemRoot
            )
        self.readsSignatures = readsSignatures
        self.rememberedIdentifiers = rememberedIdentifiers
        self.otherCopies = otherCopies
    }

    public var plannedGroupIDs: [String] {
        targets.isEmpty
            ? [UninstallGroup.leftovers]
            : [UninstallGroup.application, UninstallGroup.leftovers]
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var measurer = LocationMeasurer()
        var items: [CleanupItem] = []
        var notes: [CleanupItem] = []

        let installed = InstalledApplications.scan(
            directories: applicationDirectories,
            readsSignatures: readsSignatures
        ) { url in
            reporting(ScanProgress(subject: url.path, itemsFound: items.count))
        }
        .including(otherCopies.map { ApplicationBundleReader.read($0, readsSignature: readsSignatures) })

        var chosen: [ApplicationBundle] = []
        for target in targets {
            let application = Self.withRememberedIdentity(
                installed.application(at: target)
                    ?? ApplicationBundleReader.read(target, readsSignature: readsSignatures),
                remembered: rememberedIdentifiers[PathIdentity.location(target)] ?? []
            )
            chosen.append(application)
            let emitted = Set(items.map(\.id))
            items.append(contentsOf: targetItems(
                for: application,
                among: installed,
                found: items.count,
                measurer: &measurer,
                reporting: reporting
            )
            .filter { !emitted.contains($0.id) }
            .map { $0.withOwner(target) })
        }
        if targets.isEmpty { notes.append(noTargetNote()) }

        let leftovers = leftoverInventory.leftovers(
            notClaimedBy: installed.including(chosen)
        ) { url in
            reporting(ScanProgress(subject: url.path, itemsFound: items.count))
        }
        for leftover in leftovers {
            guard let item = measurer.item(for: leftoverLocation(leftover)) else { continue }
            items.append(item)
        }
        if !installed.isComplete {
            notes.append(incompleteIndexNote(installed))
        } else if leftovers.isEmpty {
            notes.append(nothingSweptNote())
        }

        items = measurer.correctingSharedBytes(in: items)

        notes.append(cachesNote())
        notes.append(preferencesNote())
        notes.append(bundleContentsNote())
        for note in [
            measurer.externalLinkNote(
                id: "uninstall.note.external-links",
                groupID: UninstallGroup.notes
            ),
            measurer.sharedCloneNote(
                id: "uninstall.note.shared-clones",
                groupID: UninstallGroup.notes
            ),
            measurer.sharedBetweenRowsNote(
                id: "uninstall.note.shared-rows",
                groupID: UninstallGroup.notes
            ),
        ] {
            if let note { notes.append(note) }
        }
        items.append(contentsOf: notes)

        return ScanResult(
            items: items,
            unreadablePaths: measurer.unreadablePaths,
            unreadableFileCount: measurer.unreadableFileCount,
            failures: []
        )
    }

    // MARK: - One chosen application

    private func targetItems(
        for application: ApplicationBundle,
        among installed: InstalledApplications,
        found: Int,
        measurer: inout LocationMeasurer,
        reporting: @escaping @Sendable (ScanProgress) -> Void
    ) -> [CleanupItem] {
        var items: [CleanupItem] = []
        reporting(ScanProgress(subject: application.url.path, itemsFound: found))

        let bundle = measurer.item(for: bundleLocation(application))
        if let bundle {
            items.append(bundle)
        } else {
            items.append(missingBundleItem(application))
        }

        let residue = residueInventory.residue(of: application, among: installed)
        for finding in residue.findings.sorted(by: { $0.url.path < $1.url.path }) {
            reporting(ScanProgress(subject: finding.url.path, itemsFound: found + items.count))
            guard let item = measurer.item(for: residueLocation(finding, of: application)) else {
                continue
            }
            items.append(item)
        }

        if !residue.claimedElsewhere.isEmpty {
            items.append(claimedElsewhereItem(residue.claimedElsewhere, of: application))
        }
        for url in residue.gated { items.append(gatedItem(url)) }
        for shared in residue.sharedIdentifiers { items.append(sharedIdentifierItem(shared)) }
        for folder in residue.sharedFolders { items.append(sharedFolderItem(folder)) }
        for use in residue.groupContainers { items.append(groupContainerItem(use)) }
        for url in residue.containers { items.append(containerItem(url)) }

        items.append(contentsOf: systemItems(for: application))
        items.append(contentsOf: startupItems(for: application))
        items.append(contentsOf: keychainItems(for: application))
        items.append(privacyPermissionItem(for: application, bundleIsThere: bundle != nil))
        return items
    }

    private static let bundleRowPrefix = "uninstall.bundle."
    private static let goneBundleRowPrefix = "uninstall.bundle.gone."

    public static func isBundleRow(_ item: CleanupItem) -> Bool {
        item.id.hasPrefix(bundleRowPrefix) && !item.id.hasPrefix(goneBundleRowPrefix)
    }

    private func bundleLocation(_ application: ApplicationBundle) -> CleanupLocation {
        CleanupLocation(
            id: Self.bundleRowPrefix + PathIdentity.slug(PathIdentity.canonical(application.url)),
            groupID: UninstallGroup.application,
            title: L("uninstall.bundle.title", application.name),
            url: application.url,
            sizing: .measured,
            evidence: .certain,
            risk: .on,
            method: .finderTrash,
            reversibility: .trash,
            warning: L("uninstall.bundle.warning") + " " + L("uninstall.bundle.warning.finder"),
            preconditions: [
                Precondition(
                    statement: L("uninstall.bundle.precondition", application.name),
                    isSatisfied: !RunningPrograms.isRunning(under: application.url),
                    check: .nothingRunningUnder(url: application.url)
                ),
            ]
        )
    }

    private func missingBundleItem(_ application: ApplicationBundle) -> CleanupItem {
        note(
            id: Self.goneBundleRowPrefix + PathIdentity.slug(PathIdentity.canonical(application.url)),
            groupID: UninstallGroup.application,
            title: L("uninstall.bundle.gone.title", application.name),
            warning: application.bundleID == nil
                ? L("uninstall.bundle.gone.warning.unknown")
                : L("uninstall.bundle.gone.warning"),
            reason: L("uninstall.bundle.gone.reason")
        )
    }

    static func withRememberedIdentity(
        _ application: ApplicationBundle,
        remembered: [String]
    ) -> ApplicationBundle {
        guard application.bundleID == nil, let first = remembered.first else { return application }
        return ApplicationBundle(
            url: application.url,
            name: application.name,
            bundleID: first,
            nestedIDs: Array(remembered.dropFirst()),
            appGroups: application.appGroups,
            teamIdentifier: application.teamIdentifier
        )
    }

    private func residueLocation(
        _ finding: ResidueFinding,
        of application: ApplicationBundle
    ) -> CleanupLocation {
        let evidence = finding.evidence
        return CleanupLocation(
            id: "uninstall.residue.\(PathIdentity.slug(PathIdentity.canonical(finding.url)))",
            groupID: UninstallGroup.application,
            title: displayPath(of: finding.url),
            url: finding.url,
            sizing: .measured,
            evidence: evidence,
            risk: Self.residueRisk(finding),
            method: removal.method,
            reversibility: removal.reversibility,
            warning: Self.residueWarning(finding, application: application)
        )
    }

    static func residueRisk(_ finding: ResidueFinding) -> RiskTier {
        switch finding.match {
        case .identifier, .partition: return .on
        case .productInsideMakerFolder, .productName: return .off
        case .dotDirectory: return .locked
        }
    }

    static func residueWarning(
        _ finding: ResidueFinding,
        application: ApplicationBundle
    ) -> String {
        var sentences: [String] = []
        switch finding.kind {
        case .data: sentences.append(L("uninstall.residue.data"))
        case .cache: sentences.append(L("uninstall.residue.cache"))
        case .preferences: sentences.append(L("uninstall.residue.preferences"))
        case .savedState: sentences.append(L("uninstall.residue.saved_state"))
        }
        switch finding.match {
        case .identifier:
            break
        case .partition(_, let parent):
            sentences.append(L("uninstall.residue.match.partition", parent))
        case .productInsideMakerFolder(_, let maker):
            sentences.append(L("uninstall.residue.match.maker_folder", maker))
        case .productName, .dotDirectory:
            sentences.append(L("uninstall.residue.match.name_only", application.name))
        }
        return sentences.joined(separator: " ")
    }

    // MARK: - Folders this module will not touch

    private func sharedFolderItem(_ folder: SharedFolder) -> CleanupItem {
        note(
            id: "uninstall.shared.\(PathIdentity.slug(PathIdentity.canonical(folder.url)))",
            groupID: UninstallGroup.shared,
            title: displayPath(of: folder.url),
            warning: L(
                "uninstall.shared.warning",
                Self.list(folder.otherEntries)
            ),
            reason: L("uninstall.shared.reason")
        )
    }

    private func sharedIdentifierItem(_ shared: SharedIdentifier) -> CleanupItem {
        note(
            id: "uninstall.shared-identifier.\(PathIdentity.slug(PathIdentity.canonical(shared.url)))",
            groupID: UninstallGroup.shared,
            title: displayPath(of: shared.url),
            warning: L(
                "uninstall.shared_identifier.warning",
                Self.list(shared.otherApplications.map { displayPath(of: $0) })
            ),
            reason: L("uninstall.shared_identifier.reason")
        )
    }

    private func gatedItem(_ url: URL) -> CleanupItem {
        note(
            id: "uninstall.gated.\(PathIdentity.slug(PathIdentity.canonical(url)))",
            groupID: UninstallGroup.shared,
            title: L("cache.child.media.title", displayPath(of: url)),
            warning: L("cache.child.media.warning"),
            reason: L("cache.child.media.reason")
        )
    }

    private func groupContainerItem(_ use: GroupContainerUse) -> CleanupItem {
        note(
            id: "uninstall.group.\(PathIdentity.slug(use.group))",
            groupID: UninstallGroup.shared,
            title: displayPath(of: use.url),
            warning: use.otherApplications.isEmpty
                ? L("uninstall.group_container.warning")
                : L(
                    "uninstall.group_container.warning.shared",
                    Self.list(use.otherApplications)
                ),
            reason: L("uninstall.group_container.reason")
        )
    }

    private func containerItem(_ url: URL) -> CleanupItem {
        note(
            id: "uninstall.container.\(PathIdentity.slug(PathIdentity.canonical(url)))",
            groupID: UninstallGroup.shared,
            title: displayPath(of: url),
            warning: L("uninstall.container.warning"),
            reason: L("uninstall.container.reason")
        )
    }

    // MARK: - What the application put into the system

    private func systemItems(for application: ApplicationBundle) -> [CleanupItem] {
        var items: [CleanupItem] = []

        let records = SystemExtensionDatabase.read(
            at: SystemExtensionDatabase.url(systemRoot: systemRoot)
        )
        for record in SystemComponentMatch.extensions(records, of: application) {
            items.append(systemExtensionItem(record))
        }

        let plugIns = AudioPlugInInventory.plugIns(
            in: AudioPlugInInventory.directory(systemRoot: systemRoot),
            readsSignatures: readsSignatures
        )
        for plugIn in SystemComponentMatch.plugIns(plugIns, of: application) {
            items.append(audioPlugInItem(plugIn))
        }
        return items
    }

    private func systemExtensionItem(_ record: SystemExtensionRecord) -> CleanupItem {
        let staged = record.stagedDirectory.map(displayPath(of:))
        return note(
            id: "uninstall.extension.\(PathIdentity.slug(record.identifier))",
            groupID: UninstallGroup.system,
            title: L("uninstall.extension.title", record.identifier),
            warning: [
                record.isNetworkExtension
                    ? L("uninstall.extension.warning.network")
                    : L("uninstall.extension.warning.driver"),
                staged.map { L("uninstall.extension.warning.staged", $0) },
            ].compactMap { $0 }.joined(separator: " "),
            reason: L("uninstall.extension.reason")
        )
    }

    private func audioPlugInItem(_ plugIn: AudioPlugIn) -> CleanupItem {
        note(
            id: "uninstall.plugin.\(PathIdentity.slug(PathIdentity.canonical(plugIn.url)))",
            groupID: UninstallGroup.system,
            title: displayPath(of: plugIn.url),
            warning: L("uninstall.plugin.warning"),
            reason: L("uninstall.plugin.reason")
        )
    }

    private func startupItems(for application: ApplicationBundle) -> [CleanupItem] {
        var items: [CleanupItem] = []
        for directory in catalogue.launchdDirectories(systemRoot: systemRoot) {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: directory.url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where entry.pathExtension == "plist" {
                guard case .success(let job) = LaunchdJob.read(at: entry, domain: directory.domain),
                      Self.job(job, belongsTo: application)
                else { continue }
                items.append(
                    note(
                        id: "uninstall.startup.\(PathIdentity.slug(PathIdentity.canonical(entry)))",
                        groupID: UninstallGroup.system,
                        title: displayPath(of: entry),
                        warning: L("uninstall.startup.warning", job.label ?? entry.lastPathComponent),
                        reason: L("uninstall.startup.reason")
                    )
                )
            }
        }
        items.append(contentsOf: privilegedHelpers(for: application))
        return items
    }

    private func privilegedHelpers(for application: ApplicationBundle) -> [CleanupItem] {
        let directory = catalogue.privilegedHelperTools(systemRoot: systemRoot)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries
            .filter { application.claims(identifier: $0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                note(
                    id: "uninstall.helper.\(PathIdentity.slug(PathIdentity.canonical(url)))",
                    groupID: UninstallGroup.system,
                    title: displayPath(of: url),
                    warning: L("uninstall.helper.warning"),
                    reason: L("uninstall.helper.reason")
                )
            }
    }

    static func job(_ job: LaunchdJob, belongsTo application: ApplicationBundle) -> Bool {
        if let label = job.label, application.claims(identifier: label) { return true }
        let bundle = PathIdentity.canonical(application.url) + "/"
        return job.command.contains { PathIdentity.canonical(URL(fileURLWithPath: $0)).hasPrefix(bundle) }
    }

    private func keychainItems(for application: ApplicationBundle) -> [CleanupItem] {
        let entries = keychain.entries(naming: application)
        guard !entries.isEmpty else { return [] }
        return [
            note(
                id: "uninstall.keychain.\(PathIdentity.slug(application.bundleID ?? application.name))",
                groupID: UninstallGroup.system,
                title: L("uninstall.keychain.title"),
                warning: L(
                    "uninstall.keychain.warning",
                    Self.list(entries.map(\.subject))
                ),
                reason: L("uninstall.keychain.reason")
            )
        ]
    }

    /// Always with the bundle identifier: `tccutil reset All` alone resets every application.
    private func privacyPermissionItem(for application: ApplicationBundle, bundleIsThere: Bool) -> CleanupItem {
        guard bundleIsThere else {
            return note(
                id: "uninstall.tcc.gone.\(PathIdentity.slug(application.name))",
                groupID: UninstallGroup.system,
                title: L("uninstall.tcc.title"),
                warning: L("uninstall.tcc.warning.gone"),
                reason: L("uninstall.tcc.reason.gone")
            )
        }
        guard let identifier = application.bundleID else {
            return note(
                id: "uninstall.tcc.unknown.\(PathIdentity.slug(application.name))",
                groupID: UninstallGroup.system,
                title: L("uninstall.tcc.title"),
                warning: L("uninstall.tcc.warning.no_identifier"),
                reason: L("uninstall.tcc.reason")
            )
        }
        return note(
            id: "uninstall.tcc.\(PathIdentity.slug(identifier))",
            groupID: UninstallGroup.system,
            title: L("uninstall.tcc.title"),
            warning: L("uninstall.tcc.warning", "tccutil reset All \(identifier)"),
            reason: L("uninstall.tcc.reason")
        )
    }

    // MARK: - The sweep

    private func leftoverLocation(_ leftover: Leftover) -> CleanupLocation {
        CleanupLocation(
            id: "uninstall.leftover.\(PathIdentity.slug(PathIdentity.canonical(leftover.url)))",
            groupID: UninstallGroup.leftovers,
            title: displayPath(of: leftover.url),
            url: leftover.url,
            sizing: .measured,
            evidence: .strong,
            risk: leftover.makerStillInstalled == nil ? .off : .locked,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: leftover.makerStillInstalled.map {
                L("uninstall.leftover.warning.maker", leftover.identifier, $0)
            } ?? L("uninstall.leftover.warning", leftover.identifier)
        )
    }

    // MARK: - Rows about the list itself

    private func noTargetNote() -> CleanupItem {
        note(
            id: "uninstall.note.no-target",
            groupID: UninstallGroup.notes,
            title: L("uninstall.note.no_target.title"),
            warning: L("uninstall.note.no_target.warning"),
            reason: L("uninstall.note.no_target.reason")
        )
    }

    private func nothingSweptNote() -> CleanupItem {
        note(
            id: "uninstall.note.swept",
            groupID: UninstallGroup.notes,
            title: L("uninstall.note.swept.title"),
            warning: L("uninstall.note.swept.warning"),
            reason: L("uninstall.note.swept.reason")
        )
    }

    private func incompleteIndexNote(_ installed: InstalledApplications) -> CleanupItem {
        note(
            id: "uninstall.note.incomplete",
            groupID: UninstallGroup.notes,
            title: L("uninstall.note.incomplete.title"),
            warning: L(
                "uninstall.note.incomplete.warning",
                Self.list(installed.refusedDirectories.map { displayPath(of: $0) })
            ),
            reason: L("uninstall.note.incomplete.reason")
        )
    }

    private func claimedElsewhereItem(_ paths: [URL], of application: ApplicationBundle) -> CleanupItem {
        note(
            id: "uninstall.claimed.\(PathIdentity.slug(application.bundleID ?? application.name))",
            groupID: UninstallGroup.shared,
            title: L("uninstall.claimed.title"),
            warning: L("uninstall.claimed.warning", Self.list(paths.map { displayPath(of: $0) })),
            reason: L("uninstall.claimed.reason")
        )
    }

    private func cachesNote() -> CleanupItem {
        note(
            id: "uninstall.note.caches",
            groupID: UninstallGroup.notes,
            title: L("uninstall.note.caches.title"),
            warning: L(
                "uninstall.note.caches.warning",
                Self.list(catalogue.ownedByTheCacheModule.map { displayPath(of: $0) })
            ),
            reason: L("uninstall.note.caches.reason")
        )
    }

    private func preferencesNote() -> CleanupItem {
        note(
            id: "uninstall.note.preferences",
            groupID: UninstallGroup.notes,
            title: L("uninstall.note.preferences.title"),
            warning: L("uninstall.note.preferences.warning"),
            reason: L("uninstall.note.preferences.reason")
        )
    }

    private func bundleContentsNote() -> CleanupItem {
        note(
            id: "uninstall.note.bundle-contents",
            groupID: UninstallGroup.notes,
            title: L("uninstall.note.bundle_contents.title"),
            warning: L("uninstall.note.bundle_contents.warning"),
            reason: L("uninstall.note.bundle_contents.reason")
        )
    }

    private func note(
        id: String,
        groupID: String,
        title: String,
        warning: String,
        reason: String
    ) -> CleanupItem {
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
            method: .notRemovable(reason: reason),
            reversibility: .none,
            warning: warning,
            preconditions: []
        )
    }

    // MARK: - Helpers

    static func list(_ names: [String]) -> String {
        names.joined(separator: " · ")
    }

    private func displayPath(of url: URL) -> String {
        HomeRelativePath.display(of: url, in: home)
    }
}
