import CleanerKit
import Foundation

struct FixtureCleaner: Cleaner {
    let id: String
    let title: String
    let dimension = ResourceDimension.disk
    let joinsDimensionCleanup: Bool
    let items: [CleanupItem]
    let duration: Duration

    init(
        id: String,
        title: String,
        joinsDimensionCleanup: Bool,
        items: [CleanupItem],
        duration: Duration
    ) {
        self.id = id
        self.title = title
        self.joinsDimensionCleanup = joinsDimensionCleanup
        self.items = items
        self.duration = duration
    }

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        do {
            try await Task.sleep(for: duration)
        } catch {
            return ScanResult(items: [])
        }
        return ScanResult(items: items)
    }
}

enum StagedRow {
    static func from(
        _ location: CleanupLocation,
        bytes: Int64? = nil,
        owner: URL? = nil
    ) -> CleanupItem {
        let logical: Int64
        let reclaimable: Int64?
        switch location.sizing {
        case .measured:
            logical = bytes ?? 0
            reclaimable = bytes
        case .reported(let reportedLogical, let reportedReclaimable):
            logical = reportedLogical ?? 0
            reclaimable = reportedReclaimable
        case .notSized:
            logical = 0
            reclaimable = nil
        }
        return CleanupItem(
            id: location.id,
            groupID: location.groupID,
            title: location.title,
            path: location.url,
            dimension: .disk,
            logicalBytes: logical,
            reclaimableBytes: reclaimable,
            evidence: location.evidence,
            risk: location.risk,
            method: location.method,
            reversibility: location.reversibility,
            warning: location.warning,
            preconditions: location.preconditions,
            removalPaths: location.removalPaths,
            owner: owner
        )
    }

    static func note(
        id: String,
        groupID: String,
        title: String,
        reason: String,
        warning: String?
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
}
