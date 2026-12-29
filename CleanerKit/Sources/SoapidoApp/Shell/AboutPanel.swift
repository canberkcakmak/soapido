import AppKit
import CleanerKit

enum AboutPanel {
    @MainActor
    static func present(version: AppVersion = .current) {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppInfo.name,
            .applicationVersion: version.displayShortVersion,
            .version: version.displayBuild,
            .credits: credits()
        ])
    }

    private static func credits() -> NSAttributedString {
        NSAttributedString(
            string: L("about.tagline"),
            attributes: [
                .font: NSFont.preferredFont(forTextStyle: .callout),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
    }
}
