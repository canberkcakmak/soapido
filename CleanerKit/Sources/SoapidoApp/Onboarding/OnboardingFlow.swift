import CleanerKit
import SwiftUI
import UserNotifications

struct OnboardingReaders: Sendable {
    var fullDiskAccess: @Sendable () -> FullDiskAccessStatus
    var finder: @Sendable () -> PermissionStatus
    var askFinder: @Sendable () -> PermissionStatus
    var notifications: @Sendable () async -> UNAuthorizationStatus

    static let live = OnboardingReaders(
        fullDiskAccess: { FullDiskAccessProbe().status() },
        finder: { FinderAutomation().status() },
        askFinder: { FinderAutomation().request() },
        notifications: { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    )
}

@MainActor
@Observable
final class OnboardingFlow {
    static let pageKey = "onboarding.page"
    static let grantedPause: Duration = .milliseconds(900)
    static let fullDiskAccessPoll: Duration = .seconds(1)

    private(set) var isActive: Bool
    let resumesSavedPage: Bool
    private(set) var page: OnboardingPage {
        didSet { defaults.set(page.storedValue, forKey: Self.pageKey) }
    }
    private(set) var statuses: [OnboardingPermission: PermissionStatus] = [:]
    private(set) var hasOpenedFullDiskAccess = false
    private(set) var isAsking = false
    @ObservationIgnored var onFinish: (@MainActor () -> Void)?

    private let preferences: Preferences
    private let defaults: UserDefaults
    private let gate: FirstRunGate
    private let readers: OnboardingReaders

    init(
        preferences: Preferences,
        defaults: UserDefaults = .standard,
        readers: OnboardingReaders = .live
    ) {
        self.preferences = preferences
        self.defaults = defaults
        self.readers = readers
        gate = FirstRunGate(defaults: defaults)
        isActive = gate.shouldShow
        let savedPage = defaults.string(forKey: Self.pageKey).flatMap(OnboardingPage.init(storedValue:))
        resumesSavedPage = savedPage != nil
        page = savedPage ?? .welcome
    }

    func status(of permission: OnboardingPermission) -> PermissionStatus {
        statuses[permission] ?? .undetermined
    }

    func isSettled(_ permission: OnboardingPermission) -> Bool {
        status(of: permission) == .granted
            || (permission == .personalFolders && !preferences.isPersonalFoldersQuestionOpen)
    }

    var settled: Set<OnboardingPermission> {
        Set(OnboardingPermission.allCases.filter(isSettled))
    }

    // MARK: Reading

    func refresh() async {
        let readers = readers
        let fullDisk = readers.fullDiskAccess()
        let finder = await Task.detached(priority: .userInitiated) { readers.finder() }.value
        let notifications = await readers.notifications()
        statuses = [
            .fullDiskAccess: fullDisk == .granted ? .granted : .notAsked,
            .personalFolders: personalFoldersStatus,
            .finder: finder,
            .notifications: Self.watchStatus(
                authorization: notifications,
                isWatching: preferences.watchInterval != .off
            ),
        ]
    }

    /// Polled: macOS sends no notification when Full Disk Access is granted.
    func watchFullDiskAccess() async {
        while page == .step(.fullDiskAccess), status(of: .fullDiskAccess) != .granted {
            do {
                try await Task.sleep(for: Self.fullDiskAccessPoll)
            } catch {
                return
            }
            if readers.fullDiskAccess() == .granted { statuses[.fullDiskAccess] = .granted }
        }
    }

    private var personalFoldersStatus: PermissionStatus {
        if preferences.isPersonalFoldersQuestionOpen { return .notAsked }
        return preferences.scansProtectedFolders ? .granted : .denied
    }

    static func watchStatus(authorization: UNAuthorizationStatus, isWatching: Bool) -> PermissionStatus {
        switch authorization {
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return isWatching ? .granted : .notAsked
        case .notDetermined: return .notAsked
        @unknown default: return .undetermined
        }
    }

    // MARK: Moving

    func begin() { page = .overview }

    func startSteps() { page = .following(nil, settled: settled) }

    func open(_ permission: OnboardingPermission) { page = .step(permission) }

    func advance() {
        guard case .step(let permission) = page else { return }
        page = .following(permission, settled: settled)
    }

    func goBack() {
        switch page {
        case .welcome: break
        case .overview: page = .welcome
        case .step(let permission): page = .preceding(permission)
        case .done: page = .overview
        }
    }

    func finish() {
        gate.acknowledge()
        defaults.removeObject(forKey: Self.pageKey)
        isActive = false
        onFinish?()
    }

    private func advanceAfterGrant(from permission: OnboardingPermission) async {
        do {
            try await Task.sleep(for: Self.grantedPause)
        } catch {
            return
        }
        guard page == .step(permission) else { return }
        advance()
    }

    // MARK: Asking

    func openFullDiskAccessSettings() {
        FullDiskAccessSettings.open()
        hasOpenedFullDiskAccess = true
    }

    func answerPersonalFolders(_ scans: Bool) async {
        isAsking = true
        defer { isAsking = false }
        if let asking = PersonalFolderAnswer.record(scans, in: preferences) {
            await asking.value
        }
        statuses[.personalFolders] = personalFoldersStatus
        advance()
    }

    func askFinder() async {
        isAsking = true
        let readers = readers
        let answer = await Task.detached(priority: .userInitiated) { readers.askFinder() }.value
        isAsking = false
        statuses[.finder] = answer
        if answer == .granted { await advanceAfterGrant(from: .finder) }
    }

    func startWatching(
        _ interval: WatchInterval,
        opensAtLogin: Bool,
        loginItem: LoginItemController,
        notifier: WatchNotifying = WatchNotifier()
    ) async {
        isAsking = true
        preferences.watchInterval = interval
        if opensAtLogin, !loginItem.isEnabled { loginItem.setEnabled(true) }
        _ = await notifier.requestPermission()
        await refresh()
        isAsking = false
        if status(of: .notifications) == .granted { await advanceAfterGrant(from: .notifications) }
    }
}
