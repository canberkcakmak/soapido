import Foundation

public enum MediaLibraryCaches {
    /// Whole or up to a dot: `com.apple.Music` matches `com.apple.Music.helper`, not `com.apple.MusicKit`.
    private static let names: Set<String> = [
        "com.apple.Music",
        "com.apple.TV",
        "com.apple.iTunes",
        "com.apple.iTunesCloud",
        "com.apple.itunescloudd",
    ]

    /// The AMP agents differ between macOS releases, so they are matched by prefix.
    private static let prefixes = ["com.apple.AMP", "com.apple.amp."]

    public static func isGated(childNamed name: String) -> Bool {
        if names.contains(name) { return true }
        if names.contains(where: { name.hasPrefix($0 + ".") }) { return true }
        return prefixes.contains(where: name.hasPrefix)
    }

    static func contains(path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard components.count >= 3 else { return false }
        for index in 0...(components.count - 3)
        where components[index] == "Library" && components[index + 1] == "Caches" {
            if isGated(childNamed: String(components[index + 2])) { return true }
        }
        return false
    }
}
