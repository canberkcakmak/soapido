import Foundation

public enum PrivacyGate {
    public static func prompts(at path: String) -> Bool {
        ProtectedFolders.roots.contains(path) || otherApplicationsData.contains(path)
            || MediaLibraryCaches.contains(path: path)
    }

    private static let otherApplicationsData: Set<String> = {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        return Set(["Containers", "Group Containers"].map { library.appendingPathComponent($0).path })
    }()

    public static func isGated(_ url: URL) -> Bool {
        isGated(path: url.standardized.path)
            || isGated(path: url.resolvingSymlinksInPath().standardized.path)
    }

    private static func isGated(path: String) -> Bool {
        ProtectedFolders.contains(path: path) || MediaLibraryCaches.contains(path: path)
    }

    public static func mayDescend(to candidate: URL, fromRoot root: URL) -> Bool {
        guard isGated(candidate) else { return true }
        return isGated(root) && isWithin(candidate, root: root)
    }

    /// Both the plain and the resolved path must be under the root, so a link cannot point out of it.
    private static func isWithin(_ candidate: URL, root: URL) -> Bool {
        let roots = [root.standardized.path, root.resolvingSymlinksInPath().standardized.path]
        let candidates = [
            candidate.standardized.path,
            candidate.resolvingSymlinksInPath().standardized.path,
        ]
        return candidates.allSatisfy { path in
            roots.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
    }
}
