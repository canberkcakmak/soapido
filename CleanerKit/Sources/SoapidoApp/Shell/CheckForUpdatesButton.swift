import SwiftUI

/// One button for every place that offers it, so all copies are disabled together.
struct CheckForUpdatesButton<Label: View>: View {
    let updater: AppUpdater
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: { updater.checkForUpdates() }, label: label)
            .disabled(!updater.canCheckForUpdates)
    }
}
