import Foundation

public struct ReliefCandidate: Sendable, Identifiable, Equatable {
    public enum Reason: Sendable, Equatable {
        case unused(since: Date)
        case resting
        case leftBehind
    }

    public let holder: MemoryHolder
    public let reason: Reason
    public let isIdle: Bool

    public init(holder: MemoryHolder, reason: Reason, isIdle: Bool) {
        self.holder = holder
        self.reason = reason
        self.isIdle = isIdle
    }

    public var id: String { holder.id }
    public var bytes: Int64 { holder.footprintBytes }
}

public struct ReliefFindings: Sendable, Equatable {
    public let candidates: [ReliefCandidate]
    public let inUse: [InUse]
    public let takenAt: Date

    public struct InUse: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let count: Int
        public let bytes: Int64
    }

    public init(candidates: [ReliefCandidate], inUse: [InUse] = [], takenAt: Date = Date()) {
        self.candidates = candidates
        self.inUse = inUse
        self.takenAt = takenAt
    }

    public var idleBytes: Int64 { candidates.filter(\.isIdle).reduce(0) { $0 + $1.bytes } }
}
