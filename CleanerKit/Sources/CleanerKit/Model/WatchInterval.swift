import Foundation

public enum WatchInterval: String, Sendable, CaseIterable, Identifiable {
    case off
    case daily
    case weekly

    public var id: String { rawValue }

    public var seconds: TimeInterval? {
        switch self {
        case .off: return nil
        case .daily: return 24 * 60 * 60
        case .weekly: return 7 * 24 * 60 * 60
        }
    }

    public var label: String {
        switch self {
        case .off: return L("watch.interval.off")
        case .daily: return L("watch.interval.daily")
        case .weekly: return L("watch.interval.weekly")
        }
    }
}

public enum WatchThreshold: Int, Sendable, CaseIterable, Identifiable {
    case oneGigabyte = 1
    case fiveGigabytes = 5
    case tenGigabytes = 10

    public var id: Int { rawValue }

    public var bytes: Int64 { Int64(rawValue) * 1_000_000_000 }
}

public enum WatchDecision {
    public static func isDue(
        interval: WatchInterval,
        lastLookedAt: Date?,
        now: Date
    ) -> Bool {
        guard let seconds = interval.seconds else { return false }
        guard let lastLookedAt else { return true }
        return now.timeIntervalSince(lastLookedAt) >= seconds
    }

    public static func reportedAfterLooking(
        reclaimableBytes: Int64,
        alreadyReportedBytes: Int64,
        didSay: Bool
    ) -> Int64 {
        didSay ? reclaimableBytes : min(alreadyReportedBytes, reclaimableBytes)
    }

    public static func isWorthSaying(
        reclaimableBytes: Int64,
        alreadyReportedBytes: Int64,
        threshold: WatchThreshold
    ) -> Bool {
        reclaimableBytes - alreadyReportedBytes >= threshold.bytes
    }
}
