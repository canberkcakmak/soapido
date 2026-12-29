import CleanerKit
import SwiftUI

struct AutomaticUpdateChecksSwitch: View {
    enum Arrangement {
        case form
        case card
    }

    var arrangement: Arrangement = .form
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        switch arrangement {
        case .form:
            Toggle(title, isOn: isOn)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .card:
            CardSwitchRow(title: title, detail: detail, isOn: isOn)
        }
    }

    private var title: String {
        L("settings.updates.automatic")
    }

    private var detail: String? {
        updater.feedHost.map { L("settings.updates.detail", AppInfo.name, $0) }
    }

    private var isOn: Binding<Bool> {
        Binding(
            get: { updater.automaticallyChecksForUpdates },
            set: { updater.setAutomaticallyChecksForUpdates($0) }
        )
    }
}

struct AutomaticUpdateInstallsSwitch: View {
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        Toggle(
            L("settings.updates.install"),
            isOn: Binding(
                get: { updater.automaticallyDownloadsUpdates },
                set: { updater.setAutomaticallyDownloadsUpdates($0) }
            )
        )
        .disabled(!updater.canChangeAutomaticInstall)
    }
}
