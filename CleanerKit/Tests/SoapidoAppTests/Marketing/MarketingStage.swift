@testable import CleanerKit
import Foundation
import SwiftUI
import UserNotifications
@testable import SoapidoApp

@MainActor
final class MarketingStage {
    let home: URL
    let store: CleanerStore
    let preferences: Preferences
    let applicationIndex: InstalledApplicationIndex
    let updater: AppUpdater

    private init(home: URL, store: CleanerStore, preferences: Preferences, applicationIndex: InstalledApplicationIndex) {
        self.home = home
        self.store = store
        self.preferences = preferences
        self.applicationIndex = applicationIndex
        updater = AppUpdater(controls: SparkleStandIn())
    }

    static func make(workDirectory: URL) async throws -> MarketingStage {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let now = Date()
        DiskMapSurvey.shared.finish(StagedMachine.homeMap(home: home, measuredAt: now))

        let preferences = Preferences(defaults: InMemoryDefaults())
        preferences.answerPersonalFolders(true)
        preferences.chooseUninstallTarget(
            StagedMachine.chosenApplication,
            log: RemovalLog(directory: workDirectory.appendingPathComponent("no-removals"))
        )

        let cleaners = StagedMachine.cleaners(home: home, now: now)
        let staged = StagedMachine.processes(home: home, now: now)
        let processes = staged.map(\.process)
        let store = CleanerStore(
            makeCleaners: { cleaners },
            homeDirectory: home,
            fullDiskAccess: { .granted },
            codeSignature: { .signed },
            listedVolumes: { [StagedMachine.bootVolume] },
            volumeReadings: { [StagedMachine.bootVolumeReading] },
            homeCapacity: { _ in
                HomeVolumeCapacity(
                    availableBytes: StagedMachine.availableBytes,
                    totalBytes: StagedMachine.totalBytes,
                    volumeURL: StagedMachine.bootVolume
                )
            },
            runningProcesses: { processes },
            holderDetails: StagedMachine.holderDetails(of: staged),
            holderCloser: StagedMachine.holderCloser,
            reliefReaders: try StagedMachine.reliefReaders(
                of: staged, logIn: workDirectory.appendingPathComponent("memory-relief.json"), now: now
            ),
            removalLog: try StagedMachine.removalLog(
                in: workDirectory.appendingPathComponent("removals"),
                home: home,
                now: now
            )
        )
        await store.refresh()
        await store.reloadRemovalTotals()
        for item in store.modules.flatMap(\.items) where StagedMachine.handTicked.contains(item.id) {
            store.toggle(item)
        }

        let applications = StagedMachine.installedApplications
        let index = InstalledApplicationIndex(directories: [], scan: { _ in applications })
        await index.refreshIfChanged()

        return MarketingStage(home: home, store: store, preferences: preferences, applicationIndex: index)
    }

    func mainWindow(_ windowState: WindowState, onboarding: OnboardingFlow? = nil) -> some View {
        MainWindowView()
            .environment(store)
            .environment(preferences)
            .environment(windowState)
            .environment(applicationIndex)
            .environment(StagedMachine.gaugeClock())
            .environment(MaintenanceModel(defaults: InMemoryDefaults()))
            .environment(StagedMachine.networkModel(home: home))
            .environment(StagedMachine.growthModel(home: home))
            .environment(onboarding ?? finishedOnboarding())
            .environment(updater)
            .environment(\.systemFacts, { StagedMachine.systemFacts })
            .environment(\.dockerMemory, { throw StagedMachine.DockerNotStaged() })
            .matchingInterfaceDirection()
    }

    func menuPanel() -> some View {
        MenuContentView()
            .environment(store)
            .environment(preferences)
            .environment(WindowState(defaults: InMemoryDefaults()))
            .environment(StagedMachine.gaugeClock())
            .environment(updater)
            .matchingInterfaceDirection()
    }

    func windowState(showing selection: SidebarSelection) -> WindowState {
        let state = WindowState(defaults: InMemoryDefaults())
        state.sidebarSelection = selection
        return state
    }

    func freshOnboarding() -> OnboardingFlow {
        OnboardingFlow(
            preferences: Preferences(defaults: InMemoryDefaults()),
            defaults: InMemoryDefaults(),
            readers: Self.permissionReaders(granted: false)
        )
    }

    private func finishedOnboarding() -> OnboardingFlow {
        let defaults = InMemoryDefaults()
        FirstRunGate(defaults: defaults).acknowledge()
        return OnboardingFlow(preferences: preferences, defaults: defaults, readers: Self.permissionReaders(granted: true))
    }

    private static func permissionReaders(granted: Bool) -> OnboardingReaders {
        OnboardingReaders(
            fullDiskAccess: { granted ? .granted : .notGranted },
            finder: { granted ? .granted : .notAsked },
            askFinder: { granted ? .granted : .notAsked },
            notifications: { granted ? .authorized : .notDetermined }
        )
    }
}
