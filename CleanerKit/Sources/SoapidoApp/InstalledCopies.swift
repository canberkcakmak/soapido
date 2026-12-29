import AppKit
import CleanerKit

@MainActor
enum InstalledCopies {
    static func elsewhere(answeringTo identifier: String, besides target: URL) -> [URL] {
        let own = PathIdentity.location(target)
        return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).filter { url in
            PathIdentity.location(url) != own
                && !url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
                && FileManager.default.fileExists(atPath: url.path)
        }
    }
}
