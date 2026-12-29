import AppKit

@MainActor
final class FrontmostHistory {
    private let workspace: NSWorkspace
    private let startedAt: Date
    private var lastSeen: [String: Date] = [:]
    private var observers: [any NSObjectProtocol] = []

    init(workspace: NSWorkspace = .shared, startedAt: Date = Date()) {
        self.workspace = workspace
        self.startedAt = startedAt
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            observers.append(workspace.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] notification in
                let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let path = application?.bundleURL?.path else { return }
                MainActor.assumeIsolated { self?.lastSeen[path] = Date() }
            })
        }
    }

    func lastInFront(now: Date = Date()) -> [String: Date] {
        var result: [String: Date] = [:]
        for application in workspace.runningApplications where application.activationPolicy == .regular {
            guard let path = application.bundleURL?.path else { continue }
            let seen = application.isActive
                ? now
                : max(lastSeen[path] ?? startedAt, application.launchDate ?? .distantPast)
            result[path] = max(result[path] ?? .distantPast, seen)
        }
        return result
    }
}
