import Foundation

public struct TemporaryThresholds: Sendable, Equatable {
    public let staleAge: TimeInterval
    public let activeAge: TimeInterval

    public static let `default` = TemporaryThresholds(
        staleAge: 7 * 24 * 60 * 60,
        activeAge: 60 * 60
    )

    public init(staleAge: TimeInterval, activeAge: TimeInterval) {
        // Never narrower than the active window, or an entry could be both stale and in use.
        self.activeAge = max(activeAge, 0)
        self.staleAge = max(staleAge, self.activeAge)
    }
}
