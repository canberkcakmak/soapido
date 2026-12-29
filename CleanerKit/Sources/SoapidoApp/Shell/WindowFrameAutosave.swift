import AppKit
import SwiftUI

/// Gives the window an AppKit autosave name, so its size and position come back on the next launch.
struct WindowFrameAutosave: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView {
        let view = WindowBindingView()
        view.onWindow = { window in
            let autosaveName = NSWindow.FrameAutosaveName(name)
            // Read first: setting the autosave name overwrites the stored frame.
            window.setFrameUsingName(autosaveName)
            _ = window.setFrameAutosaveName(autosaveName)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The window exists here synchronously; a task would need a @Sendable closure that captures the view.
private final class WindowBindingView: NSView {
    var onWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        onWindow?(window)
    }
}
