import Foundation

public enum LargeFileGroup {
    public static let duplicates = "large.group.duplicates"
    public static let largest = "large.group.largest"
    public static let old = "large.group.old"
    public static let virtualDisks = "large.group.virtual-disks"
    public static let packages = "large.group.packages"
    public static let notes = "large.group.notes"
}

public struct LargeFileThresholds: Sendable, Equatable {
    public let minimumBytes: Int64
    public let ageWindow: TimeInterval
    public let maximumRows: Int

    public init(minimumBytes: Int64, ageWindow: TimeInterval, maximumRows: Int) {
        self.minimumBytes = minimumBytes
        self.ageWindow = ageWindow
        self.maximumRows = maximumRows
    }

    public static let `default` = LargeFileThresholds(
        minimumBytes: 4 * 1024 * 1024,
        ageWindow: 365 * 24 * 60 * 60,
        maximumRows: 20
    )
}

public struct FileRoot: Sendable, Equatable {
    public let url: URL
    public let isPersonal: Bool

    public init(url: URL, isPersonal: Bool) {
        self.url = url
        self.isPersonal = isPersonal
    }
}

public struct LargeFileCatalogue: Sendable {
    private let home: URL
    private let scansPersonalFolders: Bool

    public init(homeDirectory: URL, scansPersonalFolders: Bool) {
        self.home = homeDirectory
        self.scansPersonalFolders = scansPersonalFolders
    }

    public func roots() -> [FileRoot] {
        var roots = [FileRoot(url: home, isPersonal: false)]
        guard scansPersonalFolders else { return roots }
        for folder in ProtectedFolders.folders(inHome: home) {
            roots.append(FileRoot(url: folder, isPersonal: true))
        }
        return roots
    }

    public func unscannedPersonalFolders() -> [URL] {
        scansPersonalFolders ? [] : ProtectedFolders.folders(inHome: home)
    }

    public func excludedDirectories() -> [URL] {
        [
            home.appendingPathComponent("Library"),
            home.appendingPathComponent(".Trash"),
            home.appendingPathComponent(".cache"),
            AndroidDeviceInventory.folder(inHome: home),
        ] + CacheCatalogue(homeDirectory: home).packageManagerFolders
            + AIResidueCatalogue.claimedPaths(homeDirectory: home)
    }

    static func isToolFolder(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name == ContentAddressedStore.git.rawValue
            || name.hasSuffix(".noindex")
            || ArtifactRule.matches(url)
            || isFlutterDownloads(url)
            || XcodeBuildFolder.lastUse(of: url) != nil
    }

    private static func isFlutterDownloads(_ url: URL) -> Bool {
        url.lastPathComponent == "cache"
            && FileManager.default.fileExists(
                atPath: url.deletingLastPathComponent().appendingPathComponent("flutter.bat").path
            )
    }

    func belongsToAProgram(_ url: URL) -> Bool {
        PathIdentity.canonical(url).hasPrefix(PathIdentity.canonical(home) + "/.")
    }
}
