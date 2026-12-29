import Foundation

public enum PermissionGroup {
    public static let stale = "permission.stale"
    public static let granted = "permission.granted"
    public static let denied = "permission.denied"
    public static let notes = "permission.notes"
}

public struct AIPermissionCleaner: Cleaner {
    public let id = "ai-permissions"
    public var title: String { L("permission.module.title") }
    public let dimension = ResourceDimension.security
    public let plannedGroupIDs = [
        PermissionGroup.stale,
        PermissionGroup.granted,
        PermissionGroup.denied,
    ]

    private let readGrants: @Sendable () throws -> [TCCGrant]
    private let clientExists: @Sendable (String) -> Bool

    public init(
        readGrants: @escaping @Sendable () throws -> [TCCGrant] = { try TCCDatabase.grants() },
        clientExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.readGrants = readGrants
        self.clientExists = clientExists
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        let grants: [TCCGrant]
        do {
            grants = try readGrants()
        } catch {
            CleanerLog.measurement.error("TCC database unreadable: \(error.localizedDescription, privacy: .public)")
            return ScanResult(items: [unreadableRow()])
        }

        var items: [CleanupItem] = []
        var examined = 0

        for grant in grants {
            guard let tool = AIToolIdentity.name(for: grant.client) else { continue }
            examined += 1
            reporting(ScanProgress(subject: tool, itemsFound: items.count))
            items.append(row(grant, tool: tool))
        }

        if examined == 0 { items.append(nothingFoundRow()) }
        return ScanResult(items: items)
    }

    private func row(_ grant: TCCGrant, tool: String) -> CleanupItem {
        let service = AIToolIdentity.serviceName(grant.service)
        let isGone = grant.clientIsPath && !clientExists(grant.client)
        let isTemporary = AIToolIdentity.isInsideAgentScratch(grant.client)

        let group: String
        let warning: String?
        if grant.isAllowed, isGone {
            group = PermissionGroup.stale
            warning = isTemporary
                ? L("permission.stale.scratch.warning")
                : L("permission.stale.warning")
        } else if grant.isRefused {
            group = PermissionGroup.denied
            warning = nil
        } else {
            group = PermissionGroup.granted
            warning = nil
        }

        return CleanupItem(
            id: "permission.\(grant.client).\(grant.service)",
            groupID: group,
            title: L("permission.row.title", tool, service),
            path: grant.clientIsPath ? URL(fileURLWithPath: grant.client) : nil,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: group == PermissionGroup.stale ? .info : .info,
            method: .notRemovable(reason: L("permission.not_removable")),
            reversibility: .full,
            warning: warning,
            preconditions: [],
            details: [
                CleanupDetail(id: "client", label: L("permission.detail.client"), value: grant.client),
                CleanupDetail(
                    id: "answer",
                    label: L("permission.detail.answer"),
                    value: answer(for: grant)
                ),
            ]
        )
    }

    private func answer(for grant: TCCGrant) -> String {
        if grant.isRefused { return L("permission.answer.refused") }
        if grant.isAllowed { return L("permission.answer.allowed") }
        return L("permission.answer.unknown", grant.authValue)
    }

    private func nothingFoundRow() -> CleanupItem {
        note(id: "permission.none", title: L("permission.none.title"))
    }

    private func unreadableRow() -> CleanupItem {
        note(id: "permission.unreadable", title: L("permission.unreadable.title"))
    }

    private func note(id: String, title: String) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: PermissionGroup.notes,
            title: title,
            path: nil,
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("permission.not_removable")),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }
}
