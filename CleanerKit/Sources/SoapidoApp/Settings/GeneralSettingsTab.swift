import CleanerKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsTab: View {
    @Environment(Preferences.self) private var preferences
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    @State private var loginItem = LoginItemController()
    @State private var isPermitted: Bool?
    private let notifier = WatchNotifier()

    private struct NeverTouched: Identifiable {
        let id: String
        let text: String
    }

    private var neverTouched: [NeverTouched] { [
        NeverTouched(id: "icloud", text: L("settings.never.icloud")),
        NeverTouched(id: "containers", text: L("settings.never.containers")),
        NeverTouched(id: "languages", text: L("settings.never.languages")),
        NeverTouched(id: "projects", text: L("settings.never.projects")),
        NeverTouched(id: "ram", text: L("settings.never.ram")),
        NeverTouched(id: "consent", text: L("settings.never.consent"))
    ] }

    var body: some View {
        @Bindable var preferences = preferences

        Form {
            Section {
                Toggle(
                    L("settings.login.title"),
                    isOn: Binding(
                        get: { loginItem.isEnabled },
                        set: { loginItem.setEnabled($0) }
                    )
                )
                Text(L("settings.login.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if loginItem.status == .requiresApproval {
                    SettingsCallout(tier: .off, text: L("settings.login.requires_approval")) {
                        Button(L("settings.login.open_system_settings")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    }
                }
                if let failure = loginItem.failure {
                    SettingsCallout(tier: .off, text: failure)
                }

                Toggle(L("settings.launch_scan.title"), isOn: $preferences.scansOnLaunch)
                Text(L("settings.launch_scan.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                AutomaticUpdateChecksSwitch()
                AutomaticUpdateInstallsSwitch()
            } header: {
                Text(L("settings.updates.title"))
            }

            Section {
                Toggle(L("settings.notices.title"), isOn: Binding(
                    get: { preferences.sendsMachineNotices },
                    set: { isOn in
                        preferences.sendsMachineNotices = isOn
                        if isOn { askPermission() }
                    }
                ))
                Text(L("settings.notices.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Picker(L("settings.watch.interval"), selection: Binding(
                    get: { preferences.watchInterval },
                    set: { interval in
                        preferences.watchInterval = interval
                        if interval != .off { askPermission() }
                    }
                )) {
                    ForEach(WatchInterval.allCases) { interval in
                        Text(interval.label).tag(interval)
                    }
                }

                if preferences.watchInterval != .off {
                    Picker(L("settings.watch.threshold"), selection: Binding(
                        get: { preferences.watchThreshold },
                        set: { preferences.watchThreshold = $0 }
                    )) {
                        ForEach(WatchThreshold.allCases) { threshold in
                            Text(threshold.bytes.formattedBytes).tag(threshold)
                        }
                    }
                }

                if speaks {
                    Text(L("settings.watch.only_while_running"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    switch isPermitted {
                    case .some(false):
                        SettingsCallout(tier: .off, text: L("settings.watch.no_permission"))
                    case .none:
                        SettingsCallout(tier: .off, text: L("settings.notices.not_asked")) {
                            Button(L("settings.notices.ask")) { askPermission() }
                        }
                    case .some(true):
                        EmptyView()
                    }
                }
            } header: {
                Text(L("settings.watch.title"))
            }

            Section {
                Text(L("settings.support.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ReportProblemButton(store: store, windowState: windowState)
            } header: {
                Text(L("settings.support.title"))
            }

            Section {
                ForEach(neverTouched) { entry in
                    Label(entry.text, systemImage: "xmark.circle")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text(L("settings.never.title"))
            }
        }
        .formStyle(.grouped)
        .task {
            loginItem.refresh()
            isPermitted = await notifier.isPermitted()
        }
    }

    private var speaks: Bool {
        preferences.sendsMachineNotices || preferences.watchInterval != .off
    }

    private func askPermission() {
        Task { isPermitted = await notifier.requestPermission() }
    }
}
