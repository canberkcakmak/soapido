import CleanerKit
import SwiftUI

struct ApplicationsTabView: View {
    @Environment(Preferences.self) private var preferences
    let onOpenAccess: () -> Void

    var body: some View {
        PanedTabView(
            tab: .applications,
            onOpenAccess: onOpenAccess,
            customModuleID: ScanModule.uninstaller.id
        ) { _ in
            if preferences.isEnabled(.uninstaller) {
                UninstallerPane(onOpenAccess: onOpenAccess)
            } else {
                ContentUnavailableView {
                    Label(L("uninstall.off.title"), systemImage: AppTab.applications.symbolName)
                } description: {
                    Text(L("uninstall.off.detail"))
                } actions: {
                    SettingsLink { Text(L("settings.title")) }
                }
            }
        }
    }
}
