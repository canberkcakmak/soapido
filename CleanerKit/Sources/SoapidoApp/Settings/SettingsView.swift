import CleanerKit
import SwiftUI

enum SettingsMetrics {
    static let width: CGFloat = 520
    static let height: CGFloat = 460
}

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label(L("settings.tab.general"), systemImage: "gearshape") }
            ScanSettingsTab()
                .tabItem { Label(L("settings.tab.scan"), systemImage: "magnifyingglass") }
            RemovalSettingsTab()
                .tabItem { Label(L("settings.tab.removal"), systemImage: "trash") }
            LanguageSettingsTab()
                .tabItem { Label(L("settings.tab.language"), systemImage: "globe") }
        }
        .frame(width: SettingsMetrics.width, height: SettingsMetrics.height)
    }
}
