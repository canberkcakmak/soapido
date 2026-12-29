import Foundation

public struct AIResidueCleaner: Cleaner {
    public let id = "ai-residue"
    public var title: String { L("ai.module.title") }
    public let dimension = ResourceDimension.disk
    public let plannedGroupIDs = [
        AIGroup.models,
        AIGroup.tooling,
        AIGroup.records,
        AIGroup.residue,
    ]

    public let removal: RemovalPreference

    private let home: URL
    private let catalogue: AIResidueCatalogue
    private let applicationDirectories: [URL]
    private let executableDirectories: [URL]
    private let ownRowBytes: Int64
    private let liveProcesses: @Sendable () -> LiveProcesses?

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/"),
        removal: RemovalPreference = .trash,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        applicationDirectories: [URL]? = nil,
        executableDirectories: [URL]? = nil,
        temporaryDirectory: URL = URL(fileURLWithPath: "/private/tmp"),
        ownRowBytes: Int64 = 500_000_000,
        liveProcesses: @escaping @Sendable () -> LiveProcesses? = LiveProcesses.current
    ) {
        self.home = homeDirectory
        self.ownRowBytes = ownRowBytes
        self.liveProcesses = liveProcesses
        self.removal = removal
        self.catalogue = AIResidueCatalogue(
            homeDirectory: homeDirectory,
            environment: environment,
            temporaryDirectory: temporaryDirectory
        )
        self.applicationDirectories = applicationDirectories ?? SecurityCatalogue
            .applicationDirectories(homeDirectory: homeDirectory, systemRoot: systemRoot)
        self.executableDirectories = executableDirectories ?? InstalledToolProbe
            .executableDirectories(homeDirectory: homeDirectory, systemRoot: systemRoot)
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        let installed = InstalledToolProbe(
            applicationDirectories: applicationDirectories,
            executableDirectories: executableDirectories
        )

        let live = liveProcesses()
        var measurer = LocationMeasurer()
        var items: [CleanupItem] = []
        var notes: [CleanupItem] = []
        var foundModelStore = false
        var decidedAnyPresence = false

        for tool in catalogue.tools() {
            let presence = installed.presence(of: tool.presence)
            if tool.presence.isDecidable { decidedAnyPresence = true }

            var confirmed: [(directories: [AIToolDirectory], root: URL, evidence: EvidenceLevel)] = []
            for house in tool.homes {
                let root = house.url(relativeTo: home)
                guard FileManager.default.fileExists(atPath: root.path) else { continue }
                guard readable(root, items: &items, measurer: &measurer) else { continue }
                switch Self.evidence(for: house, at: root) {
                case .some(let evidence):
                    confirmed.append((house.directories, root, evidence))
                case .none:
                    notes.append(unconfirmedItem(tool: tool, root: root))
                }
            }
            guard !confirmed.isEmpty else { continue }

            for kind in AIDirectoryKind.allCases {
                var paths: [URL] = []
                var finished: [SessionOffer.Finished] = []
                var evidence = EvidenceLevel.certain
                for confirmedHome in confirmed {
                    for directory in confirmedHome.directories where directory.kind == kind {
                        let url = directory.path.isEmpty
                            ? confirmedHome.root
                            : confirmedHome.root.appendingPathComponent(directory.path)
                        guard FileManager.default.fileExists(atPath: url.path) else { continue }
                        if directory.listsChildren {
                            guard readable(url, items: &items, measurer: &measurer) else { continue }
                        }
                        if let sessions = directory.sessions {
                            finished.append(contentsOf: sessions.finished(in: url, live: live))
                        } else {
                            paths.append(contentsOf: directory.offered(url, live: live))
                        }
                        evidence = min(evidence, confirmedHome.evidence)
                    }
                }
                let projects = largeProjects(among: finished)
                let named = Set(projects.flatMap(\.paths))
                paths.append(contentsOf: finished.map(\.url).filter { !named.contains($0) })
                if kind == .modelWeights, !paths.isEmpty { foundModelStore = true }

                for row in projects + [ProjectRow(name: nil, paths: paths)] where !row.paths.isEmpty {
                    reporting(ScanProgress(subject: row.paths[0].path, itemsFound: items.count))
                    guard let item = measurer.item(
                        for: location(
                            tool: tool,
                            kind: kind,
                            row: row,
                            evidence: evidence,
                            ownerIsGone: presence == .absent
                        )
                    ) else { continue }
                    items.append(item)
                }
            }
        }

        // Corrected last: a clone or link found later can change earlier rows.
        items = measurer.withoutEmptyFolders(measurer.correctingSharedBytes(in: items))

        if items.contains(where: { $0.risk.isSelectable }) { notes.append(scopeItem()) }
        if !foundModelStore { notes.append(noModelStoreItem()) }
        if decidedAnyPresence { notes.append(residueSearchItem(installed)) }
        notes.append(runningItem())
        items.append(contentsOf: notes)

        if let note = measurer.externalLinkNote(
            id: "ai.note.external-links",
            groupID: AIGroup.notes
        ) {
            items.append(note)
        }
        if let note = measurer.sharedCloneNote(id: "ai.note.shared-clones", groupID: AIGroup.notes) {
            items.append(note)
        }
        if let note = measurer.sharedBetweenRowsNote(
            id: "ai.note.shared-rows",
            groupID: AIGroup.notes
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

    // MARK: - Ownership

    static func evidence(for house: AIToolHome, at root: URL) -> EvidenceLevel? {
        switch house.ownership {
        case .pathIsIdentity:
            return .strong
        case .markers(let markers):
            let found = markers.contains {
                FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
            }
            return found ? .certain : nil
        }
    }

    // MARK: - Rows

    private struct ProjectRow {
        let name: String?
        let paths: [URL]
    }

    private func largeProjects(among finished: [SessionOffer.Finished]) -> [ProjectRow] {
        Dictionary(grouping: finished) { session in
            session.project.flatMap { ProjectSpelling.title($0, home: home) }
        }
        .compactMap { name, sessions in
            guard let name, sessions.reduce(0, { $0 + $1.allocatedBytes }) >= ownRowBytes else { return nil }
            return ProjectRow(name: name, paths: sessions.map(\.url).sorted { $0.path < $1.path })
        }
        .sorted { ($0.name ?? "") < ($1.name ?? "") }
    }

    private func location(
        tool: AITool,
        kind: AIDirectoryKind,
        row: ProjectRow,
        evidence: EvidenceLevel,
        ownerIsGone: Bool
    ) -> CleanupLocation {
        let risk = kind.risk(ownerIsGone: ownerIsGone)
        return CleanupLocation(
            id: (["ai", tool.id, kind.rawValue] + [row.name.map(PathIdentity.slug)].compactMap { $0 }).joined(separator: "."),
            groupID: ownerIsGone ? AIGroup.residue : kind.groupID,
            title: row.name.map { L("ai.row.workspace.project", tool.name, $0) } ?? kind.title(toolName: tool.name),
            url: row.paths[0],
            sizing: .measured,
            evidence: evidence,
            risk: risk,
            method: kind == .record ? .trash : removal.method,
            reversibility: kind == .record ? .trash : removal.reversibility,
            warning: kind.warning(toolName: tool.name, ownerIsGone: ownerIsGone),
            preconditions: kind == .workspace
                ? [Precondition(statement: L("ai.workspace.precondition"), isSatisfied: true, check: .claudeSessionOver)]
                : [],
            removalPaths: row.paths
        )
    }

    private func readable(
        _ url: URL,
        items: inout [CleanupItem],
        measurer: inout LocationMeasurer
    ) -> Bool {
        guard let code = DirectoryReadability.denialCode(of: url) else { return true }
        measurer.recordUnreadable(root: url, errnoValue: code)
        items.append(
            note(
                id: "ai.permission.\(PathIdentity.slug(PathIdentity.canonical(url)))",
                groupID: AIGroup.notes,
                title: L("ai.permission.title", HomeRelativePath.display(of: url, in: home)),
                reason: L("ai.permission.reason"),
                warning: L("ai.permission.warning"),
                path: url
            )
        )
        return false
    }

    // MARK: - Notes

    private func unconfirmedItem(tool: AITool, root: URL) -> CleanupItem {
        note(
            id: "ai.unconfirmed.\(PathIdentity.slug(PathIdentity.canonical(root)))",
            groupID: AIGroup.notes,
            title: L("ai.unconfirmed.title", HomeRelativePath.display(of: root, in: home), tool.name),
            reason: L("ai.unconfirmed.reason"),
            warning: L("ai.unconfirmed.warning"),
            path: root
        )
    }

    private func scopeItem() -> CleanupItem {
        note(
            id: "ai.note.scope",
            groupID: AIGroup.notes,
            title: L("ai.note.scope.title"),
            reason: L("ai.note.scope.reason"),
            warning: L("ai.note.scope.warning")
        )
    }

    private func noModelStoreItem() -> CleanupItem {
        note(
            id: "ai.note.models",
            groupID: AIGroup.notes,
            title: L("ai.note.models.title"),
            reason: L("ai.note.models.reason"),
            warning: L("ai.note.models.warning", catalogue.modelStoreLocationCount)
        )
    }

    private func residueSearchItem(_ installed: InstalledToolProbe) -> CleanupItem {
        let places = HomeRelativePath.isolated(
            installed.searchedDirectories
                .map { HomeRelativePath.abbreviated($0, in: home) }
                .joined(separator: "  ·  ")
        )
        return note(
            id: "ai.note.residue",
            groupID: AIGroup.notes,
            title: L("ai.note.residue.title"),
            reason: L("ai.note.residue.reason"),
            warning: installed.isComplete
                ? L("ai.note.residue.warning", places)
                : L("ai.note.residue.incomplete", places)
        )
    }

    private func runningItem() -> CleanupItem {
        note(
            id: "ai.note.running",
            groupID: AIGroup.notes,
            title: L("ai.note.running.title"),
            reason: L("ai.note.running.reason"),
            warning: L("ai.note.running.warning")
        )
    }

    private func note(
        id: String,
        groupID: String,
        title: String,
        reason: String,
        warning: String,
        path: URL? = nil
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: groupID,
            title: title,
            path: path,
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
}
