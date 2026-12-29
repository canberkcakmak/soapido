import CleanerKit
import Foundation
import UserNotifications

@MainActor
final class BackgroundWatch {
    private static let tick: Duration = .seconds(600)

    private let store: CleanerStore
    private let preferences: Preferences
    private let notify: any WatchNotifying
    private let now: () -> Date
    private let readings: () -> LiveReadings
    private let growth: DiskGrowthModel?
    private let readDocker: @Sendable () async throws -> DockerMemory

    private var loop: Task<Void, Never>?
    private var shortages: Set<MachineNotice.Kind> = []

    init(
        store: CleanerStore,
        preferences: Preferences,
        growth: DiskGrowthModel? = nil,
        notify: any WatchNotifying = WatchNotifier(),
        now: @escaping () -> Date = Date.init,
        readings: @escaping () -> LiveReadings = BackgroundWatch.liveReadings(),
        readDocker: @escaping @Sendable () async throws -> DockerMemory = { try await DockerMemory.current() }
    ) {
        self.store = store
        self.preferences = preferences
        self.growth = growth
        self.notify = notify
        self.now = now
        self.readings = readings
        self.readDocker = readDocker
    }

    static func liveReadings() -> () -> LiveReadings {
        let sampler = LiveReadingSampler()
        let clock = SuspendingClock()
        return { sampler.sample(at: clock.now) }
    }

    func start() {
        guard loop == nil else { return }
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tick)
                guard let self else { return }
                await self.lookIfDue()
                await self.speakOfShortages()
                if !self.store.isScanning, !self.store.isCleaning { await self.growth?.weighIfDue() }
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func lookIfDue() async {
        let moment = now()
        guard WatchDecision.isDue(
            interval: preferences.watchInterval,
            lastLookedAt: preferences.lastWatchedAt,
            now: moment
        ) else { return }
        guard store.canStartScan, !store.isCleaning, !store.isCleanupPresented else { return }

        await store.refresh()

        let reclaimable = readyBytes
        guard WatchDecision.isWorthSaying(
            reclaimableBytes: reclaimable,
            alreadyReportedBytes: preferences.reportedBytes,
            threshold: preferences.watchThreshold
        ) else {
            preferences.recordWatch(
                at: moment,
                reported: WatchDecision.reportedAfterLooking(
                    reclaimableBytes: reclaimable,
                    alreadyReportedBytes: preferences.reportedBytes,
                    didSay: false
                )
            )
            return
        }

        await notify.say(reclaimableBytes: reclaimable)
        preferences.recordWatch(at: moment, reported: reclaimable)
    }

    func speakOfShortages() async {
        guard preferences.sendsMachineNotices else {
            shortages = []
            return
        }
        let live = readings()
        let memory = live.memory.value
        let isShort = memory.flatMap(PanelAlerts.memoryHeadline) != nil
        if isShort { await store.relief.refresh() }
        let idleBytes = isShort ? store.relief.idleBytes : 0
        let heaviest = isShort && idleBytes == 0 ? await store.memoryHolders(limit: 1).first : nil
        let docker = heaviest?.isDocker == true ? await dockerMemory() : nil
        let moment = now()
        let notices = MachineNotices.current(
            memory: memory,
            disk: live.disk.value,
            heaviest: heaviest,
            docker: docker,
            idleBytes: idleBytes,
            reclaimableBytes: readyBytes,
            now: moment
        )
        for notice in notices where MachineNotices.shouldSay(
            wasActive: shortages.contains(notice.kind),
            lastSaidAt: preferences.lastNotice(of: notice.kind),
            now: moment
        ) {
            await notify.post(notice)
            preferences.recordNotice(notice.kind, at: moment)
        }
        shortages = Set(notices.map(\.kind))
    }

    private var readyBytes: Int64 { store.selectedBytes(inDimension: .disk).bytes }

    private func dockerMemory() async -> DockerMemory? {
        do {
            return try await readDocker()
        } catch {
            CleanerLog.memory.notice("docker memory not read: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

@MainActor
protocol WatchNotifying: Sendable {
    func requestPermission() async -> Bool
    func isPermitted() async -> Bool?
    func say(reclaimableBytes: Int64) async
    func post(_ notice: MachineNotice) async
}

@MainActor
struct WatchNotifier: WatchNotifying {
    func requestPermission() async -> Bool {
        let centre = UNUserNotificationCenter.current()
        do {
            return try await centre.requestAuthorization(options: [.alert, .sound])
        } catch {
            CleanerLog.app.error(
                "notification permission failed: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }

    func isPermitted() async -> Bool? {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: return nil
        case .denied: return false
        case .authorized, .provisional: return true
        @unknown default: return nil
        }
    }

    func say(reclaimableBytes: Int64) async {
        let content = UNMutableNotificationContent()
        content.title = L("watch.notification.title")
        content.body = L("watch.notification.body", reclaimableBytes.formattedBytes)
        await deliver(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func post(_ notice: MachineNotice) async {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.userInfo = NoticeResponder.userInfo(for: notice)
        if notice.restartBundlePath != nil {
            content.categoryIdentifier = NoticeResponder.restartCategory
        }
        await deliver(UNNotificationRequest(identifier: "notice.\(notice.kind.rawValue)", content: content, trigger: nil))
    }

    private func deliver(_ request: UNNotificationRequest) async {
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            CleanerLog.app.error(
                "notification not delivered: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
