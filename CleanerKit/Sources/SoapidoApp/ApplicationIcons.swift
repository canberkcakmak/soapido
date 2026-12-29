import SwiftUI
import AppKit

@MainActor
enum ApplicationIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundlePath: String) -> NSImage {
        if let icon = cache[bundlePath] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: bundlePath)
        cache[bundlePath] = icon
        return icon
    }
}

struct AppIcon: View {
    let bundlePath: String
    let size: CGFloat

    var body: some View {
        Image(nsImage: ApplicationIcons.icon(for: bundlePath))
            .resizable()
            .frame(width: size, height: size)
    }
}
