import CoreServices
import Foundation

public struct FinderAutomation: Sendable {
    public typealias Determine = @Sendable (_ askUserIfNeeded: Bool) -> OSStatus

    static let finderBundleIdentifier = "com.apple.finder"

    private let determine: Determine

    public init(determine: @escaping Determine = FinderAutomation.live) {
        self.determine = determine
    }

    public static let live: Determine = { askUserIfNeeded in
        let finder = NSAppleEventDescriptor(bundleIdentifier: finderBundleIdentifier)
        return AEDeterminePermissionToAutomateTarget(
            finder.aeDesc,
            typeWildCard,
            typeWildCard,
            askUserIfNeeded
        )
    }

    public func status() -> PermissionStatus {
        Self.status(of: determine(false))
    }

    public func request() -> PermissionStatus {
        Self.status(of: determine(true))
    }

    static func status(of code: OSStatus) -> PermissionStatus {
        switch code {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        // procNotFound when Finder is not running: nothing is known either way.
        default: return .undetermined
        }
    }
}
