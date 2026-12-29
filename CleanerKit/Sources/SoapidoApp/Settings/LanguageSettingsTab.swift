import CleanerKit
import SwiftUI

struct LanguageSettingsTab: View {
    @Environment(Preferences.self) private var preferences
    @State private var relaunchFailure: String?

    var body: some View {
        @Bindable var preferences = preferences

        Form {
            Section {
                Picker(L("settings.language.title"), selection: $preferences.language) {
                    Text(LanguagePreference.system.label).tag(LanguagePreference.system)
                    Divider()
                    ForEach(LanguagePreference.translations) { language in
                        Text(language.label).tag(language)
                    }
                }
                .labelsHidden()

                if preferences.requiresRelaunch {
                    SettingsCallout(tier: .info, text: L("settings.language.restart_required")) {
                        Button(L("settings.language.relaunch")) {
                            AppRelauncher.relaunch { error in
                                relaunchFailure = L(
                                    "settings.language.relaunch_failed",
                                    error.localizedDescription
                                )
                            }
                        }
                    }
                }
                if let failure = relaunchFailure {
                    SettingsCallout(tier: .off, text: failure)
                }
            } header: {
                Text(L("settings.language.title"))
            }
            .animation(Brand.settle, value: preferences.requiresRelaunch)
        }
        .formStyle(.grouped)
    }
}
