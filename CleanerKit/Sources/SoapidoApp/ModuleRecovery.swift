import AppKit
import CleanerKit
import Foundation

struct ModuleRecovery {
    let title: String
    let perform: () -> Void

    static func offer(
        forModuleID id: String,
        applicationURL: URL? = DockerDesktop.applicationURL()
    ) -> ModuleRecovery? {
        guard ScanModule(rawValue: id) == .docker, let applicationURL else { return nil }
        return ModuleRecovery(title: L("docker.action.start")) {
            NSWorkspace.shared.openApplication(
                at: applicationURL,
                configuration: NSWorkspace.OpenConfiguration()
            )
        }
    }
}
