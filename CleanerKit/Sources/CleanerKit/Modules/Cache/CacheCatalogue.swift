import Foundation

public struct CacheCatalogue: Sendable {
    private let home: URL
    private let systemRoot: URL
    private let removal: RemovalPreference

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/"),
        removal: RemovalPreference = .trash
    ) {
        self.home = homeDirectory
        self.systemRoot = systemRoot
        self.removal = removal
    }

    var xcodeDirectory: URL { home.appendingPathComponent("Library/Developer/Xcode") }
    var userDataDirectory: URL { xcodeDirectory.appendingPathComponent("UserData") }
    public var cachesDirectory: URL { home.appendingPathComponent("Library/Caches") }

    public func locations() -> [CleanupLocation] {
        xcodeLocations() + packageManagerLocations() + systemLocations() + explanatoryLocations()
    }

    // MARK: - Xcode

    private func xcodeLocations() -> [CleanupLocation] {
        [
            CleanupLocation(
                id: "cache.xcode.device-support",
                groupID: CacheGroup.xcode,
                title: L("cache.device_support.title"),
                url: xcodeDirectory.appendingPathComponent("iOS DeviceSupport"),
                sizing: .measured,
                evidence: .certain,
                risk: .on,
                method: removal.method,
                reversibility: removal.reversibility
            ),
            CleanupLocation(
                id: "cache.xcode.products",
                groupID: CacheGroup.xcode,
                title: L("cache.products.title"),
                url: xcodeDirectory.appendingPathComponent("Products"),
                sizing: .measured,
                evidence: .certain,
                risk: .on,
                method: removal.method,
                reversibility: removal.reversibility
            ),
            CleanupLocation(
                id: "cache.xcode.previews-orphan",
                groupID: CacheGroup.xcode,
                title: L("cache.previews_orphan.title"),
                url: userDataDirectory.appendingPathComponent("Previews/Simulator%20Devices"),
                sizing: .measured,
                evidence: .strong,
                risk: .on,
                method: removal.method,
                reversibility: removal.reversibility
            ),
            CleanupLocation(
                id: "cache.xcode.ib-support-orphan",
                groupID: CacheGroup.xcode,
                title: L("cache.ib_orphan.title"),
                url: userDataDirectory.appendingPathComponent("IB%20Support"),
                sizing: .measured,
                evidence: .strong,
                risk: .on,
                method: removal.method,
                reversibility: removal.reversibility
            ),
            CleanupLocation(
                id: "cache.xcode.previews",
                groupID: CacheGroup.xcode,
                title: L("cache.previews.title"),
                url: userDataDirectory.appendingPathComponent("Previews/Simulator Devices"),
                sizing: .measured,
                evidence: .certain,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("cache.previews.warning")
            ),
            CleanupLocation(
                id: "cache.xcode.archives",
                groupID: CacheGroup.xcode,
                title: L("cache.archives.title"),
                url: xcodeDirectory.appendingPathComponent("Archives"),
                sizing: .measured,
                evidence: .certain,
                risk: .locked,
                method: removal.method,
                reversibility: .none,
                warning: L("cache.archives.warning")
            ),
            CleanupLocation(
                id: "cache.xcode.device-logs",
                groupID: CacheGroup.xcode,
                title: L("cache.device_logs.title"),
                url: xcodeDirectory.appendingPathComponent("DeviceLogs"),
                sizing: .measured,
                evidence: .certain,
                risk: .locked,
                method: removal.method,
                reversibility: .none,
                warning: L("cache.device_logs.warning")
            ),
        ]
    }

    // MARK: - Package managers

    var packageManagerFolders: [URL] { packageManagerLocations().compactMap(\.url) }

    /// `~/.cache` is shared, so its children are listed and claimed one by one.
    private func packageManagerLocations() -> [CleanupLocation] {
        let entries: [(id: String, title: String, path: String)] = [
            ("cocoapods", L("cache.cocoapods.title"), "Library/Caches/CocoaPods/Pods"),
            ("npm-cacache", L("cache.npm.title"), ".npm/_cacache"),
            ("npm-npx", L("cache.npx.title"), ".npm/_npx"),
            ("bun", L("cache.bun.title"), ".bun/install/cache"),
            ("gradle-wrapper", L("cache.gradle.title"), ".gradle/wrapper"),
            ("cargo-registry-cache", L("cache.cargo.title"), ".cargo/registry/cache"),
            ("cargo-registry-src", L("cache.cargo_src.title"), ".cargo/registry/src"),
        ]
        let fetchedAgain: [(id: String, title: String, path: String)] = [
            ("gradle-caches", L("cache.gradle_caches.title"), ".gradle/caches"),
            ("pnpm-store", L("cache.pnpm.title"), "Library/pnpm/store"),
        ] + Self.condaRoots.map { ("conda-\($0)", L("cache.conda.title", $0), "\($0)/pkgs") }

        return entries.map { location($0, risk: .on, warning: nil) }
            + fetchedAgain.map { location($0, risk: .off, warning: L("cache.fetched_again.warning")) }
    }

    private static let condaRoots = [".conda", "miniconda3", "miniforge3", "mambaforge", "anaconda3"]

    private func location(
        _ entry: (id: String, title: String, path: String),
        risk: RiskTier,
        warning: String?
    ) -> CleanupLocation {
        CleanupLocation(
            id: "cache.package.\(entry.id)",
            groupID: CacheGroup.packageManagers,
            title: entry.title,
            url: home.appendingPathComponent(entry.path),
            sizing: .measured,
            evidence: .certain,
            risk: risk,
            method: removal.method,
            reversibility: removal.reversibility,
            warning: warning
        )
    }

    // MARK: - System caches and logs

    private func systemLocations() -> [CleanupLocation] {
        [
            CleanupLocation(
                id: "cache.system.logs",
                groupID: CacheGroup.systemCaches,
                title: L("cache.logs.title"),
                url: home.appendingPathComponent("Library/Logs"),
                sizing: .measured,
                evidence: .certain,
                risk: .off,
                method: removal.method,
                reversibility: removal.reversibility,
                warning: L("cache.logs.warning")
            ),
        ]
    }

    // MARK: - Explanatory rows

    private func explanatoryLocations() -> [CleanupLocation] {
        [
            CleanupLocation(
                id: "cache.note.simulator-images",
                groupID: CacheGroup.notes,
                title: L("cache.note.images.title"),
                url: systemRoot.appendingPathComponent("Library/Developer/CoreSimulator/Volumes"),
                sizing: .notSized,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("cache.note.images.reason")),
                reversibility: .none,
                warning: L("cache.note.images.warning"),
                showsWhenMissing: true
            ),
            CleanupLocation(
                id: "cache.note.dyld",
                groupID: CacheGroup.notes,
                title: L("cache.note.dyld.title"),
                url: systemRoot.appendingPathComponent("Library/Developer/CoreSimulator/Caches/dyld"),
                sizing: .measured,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("cache.note.dyld.reason")),
                reversibility: .none,
                warning: L("cache.note.dyld.warning")
            ),
            CleanupLocation(
                id: "cache.note.swiftpm-security",
                groupID: CacheGroup.notes,
                title: L("cache.note.swiftpm.title"),
                url: home.appendingPathComponent("Library/org.swift.swiftpm"),
                sizing: .notSized,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("cache.note.swiftpm.reason")),
                reversibility: .none,
                warning: L("cache.note.swiftpm.warning")
            ),
            CleanupLocation(
                id: "cache.note.user-data-root",
                groupID: CacheGroup.notes,
                title: L("cache.note.userdata.title"),
                url: userDataDirectory,
                sizing: .notSized,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("cache.note.userdata.reason")),
                reversibility: .none,
                warning: L("cache.note.userdata.warning")
            ),
        ]
    }
}
