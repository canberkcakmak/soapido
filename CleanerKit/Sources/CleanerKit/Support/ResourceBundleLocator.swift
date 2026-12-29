import Foundation

/// Finds a resource bundle in the places a shipped application keeps one.
public enum ResourceBundleLocator {
    public static func locate(_ name: String, anchoredTo anchor: Bundle) -> Bundle? {
        let candidates = candidates(named: name, in: searchDirectories(main: .main, anchor: anchor))
        for candidate in candidates {
            if let bundle = Bundle(url: candidate) { return bundle }
        }

        CleanerLog.app.error(
            """
            resource bundle \(name, privacy: .public).bundle is in none of \
            \(candidates.map(\.path).joined(separator: ", "), privacy: .public)
            """
        )
        return nil
    }

    static func searchDirectories(main: Bundle, anchor: Bundle) -> [URL] {
        var directories = [main.resourceURL, main.bundleURL, anchor.resourceURL, anchor.bundleURL]

        if !isApplication(main), !isApplication(anchor) {
            directories.append(anchor.bundleURL.deletingLastPathComponent())
        }
        return directories.compactMap { $0 }
    }

    private static func isApplication(_ bundle: Bundle) -> Bool {
        bundle.bundleURL.pathExtension == "app"
    }

    static func candidates(named name: String, in directories: [URL]) -> [URL] {
        var seen: Set<String> = []
        return directories
            .map { $0.appendingPathComponent(name).appendingPathExtension("bundle") }
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
}
