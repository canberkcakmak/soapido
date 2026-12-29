import AppKit
import CleanerKit
import SwiftUI

@main
struct SoapidoApp: App {
    @NSApplicationDelegateAdaptor(SoapidoAppDelegate.self) private var appDelegate
    @State private var preferences: Preferences
    @State private var windowState: WindowState
    @State private var store: CleanerStore
    @State private var applicationIndex = InstalledApplicationIndex()
    @State private var gauges = LiveGaugeClock()
    @State private var maintenance = MaintenanceModel()
    @State private var network = NetworkModel()
    @State private var growth: DiskGrowthModel
    @State private var onboarding: OnboardingFlow
    @State private var watch: BackgroundWatch
    /// Created once per process: a second updater would run a second schedule.
    @State private var updater: AppUpdater
    @State private var noticeResponder: NoticeResponder

    init() {
        let preferences = Preferences()
        _preferences = State(initialValue: preferences)
        let store = CleanerStore(
            makeCleaners: { CleanerModules.production(for: preferences) },
            defaults: .standard
        )
        _store = State(initialValue: store)
        let windowState = WindowState()
        _windowState = State(initialValue: windowState)
        let noticeResponder = NoticeResponder(store: store, windowState: windowState)
        noticeResponder.install()
        _noticeResponder = State(initialValue: noticeResponder)
        let onboarding = OnboardingFlow(preferences: preferences)
        _onboarding = State(initialValue: onboarding)
        let growth = DiskGrowthModel()
        _growth = State(initialValue: growth)
        _watch = State(
            initialValue: BackgroundWatch(store: store, preferences: preferences, growth: growth)
        )
        let updater = AppUpdater()
        _updater = State(initialValue: updater)
        updater.startAtLaunch(after: onboarding)
    }

    var body: some Scene {
        Window(Text(verbatim: AppInfo.name), id: MainWindowID.value) {
            MainWindowView()
                .environment(store)
                .environment(preferences)
                .environment(windowState)
                .environment(applicationIndex)
                .environment(gauges)
                .environment(maintenance)
                .environment(network)
                .environment(growth)
                .environment(onboarding)
                .environment(updater)
                .matchingInterfaceDirection()
        }
        // Not `.contentSize`, which would not keep a restored frame.
        .windowResizability(.contentMinSize)
        .defaultSize(width: 980, height: 680)
        .commands { SoapidoCommands(store: store, windowState: windowState, updater: updater) }

        MenuBarExtra {
            MenuContentView()
                .environment(store)
                .environment(preferences)
                .environment(windowState)
                .environment(gauges)
                .environment(updater)
                .matchingInterfaceDirection()
        } label: {
            MenuBarLabel()
                .environment(updater)
                .task { watch.start() }
        }
        .menuBarExtraStyle(.window)

        // The Settings scene adds the Settings menu item and its shortcut.
        Settings {
            SettingsView()
                .environment(store)
                .environment(preferences)
                .environment(windowState)
                .environment(updater)
                .matchingInterfaceDirection()
        }
    }
}

/// Falls back to an SF Symbol: a menu bar item without an image cannot be clicked.
private struct MenuBarLabel: View {
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        Group {
            if let icon = MenuBarMark.image(updateWaiting: updater.waitingVersion != nil) {
                Image(nsImage: icon)
            } else {
                Image(systemName: "internaldrive")
            }
        }
        .installsMainWindowOpener()
    }
}
