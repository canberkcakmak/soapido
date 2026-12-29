import CleanerKit
import SwiftUI

struct RemovalSettingsTab: View {
    @Environment(Preferences.self) private var preferences

    private static func detail(for preference: RemovalPreference) -> String {
        switch preference {
        case .trash: return L("settings.removal.trash.detail")
        case .permanent: return L("settings.removal.permanent.detail")
        }
    }

    var body: some View {
        @Bindable var preferences = preferences

        Form {
            Section {
                Picker(L("settings.removal.title"), selection: $preferences.removalMethod) {
                    ForEach(RemovalPreference.allCases, id: \.self) { preference in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preference.label)
                            Text(Self.detail(for: preference))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .tag(preference)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                Text(L("settings.removal.rows_follow"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if preferences.removalMethod == .permanent {
                    SettingsCallout(tier: .locked, text: L("settings.removal.permanent.warning"))
                }
            } header: {
                Text(L("settings.removal.title"))
            }
            .animation(Brand.settle, value: preferences.removalMethod)

            Section {
                SettingsRescanNotice()
            }
        }
        .formStyle(.grouped)
    }
}
