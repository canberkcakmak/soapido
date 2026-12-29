import Foundation

public enum SystemSettingsPane: Sendable {
    case fullDiskAccess
    case privacyAndSecurity
    case automation
    case notifications

    public var url: URL {
        switch self {
        case .fullDiskAccess:
            return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
        case .privacyAndSecurity:
            return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!
        case .automation:
            return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")!
        case .notifications:
            let identifier = Bundle.main.bundleIdentifier ?? ""
            return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(identifier)")!
        }
    }

    /// `open` succeeds even for an unknown pane, so the path is shown as well.
    public var displayedPath: String {
        switch self {
        case .fullDiskAccess: return L("access.settings.path.full_disk_access")
        case .privacyAndSecurity: return L("access.settings.path.privacy_security")
        case .automation: return L("access.settings.path.automation")
        case .notifications: return L("access.settings.path.notifications")
        }
    }
}
