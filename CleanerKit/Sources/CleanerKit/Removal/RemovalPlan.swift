import Foundation

public enum PlannedAction: Sendable, Equatable {
    case trash
    case delete
    case run(label: String)
    case blocked(reason: String)
    case unavailableInThisVersion(reason: String)
    case notRemovable(reason: String)

    public var isExecutable: Bool {
        switch self {
        case .trash, .delete, .run: return true
        case .blocked, .unavailableInThisVersion, .notRemovable: return false
        }
    }

    public var label: String {
        switch self {
        case .trash: return L("plan.action.trash")
        case .delete: return L("plan.action.delete")
        case .run(let label): return label
        case .blocked(let reason), .unavailableInThisVersion(let reason), .notRemovable(let reason):
            return reason
        }
    }
}

public struct PlannedRemoval: Sendable, Identifiable, EstimatedFigure {
    public let itemID: String
    public let groupID: String?
    public let title: String
    public let paths: [URL]
    public let action: PlannedAction
    public let calls: [CallTarget]
    public let movesThroughFinder: Bool
    public let estimatedBytes: Int64?
    public let isPartialMeasurement: Bool
    public let evidence: EvidenceLevel
    public let risk: RiskTier
    public let reversibility: Reversibility
    public let warning: String?
    public let preconditions: [Precondition]

    public init(
        itemID: String,
        groupID: String?,
        title: String,
        paths: [URL],
        action: PlannedAction,
        calls: [CallTarget] = [],
        movesThroughFinder: Bool = false,
        estimatedBytes: Int64?,
        isPartialMeasurement: Bool,
        evidence: EvidenceLevel,
        risk: RiskTier,
        reversibility: Reversibility,
        warning: String?,
        preconditions: [Precondition]
    ) {
        self.itemID = itemID
        self.groupID = groupID
        self.title = title
        self.paths = paths
        self.action = action
        self.calls = calls
        self.movesThroughFinder = movesThroughFinder
        self.estimatedBytes = estimatedBytes
        self.isPartialMeasurement = isPartialMeasurement
        self.evidence = evidence
        self.risk = risk
        self.reversibility = reversibility
        self.warning = warning
        self.preconditions = preconditions
    }

    public var id: String { itemID }
    public var displayedEstimateBytes: Int64? { estimatedBytes }

    var pathMethod: RemovalMethod {
        if movesThroughFinder { return .finderTrash }
        return action == .delete ? .permanent : .trash
    }
    public var isExecutable: Bool { action.isExecutable }
    public var unmetPreconditions: [Precondition] { preconditions.filter { !$0.isSatisfied } }
    public var isIrreversible: Bool {
        reversibility == .none || reversibility == .propagatesToCloud
    }
}

public struct RemovalPlan: Sendable {
    public let entries: [PlannedRemoval]
    public let volumeURL: URL
    public let createdAt: Date

    public init(entries: [PlannedRemoval], volumeURL: URL, createdAt: Date) {
        self.entries = entries
        self.volumeURL = volumeURL
        self.createdAt = createdAt
    }

    public var executable: [PlannedRemoval] { entries.filter(\.isExecutable) }
    public var skipped: [PlannedRemoval] { entries.filter { !$0.isExecutable } }

    public var estimatedBytes: EstimateTotal { executable.estimateTotal }

    public var skippedEstimatedBytes: EstimateTotal { skipped.estimateTotal }

    public var unknownEstimateCount: Int {
        executable.filter { $0.estimatedBytes == nil }.count
    }

    public var pathCount: Int {
        executable.reduce(0) { $0 + ($1.calls.isEmpty ? $1.paths.count : $1.calls.count) }
    }

    public var movesAnythingToTheTrash: Bool { executable.contains { $0.action == .trash } }
    public var deletesAnythingPermanently: Bool { executable.contains { $0.action == .delete } }

    public var irreversibleCount: Int { executable.filter(\.isIrreversible).count }
    public var lockedCount: Int { executable.filter { $0.risk == .locked }.count }
    public var requiresTypedConfirmation: Bool { lockedCount > 0 }

    public func isConfirmable(typed: String) -> Bool {
        guard !executable.isEmpty else { return false }
        guard requiresTypedConfirmation else { return true }
        return TypedConfirmation.matches(typed, expected: L("plan.confirm_word"))
    }
}

public enum RemovalPlanner {
    public static func willExecute(_ item: CleanupItem) -> Bool {
        item.risk.isSelectable && action(for: item).isExecutable
    }

    public static func plan(
        items: [CleanupItem],
        selectedIDs: Set<String>,
        volumeURL: URL,
        using preference: RemovalPreference? = nil,
        createdAt: Date = Date()
    ) -> RemovalPlan {
        let entries = items
            .filter { selectedIDs.contains($0.id) && $0.risk.isSelectable }
            .map { item in
                PlannedRemoval(
                    itemID: item.id,
                    groupID: item.groupID,
                    title: item.title,
                    paths: item.effectiveRemovalPaths,
                    action: action(for: item, using: preference),
                    calls: calls(for: item),
                    movesThroughFinder: effectiveMethod(of: item, using: preference) == .finderTrash,
                    estimatedBytes: item.displayedEstimateBytes,
                    isPartialMeasurement: item.isPartialMeasurement,
                    evidence: item.evidence,
                    risk: item.risk,
                    reversibility: reversibility(of: item, using: preference),
                    warning: item.displayedWarning,
                    preconditions: item.preconditions
                )
            }
        return RemovalPlan(entries: entries, volumeURL: volumeURL, createdAt: createdAt)
    }

    public static func calls(for item: CleanupItem) -> [CallTarget] {
        func whole(_ call: RemovalCall) -> [CallTarget] {
            [CallTarget(call: call, title: item.title, estimatedBytes: item.displayedEstimateBytes)]
        }
        switch item.method {
        case .command(let command): return whole(.command(command))
        case .docker(let call): return whole(.docker(call))
        case .calls(let targets): return targets
        case .trash, .permanent, .finderTrash, .signal, .startupSwitch, .notRemovable: return []
        }
    }

    static func effectiveMethod(of item: CleanupItem, using preference: RemovalPreference?) -> RemovalMethod {
        guard let preference else { return item.method }
        switch item.method {
        case .trash, .permanent: return preference.method
        case .finderTrash, .command, .docker, .calls, .signal, .startupSwitch, .notRemovable: return item.method
        }
    }

    static func reversibility(of item: CleanupItem, using preference: RemovalPreference?) -> Reversibility {
        guard let preference else { return item.reversibility }
        switch item.method {
        case .trash, .permanent: return preference.reversibility
        case .finderTrash, .command, .docker, .calls, .signal, .startupSwitch, .notRemovable:
            return item.reversibility
        }
    }

    public static func action(for item: CleanupItem, using preference: RemovalPreference? = nil) -> PlannedAction {
        let method = effectiveMethod(of: item, using: preference)
        switch method {
        case .command, .docker, .calls:
            guard let call = calls(for: item).first?.call else {
                return .notRemovable(reason: L("plan.no_path"))
            }
            if let unmet = item.unmetPreconditions.first {
                return .blocked(reason: unmet.statement)
            }
            return .run(label: call.actionLabel)
        case .signal:
            return .unavailableInThisVersion(reason: L("plan.unsupported.signal"))
        case .startupSwitch:
            return .unavailableInThisVersion(reason: L("plan.unsupported.startup"))
        case .notRemovable(let reason):
            return .notRemovable(reason: reason)
        case .trash, .permanent, .finderTrash:
            guard !item.effectiveRemovalPaths.isEmpty else {
                return .notRemovable(reason: L("plan.no_path"))
            }
            if let unmet = item.unmetPreconditions.first {
                return .blocked(reason: unmet.statement)
            }
            return method == .permanent ? .delete : .trash
        }
    }
}
