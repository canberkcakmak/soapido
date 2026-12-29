import CleanerKit
import SwiftUI

struct SettingsRescanNotice: View {
    @Environment(CleanerStore.self) private var store

    var body: some View {
        if !store.modules.isEmpty {
            SettingsCallout(tier: .info, text: L("settings.scan.applies_next_scan")) {
                Button(L("ui.rescan")) {
                    store.startRefresh()
                }
                .disabled(!store.canStartScan)
            }
        }
    }
}
