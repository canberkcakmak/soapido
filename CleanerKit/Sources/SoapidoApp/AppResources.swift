import AppKit
import CleanerKit

enum AppResources {
    static func image(named name: String) -> NSImage? {
        guard let image = bundle?.image(forResource: name) else {
            CleanerLog.app.error("\(name, privacy: .public) missing from the app's resource bundle")
            return nil
        }
        return image
    }

    private static let bundle = ResourceBundleLocator.locate(
        "CleanerKit_SoapidoApp",
        anchoredTo: Bundle(for: AppBundleAnchor.self)
    )
}

/// `Bundle(for:)` needs a class to name the binary this code was loaded from.
private final class AppBundleAnchor {}
