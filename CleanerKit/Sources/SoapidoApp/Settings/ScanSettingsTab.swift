import CleanerKit
import SwiftUI

struct ScanSettingsTab: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences

        Form {
            Section {
                ForEach(ScanModule.allCases) { module in
                    Toggle(isOn: Binding(
                        get: { preferences.isEnabled(module) },
                        set: { preferences.setEnabled($0, for: module) }
                    )) {
                        Label(module.title, systemImage: module.symbolName)
                    }
                }
                if preferences.disabledModules.count == ScanModule.allCases.count {
                    SettingsCallout(tier: .off, text: L("settings.scan.modules.none"))
                }
            } header: {
                Text(L("settings.scan.modules.title"))
            }

            Section {
                Toggle(L("settings.scan.protected.toggle"), isOn: Binding(
                    get: { preferences.scansProtectedFolders },
                    set: { PersonalFolderAnswer.record($0, in: preferences) }
                ))
                Text(L("settings.scan.protected.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if preferences.scansProtectedFolders {
                    SettingsCallout(tier: .off, text: L("settings.scan.protected.caution"))
                }
            } header: {
                Text(L("settings.scan.protected.title"))
            }
            .animation(Brand.settle, value: preferences.scansProtectedFolders)

            Section {
                Toggle(L("settings.scan.external.toggle"), isOn: $preferences.scansExternalDisks)
                Text(L("settings.scan.external.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text(L("settings.scan.external.title"))
            }

            Section {
                Picker(L("settings.scan.stale.title"), selection: $preferences.staleTemporaryDays) {
                    ForEach(Preferences.staleTemporaryDayOptions, id: \.self) { option in
                        Text(DurationText.days(Double(option) * 24 * 60 * 60)).tag(option)
                    }
                }
                Text(L("settings.scan.stale.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if preferences.staleTemporaryDays < Preferences.defaultStaleTemporaryDays {
                    SettingsCallout(tier: .off, text: L("settings.scan.stale.caution"))
                }
            }
            .animation(Brand.settle, value: preferences.staleTemporaryDays)

            Section {
                Picker(L("settings.scan.active.title"), selection: $preferences.activeTemporaryHours) {
                    ForEach(Preferences.activeTemporaryHourOptions, id: \.self) { option in
                        Text(DurationText.hours(Double(option) * 60 * 60)).tag(option)
                    }
                }
                Text(L("settings.scan.active.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                SettingsRescanNotice()
            }
        }
        .formStyle(.grouped)
    }
}
