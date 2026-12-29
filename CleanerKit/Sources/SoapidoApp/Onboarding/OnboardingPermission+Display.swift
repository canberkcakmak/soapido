import CleanerKit
import SwiftUI

extension OnboardingPermission {
    var symbolName: String {
        switch self {
        case .fullDiskAccess: return "internaldrive"
        case .personalFolders: return "folder"
        case .finder: return "trash"
        case .notifications: return "bell.badge"
        }
    }

    var title: String {
        switch self {
        case .fullDiskAccess: return L("permission.full_disk_access")
        case .personalFolders: return L("permission.personal_folders")
        case .finder: return L("onboarding.finder.title")
        case .notifications: return L("onboarding.notifications.title")
        }
    }

    var summary: String {
        switch self {
        case .fullDiskAccess: return L("onboarding.fda.summary")
        case .personalFolders: return L("onboarding.folders.summary")
        case .finder: return L("onboarding.finder.summary")
        case .notifications: return L("onboarding.notifications.summary")
        }
    }

    var tag: String {
        switch self {
        case .fullDiskAccess: return L("onboarding.tag.recommended")
        case .personalFolders: return L("onboarding.tag.choice")
        case .finder, .notifications: return L("onboarding.tag.optional")
        }
    }

    func word(for status: PermissionStatus) -> String {
        switch (self, status) {
        case (.personalFolders, .granted), (.notifications, .granted): return L("onboarding.status.on")
        case (.personalFolders, .denied): return L("onboarding.status.off")
        case (_, .granted): return L("permission.status.granted")
        case (_, .denied): return L("permission.status.denied")
        case (_, .notAsked), (_, .undetermined): return tag
        }
    }
}
