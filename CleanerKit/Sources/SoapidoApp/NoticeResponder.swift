import CleanerKit
import Foundation
import UserNotifications

@MainActor
final class NoticeResponder: NSObject, UNUserNotificationCenterDelegate {
    static let restartCategory = "notice.restart"
    static let restartAction = "notice.restart.app"

    private enum InfoKey {
        static let kind = "kind"
        static let restartBundlePath = "restartBundlePath"
        static let offersRelief = "offersRelief"
    }

    private let store: CleanerStore
    private let windowState: WindowState

    init(store: CleanerStore, windowState: WindowState) {
        self.store = store
        self.windowState = windowState
    }

    func install() {
        let centre = UNUserNotificationCenter.current()
        let restart = UNNotificationAction(identifier: Self.restartAction, title: L("memory.holder.restart"))
        centre.setNotificationCategories([
            UNNotificationCategory(identifier: Self.restartCategory, actions: [restart], intentIdentifiers: [])
        ])
        centre.delegate = self
    }

    static func userInfo(for notice: MachineNotice) -> [String: String] {
        var info = [InfoKey.kind: notice.kind.rawValue]
        info[InfoKey.restartBundlePath] = notice.restartBundlePath
        if notice.offersRelief { info[InfoKey.offersRelief] = "yes" }
        return info
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let kind = (info[InfoKey.kind] as? String).flatMap(MachineNotice.Kind.init(rawValue:))
        let bundlePath = info[InfoKey.restartBundlePath] as? String
        await respond(
            to: response.actionIdentifier,
            kind: kind,
            restartBundlePath: bundlePath,
            offersRelief: info[InfoKey.offersRelief] != nil
        )
    }

    private func respond(
        to action: String, kind: MachineNotice.Kind?, restartBundlePath: String?, offersRelief: Bool
    ) async {
        switch action {
        case UNNotificationDismissActionIdentifier:
            return
        case Self.restartAction:
            guard let restartBundlePath else { return }
            await restart(bundlePath: restartBundlePath)
        default:
            show(kind?.destination ?? .screen(.overview))
            if offersRelief { await store.openRelief() }
        }
    }

    private func restart(bundlePath: String) async {
        guard let holder = await store.readHolders()?.holders.first(where: { $0.bundlePath == bundlePath }) else {
            CleanerLog.memory.notice("restart from a notice: the application is no longer running")
            return
        }
        await store.end(holder, relaunch: true)
        if store.processError != nil {
            show(MachineNotice.Kind.memory.destination)
        }
    }

    private func show(_ destination: WindowDestination) {
        windowState.show(destination)
        MainWindowPresenter.shared.show()
    }
}
