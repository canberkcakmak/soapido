import CleanerKit
import Foundation
import ServiceManagement

protocol LoginItemRegistering: Sendable {
    func status() -> SMAppService.Status
    func register() throws
    func unregister() throws
}

struct SystemLoginItem: LoginItemRegistering {
    func status() -> SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

@MainActor
@Observable
final class LoginItemController {
    private(set) var status: SMAppService.Status
    private(set) var failure: String?

    private let service: LoginItemRegistering

    init(service: LoginItemRegistering = SystemLoginItem()) {
        self.service = service
        self.status = service.status()
    }

    var isEnabled: Bool { status == .enabled }

    func refresh() {
        status = service.status()
    }

    func setEnabled(_ isEnabled: Bool) {
        failure = nil
        do {
            if isEnabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            CleanerLog.app.error(
                "login item change failed: \(error.localizedDescription, privacy: .private)"
            )
            failure = L("settings.login.failed", error.localizedDescription)
        }
        refresh()
    }
}
