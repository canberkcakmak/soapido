import Foundation

public enum LocationSizing: Sendable, Equatable {
    case measured
    case reported(logicalBytes: Int64?, reclaimableBytes: Int64?)
    case notSized
}

public struct CleanupLocation: Sendable {
    public let id: String
    public let groupID: String
    public let title: String
    public let url: URL?
    public let sizing: LocationSizing
    public let evidence: EvidenceLevel
    public let risk: RiskTier
    public let method: RemovalMethod
    public let reversibility: Reversibility
    public let warning: String?
    public let preconditions: [Precondition]
    public let removalPaths: [URL]
    public let showsWhenMissing: Bool
    public let lastUsedAt: Date?

    public init(
        id: String,
        groupID: String,
        title: String,
        url: URL?,
        sizing: LocationSizing,
        evidence: EvidenceLevel,
        risk: RiskTier,
        method: RemovalMethod,
        reversibility: Reversibility,
        warning: String? = nil,
        preconditions: [Precondition] = [],
        removalPaths: [URL] = [],
        showsWhenMissing: Bool = false,
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.groupID = groupID
        self.title = title
        self.url = url
        self.sizing = sizing
        self.evidence = evidence
        self.risk = risk
        self.method = method
        self.reversibility = reversibility
        self.warning = warning
        self.preconditions = preconditions
        self.removalPaths = removalPaths
        self.showsWhenMissing = showsWhenMissing
        self.lastUsedAt = lastUsedAt
    }

    func with(risk: RiskTier) -> CleanupLocation {
        CleanupLocation(
            id: id, groupID: groupID, title: title, url: url, sizing: sizing, evidence: evidence,
            risk: risk, method: method, reversibility: reversibility, warning: warning,
            preconditions: preconditions, removalPaths: removalPaths,
            showsWhenMissing: showsWhenMissing, lastUsedAt: lastUsedAt
        )
    }
}
