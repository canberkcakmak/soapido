import CleanerKit
import SwiftUI

@MainActor
enum PersonalFolderAnswer {
    @discardableResult
    static func record(
        _ scans: Bool,
        in preferences: Preferences,
        requesting access: PersonalFolderAccess = PersonalFolderAccess()
    ) -> Task<Void, Never>? {
        preferences.answerPersonalFolders(scans)
        guard scans else { return nil }
        return Task.detached(priority: .userInitiated) { access.request() }
    }
}
