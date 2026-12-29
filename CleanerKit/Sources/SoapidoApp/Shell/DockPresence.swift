import AppKit

@MainActor
enum DockPresence {
    static func windowOpened() {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
    }

    static func windowClosed() {
        NSApp.setActivationPolicy(.accessory)
    }
}
