import Darwin
import Foundation

public enum UninstallGroup {
    public static let application = "uninstall.group.application"
    public static let shared = "uninstall.group.shared"
    public static let system = "uninstall.group.system"
    public static let leftovers = "uninstall.group.leftovers"
    public static let notes = "uninstall.group.notes"
}

public enum ResidueKind: String, Sendable, CaseIterable {
    case data
    case cache
    case preferences
    case savedState
}

public struct ResidueSlot: Sendable {
    public let directory: URL
    public let suffix: String
    public let kind: ResidueKind

    public init(directory: URL, suffix: String = "", kind: ResidueKind) {
        self.directory = directory
        self.suffix = suffix
        self.kind = kind
    }

    public func url(for identifier: String) -> URL {
        directory.appendingPathComponent(identifier + suffix)
    }
}

public struct UninstallerCatalogue: Sendable {
    private let home: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = homeDirectory
    }

    private func library(_ path: String) -> URL {
        home.appendingPathComponent("Library/" + path)
    }

    public var applicationSupport: URL { library("Application Support") }
    public var caches: URL { library("Caches") }
    public var preferences: URL { library("Preferences") }
    public var byHostPreferences: URL { library("Preferences/ByHost") }
    public var containers: URL { library("Containers") }
    public var groupContainers: URL { library("Group Containers") }
    public var logs: URL { library("Logs") }

    public var identifierSlots: [ResidueSlot] {
        [
            ResidueSlot(directory: applicationSupport, kind: .data),
            ResidueSlot(directory: caches, kind: .cache),
            ResidueSlot(directory: library("Application Scripts"), kind: .data),
            ResidueSlot(directory: library("HTTPStorages"), kind: .cache),
            ResidueSlot(directory: library("HTTPStorages"), suffix: ".binarycookies", kind: .cache),
            ResidueSlot(directory: library("WebKit"), kind: .data),
            ResidueSlot(directory: library("Cookies"), suffix: ".binarycookies", kind: .data),
            ResidueSlot(
                directory: library("Saved Application State"),
                suffix: ".savedState",
                kind: .savedState
            ),
            ResidueSlot(directory: preferences, suffix: ".plist", kind: .preferences),
        ]
    }

    public var sweptDirectories: [ResidueSlot] {
        [
            ResidueSlot(directory: applicationSupport, kind: .data),
            ResidueSlot(directory: library("HTTPStorages"), kind: .cache),
            ResidueSlot(directory: library("WebKit"), kind: .data),
        ]
    }

    public var namedSlots: [ResidueSlot] {
        [ResidueSlot(directory: applicationSupport, kind: .data)]
    }

    public var ownedByTheCacheModule: [URL] { [caches, logs] }

    public func containerURL(for identifier: String) -> URL {
        containers.appendingPathComponent(identifier)
    }

    public func groupContainerURL(for group: String) -> URL {
        groupContainers.appendingPathComponent(group)
    }

    public func launchdDirectories(systemRoot: URL = URL(fileURLWithPath: "/")) -> [(url: URL, domain: LaunchdDomain)] {
        [
            (library("LaunchAgents"), .gui),
            (systemRoot.appendingPathComponent("Library/LaunchAgents"), .system),
            (systemRoot.appendingPathComponent("Library/LaunchDaemons"), .system),
        ]
    }

    public func privilegedHelperTools(systemRoot: URL = URL(fileURLWithPath: "/")) -> URL {
        systemRoot.appendingPathComponent("Library/PrivilegedHelperTools")
    }

    public func dotDirectories() -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: home,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return [] }
        return entries
            .filter { url in
                guard url.lastPathComponent.hasPrefix("."), url.lastPathComponent.count > 1 else {
                    return false
                }
                var status = stat()
                guard lstat(url.path, &status) == 0 else { return false }
                return (status.st_mode & S_IFMT) == S_IFDIR
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
