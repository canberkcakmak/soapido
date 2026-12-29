import Foundation

public struct Precondition: Sendable, Equatable {
    public let statement: String
    public let isSatisfied: Bool
    public let check: PreconditionCheck

    public init(
        statement: String,
        isSatisfied: Bool,
        check: PreconditionCheck = .statedAtScanTime
    ) {
        self.statement = statement
        self.isSatisfied = isSatisfied
        self.check = check
    }
}

public struct CleanupItem: Sendable, Identifiable, EstimatedFigure {
    public let id: String
    public let groupID: String?
    public let title: String
    public let path: URL?
    public let dimension: ResourceDimension
    public let logicalBytes: Int64
    public let reclaimableBytes: Int64?
    public let evidence: EvidenceLevel
    public let risk: RiskTier
    public let method: RemovalMethod
    public let reversibility: Reversibility
    public let warning: String?
    public let preconditions: [Precondition]
    public let details: [CleanupDetail]
    public let finding: Finding?
    public let removalPaths: [URL]
    public let isPartialMeasurement: Bool
    public let volumeURL: URL?
    public let owner: URL?
    public let lastUsedAt: Date?

    public init(
        id: String,
        groupID: String?,
        title: String,
        path: URL?,
        dimension: ResourceDimension,
        logicalBytes: Int64,
        reclaimableBytes: Int64?,
        evidence: EvidenceLevel,
        risk: RiskTier,
        method: RemovalMethod,
        reversibility: Reversibility,
        warning: String?,
        preconditions: [Precondition],
        details: [CleanupDetail] = [],
        finding: Finding? = nil,
        removalPaths: [URL] = [],
        isPartialMeasurement: Bool = false,
        volumeURL: URL? = nil,
        owner: URL? = nil,
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.groupID = groupID
        self.title = title
        self.path = path
        self.dimension = dimension
        self.logicalBytes = logicalBytes
        self.reclaimableBytes = reclaimableBytes
        self.evidence = evidence
        self.risk = risk
        self.method = method
        self.reversibility = reversibility
        self.warning = warning
        self.preconditions = preconditions
        self.details = details
        self.finding = finding
        self.removalPaths = removalPaths
        self.isPartialMeasurement = isPartialMeasurement
        self.volumeURL = volumeURL
        self.owner = owner
        self.lastUsedAt = lastUsedAt
    }

    public func withReclaimableBytes(_ bytes: Int64?) -> CleanupItem {
        copy(reclaimableBytes: bytes, owner: owner)
    }

    public func withOwner(_ owner: URL) -> CleanupItem {
        copy(reclaimableBytes: reclaimableBytes, owner: owner)
    }

    private func copy(reclaimableBytes: Int64?, owner: URL?) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: groupID,
            title: title,
            path: path,
            dimension: dimension,
            logicalBytes: logicalBytes,
            reclaimableBytes: reclaimableBytes,
            evidence: evidence,
            risk: risk,
            method: method,
            reversibility: reversibility,
            warning: warning,
            preconditions: preconditions,
            details: details,
            finding: finding,
            removalPaths: removalPaths,
            isPartialMeasurement: isPartialMeasurement,
            volumeURL: volumeURL,
            owner: owner,
            lastUsedAt: lastUsedAt
        )
    }

    public var effectiveRemovalPaths: [URL] {
        removalPaths.isEmpty ? [path].compactMap { $0 } : removalPaths
    }

    public var displayedEstimateBytes: Int64? { reclaimableBytes }

    public var displayedWarning: String? { warning }

    public var unmetPreconditions: [Precondition] {
        preconditions.filter { !$0.isSatisfied }
    }
}
