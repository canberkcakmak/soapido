import SwiftUI

extension View {
    func preparesStore() -> some View {
        modifier(StorePreparation())
    }
}

private struct StorePreparation: ViewModifier {
    @Environment(CleanerStore.self) private var store
    @Environment(Preferences.self) private var preferences

    func body(content: Content) -> some View {
        // No launch scan under the onboarding: its dialogs would open beneath it.
        content.task {
            await store.open(scanning: preferences.scansOnLaunch && !FirstRunGate().shouldShow)
        }
    }
}
