import AppKit
import SwiftUI

extension View {
    func watchesWhileVisible(start: @escaping () -> Void, stop: @escaping () -> Void) -> some View {
        modifier(WatchesWhileVisible(start: start, stop: stop))
    }
}

private struct WatchesWhileVisible: ViewModifier {
    let start: () -> Void
    let stop: () -> Void

    @State private var isOnScreen = false
    @State private var isWindowVisible = true
    @State private var isWatching = false
    @State private var release: Task<Void, Never>?

    private static let hiddenGrace: Duration = .seconds(30)

    func body(content: Content) -> some View {
        content
            .background(WindowVisibilityReader(isVisible: $isWindowVisible))
            .onAppear {
                isOnScreen = true
                update()
            }
            .onDisappear {
                isOnScreen = false
                update()
            }
            .onChange(of: isWindowVisible) { _, _ in update() }
    }

    private func update() {
        release?.cancel()
        release = nil
        if isOnScreen && isWindowVisible {
            guard !isWatching else { return }
            isWatching = true
            start()
        } else if isWatching {
            guard isOnScreen else {
                isWatching = false
                stop()
                return
            }
            release = Task { @MainActor in
                do {
                    try await Task.sleep(for: Self.hiddenGrace)
                } catch {
                    return
                }
                guard isWatching else { return }
                isWatching = false
                stop()
            }
        }
    }
}

/// Reports whether the window is visible: not minimised, covered or on another Space.
private struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> VisibilityView {
        VisibilityView()
    }

    func updateNSView(_ view: VisibilityView, context: Context) {
        view.onChange = { isVisible = $0 }
    }
}

private final class VisibilityView: NSView {
    var onChange: ((Bool) -> Void)?
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let window else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.report() }
        }
        report()
    }

    private func report() {
        guard let window else { return }
        let visible = window.occlusionState.contains(.visible)
        DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
    }
}
