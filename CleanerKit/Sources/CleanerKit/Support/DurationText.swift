import Foundation

public enum DurationText {
    public static func days(_ interval: TimeInterval) -> String {
        text(interval, units: .day)
    }

    public static func hours(_ interval: TimeInterval) -> String {
        text(interval, units: .hour)
    }

    public static func interval(_ interval: TimeInterval) -> String {
        text(interval, units: [.day, .hour, .minute, .second])
    }

    /// One formatter per call: `DateComponentsFormatter` is not `Sendable`.
    private static func text(_ interval: TimeInterval, units: NSCalendar.Unit) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = units
        formatter.maximumUnitCount = 1
        return formatter.string(from: interval) ?? ""
    }
}
