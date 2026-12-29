import Foundation

public enum PathIdentity {
    public static func canonical(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardized.path
    }

    public static func location(_ url: URL) -> String {
        url.deletingLastPathComponent()
            .resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent)
            .standardized
            .path
    }

    public static func slug(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        return String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
