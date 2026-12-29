import Foundation

public struct ExternalDisk: Sendable, Hashable {
    public let name: String
    public let root: URL

    public init(name: String, root: URL) {
        self.name = name
        self.root = root
    }

    public static func holding(_ url: URL) -> ExternalDisk? {
        let resolved = url.resolvingSymlinksInPath().pathComponents
        guard resolved.count > 2, resolved[1] == "Volumes" else { return nil }
        let root = URL(fileURLWithPath: "/Volumes").appendingPathComponent(resolved[2], isDirectory: true)
        guard root.resolvingSymlinksInPath().path != "/" else { return nil }
        return ExternalDisk(name: resolved[2], root: root)
    }
}
