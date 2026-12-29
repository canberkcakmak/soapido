import AppKit
import CleanerKit

@MainActor
enum FullDiskAccessSettings {
    static func open() {
        _ = FullDiskAccessProbe().status()
        NSWorkspace.shared.open(SystemSettingsPane.fullDiskAccess.url)
    }
}
