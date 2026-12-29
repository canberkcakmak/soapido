import Foundation

public enum DateText {
    /// One formatter per call: `DateFormatter` is not `Sendable`.
    public static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
