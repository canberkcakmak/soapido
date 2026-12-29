import Foundation

public enum ProtectedFolders {
    private static let names = ["Documents", "Desktop", "Downloads", "Music", "Pictures", "Movies"]

    public static let roots: Set<String> = paths(under: FileManager.default.homeDirectoryForCurrentUser)

    public static func folders(inHome home: URL) -> [URL] {
        names.map { home.appendingPathComponent($0).standardized }
    }

    private static func paths(under home: URL) -> Set<String> {
        var paths = Set<String>()
        for folder in folders(inHome: home) {
            paths.insert(folder.path)
            paths.insert(folder.resolvingSymlinksInPath().standardized.path)
        }
        return paths
    }

    static func contains(path: String) -> Bool {
        roots.contains { isWithin(path, root: $0) }
    }

    public static func contains(_ url: URL, inHome home: URL) -> Bool {
        root(containing: url, inHome: home) != nil
    }

    public static func root(containing url: URL, inHome home: URL) -> URL? {
        let candidates = spellings(of: url)
        return folders(inHome: home).first { folder in
            spellings(of: folder).contains { root in
                candidates.contains { isWithin($0, root: root) }
            }
        }
    }

    private static func spellings(of url: URL) -> [String] {
        [url.standardized.path, url.resolvingSymlinksInPath().standardized.path]
    }

    private static func isWithin(_ path: String, root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }
}
