import AppKit
import SwiftUI

@MainActor
enum MarketingRenderer {
    struct Capture {
        let window: NSWindow
        let hostingView: NSView
    }

    enum Chrome {
        case window
        case bare
    }

    static func host<Content: View>(
        _ content: Content,
        size: CGSize?,
        chrome: Chrome,
        appearance: NSAppearance.Name
    ) -> Capture {
        let hostingView = NSHostingView(rootView: content.environment(\.controlActiveState, .key))
        hostingView.sceneBridgingOptions = [.title, .toolbars]
        if chrome == .window { hostingView.sizingOptions = [.minSize] }
        let style: NSWindow.StyleMask = switch chrome {
        case .window: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel]
        case .bare: [.borderless, .nonactivatingPanel]
        }
        let contentSize = size ?? hostingView.fittingSize
        let window = HiddenShotWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.contentView = hostingView
        window.setContentSize(contentSize)
        let screen = NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor }
        window.setFrameOrigin(screen?.frame.origin ?? .zero)
        window.orderFrontRegardless()
        return Capture(window: window, hostingView: hostingView)
    }

    static func settle(for duration: Duration) async {
        let deadline = ContinuousClock.now + duration
        while ContinuousClock.now < deadline {
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return
            }
        }
    }

    static func fitToContent(_ capture: Capture) {
        capture.hostingView.layoutSubtreeIfNeeded()
        capture.window.setContentSize(capture.hostingView.fittingSize)
    }

    static func capture(_ capture: Capture, to url: URL) throws {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let includingWindow: UInt32 = 1 << 3
        let withoutShadow: UInt32 = 1 << 0
        let bestResolution: UInt32 = 1 << 3
        let everyImage = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(everyImage, "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: CreateImage.self)(
                  .null, includingWindow, UInt32(capture.window.windowNumber), withoutShadow | bestResolution
              )?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else {
            throw MarketingRenderError.noImage(window: capture.window.windowNumber)
        }
        try png.write(to: url)
    }

    static func close(_ capture: Capture) {
        capture.window.orderOut(nil)
        capture.window.close()
    }
}

final class HiddenShotWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc(hasKeyAppearance) var hasKeyAppearance: Bool { true }
    @objc(hasMainAppearance) var hasMainAppearance: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

enum MarketingRenderError: Error, CustomStringConvertible {
    case noImage(window: Int)

    var description: String {
        switch self {
        case .noImage(let window): "the window server gave no image of window \(window)"
        }
    }
}
