import Foundation

public struct DiskMapCleaner: Cleaner {
    public static let moduleID = "disk-map"

    public let id = DiskMapCleaner.moduleID
    public var title: String { L("map.module.title") }
    public let dimension = ResourceDimension.disk
    public var plannedGroupIDs: [String] { [DiskMapGroup.roots] }

    public let entersProtectedFolders: Bool
    private let home: URL
    private let survey: DiskMapSurvey
    private let roots: [DiskMapRoot]

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        entersProtectedFolders: Bool = false,
        survey: DiskMapSurvey = .shared,
        roots: [DiskMapRoot]? = nil
    ) {
        self.home = homeDirectory
        self.entersProtectedFolders = entersProtectedFolders
        self.survey = survey
        self.roots = roots ?? DiskMapRoots.offered(homeDirectory: homeDirectory)
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var items: [CleanupItem] = []
        var unreadable: [UnreadablePath] = []

        for root in roots {
            reporting(ScanProgress(subject: root.url.path, itemsFound: items.count))
            let (item, denial) = row(for: root)
            items.append(item)
            if let denial {
                unreadable.append(UnreadablePath(url: root.url, root: nil, errnoValue: denial))
            }
        }

        return ScanResult(
            items: items,
            unreadablePaths: unreadable,
            unreadableFileCount: unreadable.count,
            failures: []
        )
    }

    // MARK: - Roots

    private func row(for root: DiskMapRoot) -> (CleanupItem, Int32?) {
        if root.isGated, !entersProtectedFolders {
            return (item(for: root, title: unmappedTitle(of: root), warning: L("map.root.gated.warning")), nil)
        }
        if let code = DirectoryReadability.denialCode(of: root.url) {
            return (
                item(
                    for: root,
                    title: unmappedTitle(of: root),
                    warning: L("map.root.denied.warning"),
                    evidence: .certain
                ),
                code
            )
        }
        guard let map = survey.map(of: root.url) else {
            return (item(for: root, title: unmappedTitle(of: root), warning: nil), nil)
        }
        let measured = ByteCountFormatter.string(
            fromByteCount: map.allocatedBytes,
            countStyle: .file
        )
        return (
            item(
                for: root,
                title: map.isComplete
                    ? L("map.root.title.mapped", root.name, measured)
                    : L("map.root.title.partial", root.name, measured),
                warning: map.unreadableCount > 0 ? L("ui.unreadable_roots", map.unreadableCount) : nil,
                isPartial: !map.isComplete || map.unreadableCount > 0
            ),
            nil
        )
    }

    private func unmappedTitle(of root: DiskMapRoot) -> String {
        L("map.root.title.unmapped", root.name)
    }

    private func item(
        for root: DiskMapRoot,
        title: String,
        warning: String?,
        evidence: EvidenceLevel = .certain,
        isPartial: Bool = false
    ) -> CleanupItem {
        CleanupItem(
            id: "map.root.\(PathIdentity.slug(root.id))",
            groupID: DiskMapGroup.roots,
            title: title,
            path: root.url,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: evidence,
            risk: .info,
            method: .notRemovable(reason: L("map.root.reason")),
            reversibility: .none,
            warning: warning,
            preconditions: [],
            isPartialMeasurement: isPartial,
            volumeURL: VolumeCapacity.volumeURL(for: root.url)
        )
    }
}
