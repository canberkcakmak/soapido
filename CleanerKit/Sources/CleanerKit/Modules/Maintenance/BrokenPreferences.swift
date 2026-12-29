import Foundation

public struct BrokenPreferences: Sendable {
    public static let settledFor: TimeInterval = 60

    private let directory: URL
    private let now: @Sendable () -> Date

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.directory = homeDirectory.appendingPathComponent("Library/Preferences")
        self.now = now
    }

    public func find() -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )) ?? []
        let cutoff = now().addingTimeInterval(-Self.settledFor)
        return children
            .filter { $0.pathExtension == "plist" && !$0.lastPathComponent.hasPrefix("com.apple.") }
            .filter { url in
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      (values.contentModificationDate ?? .distantPast) < cutoff
                else { return false }
                return !Self.parses(url)
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func parses(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return true }
        guard !data.isEmpty else { return true }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) != nil
    }
}
