import AppKit
import CleanerKit
import Foundation

@MainActor
enum AppRelauncher {
    static func relaunch(onFailure: @escaping @MainActor (Error) -> Void) {
        UserDefaults.standard.synchronize()

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true

        NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL,
            configuration: configuration
        ) { _, error in
            Task { @MainActor in
                if let error {
                    CleanerLog.app.error(
                        "relaunch failed: \(error.localizedDescription, privacy: .private)"
                    )
                    onFailure(error)
                    return
                }
                NSApp.terminate(nil)
            }
        }
    }
}
