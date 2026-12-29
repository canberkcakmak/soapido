import CleanerKit
import Foundation

enum ScanDuration {
    static func formatted(_ seconds: TimeInterval) -> String {
        // Rounded up, so a short scan does not read as "0 s".
        let whole = seconds > 0 ? max(1, Int(seconds.rounded())) : 0
        guard whole >= 60 else { return L("ui.duration.seconds", whole) }
        return L("ui.duration.minutes", whole / 60, whole % 60)
    }
}
