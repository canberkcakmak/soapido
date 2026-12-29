import AppKit

/// A menu bar app must outlive its last window, and a Dock click must bring the window back.
@MainActor
final class SoapidoAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        MainWindowPresenter.shared.show()
        return true
    }
}
