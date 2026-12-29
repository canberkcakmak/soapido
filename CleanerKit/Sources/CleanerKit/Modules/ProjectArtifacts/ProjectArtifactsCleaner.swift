import Foundation

public enum ProjectGroup {
    public static let stale = "project.group.stale"
    public static let notes = "project.group.notes"
}

public struct ProjectArtifactsCleaner: Cleaner {
    public static let settledFor: TimeInterval = 7 * 24 * 60 * 60
    public static let maximumRows = 30

    public let id = "project-artifacts"
    public var title: String { L("project.module.title") }
    public let dimension = ResourceDimension.disk
    public var plannedGroupIDs: [String] { [ProjectGroup.stale] }
    public var measuresAfterScan: Bool { true }

    public let removal: RemovalPreference
    public let scansPersonalFolders: Bool
    private let home: URL
    private let now: @Sendable () -> Date

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        removal: RemovalPreference = .trash,
        scansPersonalFolders: Bool = false,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.home = homeDirectory
        self.removal = removal
        self.scansPersonalFolders = scansPersonalFolders
        self.now = now
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        let personal = ProtectedFolders.folders(inHome: home)
        let roots = [home] + (scansPersonalFolders ? personal : [])
        var excluded = [home.appendingPathComponent("Library"), home.appendingPathComponent(".Trash")]
        if !scansPersonalFolders { excluded += personal }

        let cutoff = now().addingTimeInterval(-Self.settledFor)
        let found = ProjectFinder(roots: roots, excluding: excluded).projects(cutoff: cutoff)
        let settled = found.filter { $0.lastActivity < cutoff }
        let activeCount = found.count - settled.count

        var measurer = LocationMeasurer()
        var rows: [CleanupItem] = []
        for project in settled {
            reporting(ScanProgress(subject: project.url.path, itemsFound: rows.count))
            guard let item = measurer.item(for: location(for: project)) else { continue }
            rows.append(item)
        }
        rows = measurer.correctingSharedBytes(in: rows)
            .sorted { ($0.reclaimableBytes ?? 0) > ($1.reclaimableBytes ?? 0) }

        var items = Array(rows.prefix(Self.maximumRows))
        if rows.count > Self.maximumRows {
            items.append(remainderNote(Array(rows.dropFirst(Self.maximumRows))))
        }
        if activeCount > 0 { items.append(activeNote(count: activeCount)) }
        if !scansPersonalFolders { items.append(personalFoldersNote()) }
        if let note = measurer.externalLinkNote(id: "project.note.external-links", groupID: ProjectGroup.notes) {
            items.append(note)
        }

        return ScanResult(
            items: items,
            unreadablePaths: measurer.unreadablePaths,
            unreadableFileCount: measurer.unreadableFileCount,
            failures: []
        )
    }

    private func location(for project: FoundProject) -> CleanupLocation {
        let names = project.artifacts.map(\.lastPathComponent).joined(separator: ", ")
        return CleanupLocation(
            id: "project.\(PathIdentity.slug(PathIdentity.canonical(project.url)))",
            groupID: ProjectGroup.stale,
            title: HomeRelativePath.display(of: project.url, in: home),
            url: project.url,
            sizing: .measured,
            evidence: .strong,
            risk: .off,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: L(
                "project.warning",
                names,
                DurationText.days(now().timeIntervalSince(project.lastActivity))
            ),
            removalPaths: project.artifacts
        )
    }

    private func note(id: String, title: String, warning: String?) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: ProjectGroup.notes,
            title: title,
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: title),
            reversibility: .none,
            warning: warning,
            preconditions: []
        )
    }

    private func remainderNote(_ rows: [CleanupItem]) -> CleanupItem {
        let bytes = rows.compactMap(\.reclaimableBytes).reduce(0, +)
        return note(
            id: "project.note.remainder",
            title: L("project.remainder.title", rows.count),
            warning: L(
                "project.remainder.warning",
                ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file),
                Self.maximumRows
            )
        )
    }

    private func activeNote(count: Int) -> CleanupItem {
        note(
            id: "project.note.active",
            title: L("project.active.title", count),
            warning: L("project.active.warning", DurationText.days(Self.settledFor))
        )
    }

    private func personalFoldersNote() -> CleanupItem {
        note(
            id: "project.note.personal",
            title: L("project.personal.title"),
            warning: L("project.personal.warning")
        )
    }
}
