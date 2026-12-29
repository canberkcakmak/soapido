import AppKit
import CleanerKit
import SwiftUI

enum MainWindowID {
    static let value = "soapido.main"
}

@MainActor
final class MainWindowPresenter {
    typealias Opener = (String) -> Void

    static let shared = MainWindowPresenter()

    private let activate: () -> Void
    private var open: Opener?

    init(activate: @escaping () -> Void = { DockPresence.windowOpened(); NSApp.activate() }) {
        self.activate = activate
    }

    var isInstalled: Bool { open != nil }

    func install(_ open: @escaping Opener) {
        self.open = open
    }

    @discardableResult
    func show() -> Bool {
        activate()
        guard let open else {
            CleanerLog.app.error("the main window scene never installed an opener")
            return false
        }
        open(MainWindowID.value)
        return true
    }
}

extension View {
    func installsMainWindowOpener() -> some View {
        modifier(MainWindowOpenerInstaller())
    }
}

private struct MainWindowOpenerInstaller: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            MainWindowPresenter.shared.install { id in openWindow(id: id) }
        }
    }
}
