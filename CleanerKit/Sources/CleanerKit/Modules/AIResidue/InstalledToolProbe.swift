import Foundation

public struct InstalledToolProbe: Sendable {
    public static func executableDirectories(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/")
    ) -> [URL] {
        [
            systemRoot.appendingPathComponent("opt/homebrew/bin"),
            systemRoot.appendingPathComponent("usr/local/bin"),
            systemRoot.appendingPathComponent("usr/bin"),
            systemRoot.appendingPathComponent("bin"),
            systemRoot.appendingPathComponent("opt/local/bin"),
            homeDirectory.appendingPathComponent(".local/bin"),
            homeDirectory.appendingPathComponent("bin"),
            homeDirectory.appendingPathComponent(".bun/bin"),
            homeDirectory.appendingPathComponent(".volta/bin"),
        ]
    }

    public let searchedDirectories: [URL]
    private let applicationNames: Set<String>
    private let bundleIDs: Set<String>
    private let executables: Set<String>
    public let isComplete: Bool

    public init(applicationDirectories: [URL], executableDirectories: [URL]) {
        var names: Set<String> = []
        var identifiers: Set<String> = []
        var programs: Set<String> = []
        var searched: [URL] = []
        var complete = true

        for directory in applicationDirectories {
            switch Self.entries(of: directory) {
            case .missing: continue
            case .refused:
                complete = false
                searched.append(directory)
            case .listed(let urls):
                searched.append(directory)
                for url in urls {
                    if url.pathExtension == "app" {
                        names.insert(url.deletingPathExtension().lastPathComponent)
                        if let identifier = Self.bundleIdentifier(of: url) {
                            identifiers.insert(identifier)
                        }
                        continue
                    }
                    guard case .listed(let nested) = Self.entries(of: url) else { continue }
                    for inner in nested where inner.pathExtension == "app" {
                        names.insert(inner.deletingPathExtension().lastPathComponent)
                        if let identifier = Self.bundleIdentifier(of: inner) {
                            identifiers.insert(identifier)
                        }
                    }
                }
            }
        }

        for directory in executableDirectories {
            switch Self.entries(of: directory) {
            case .missing: continue
            case .refused:
                complete = false
                searched.append(directory)
            case .listed(let urls):
                searched.append(directory)
                for url in urls { programs.insert(url.lastPathComponent) }
            }
        }

        self.applicationNames = names
        self.bundleIDs = identifiers
        self.executables = programs
        self.searchedDirectories = searched
        self.isComplete = complete
    }

    public func presence(of rule: ToolPresenceRule) -> ToolPresence {
        guard rule.isDecidable else { return .undetermined }
        if rule.applicationNames.contains(where: applicationNames.contains) { return .present }
        if rule.bundleIDs.contains(where: bundleIDs.contains) { return .present }
        if rule.executables.contains(where: executables.contains) { return .present }
        return isComplete ? .absent : .undetermined
    }

    private enum Listing {
        case missing
        case refused
        case listed([URL])
    }

    private static func entries(of directory: URL) -> Listing {
        guard FileManager.default.fileExists(atPath: directory.path) else { return .missing }
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        ) else { return .refused }
        return .listed(urls)
    }

    private static func bundleIdentifier(of bundle: URL) -> String? {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let object = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ) as? [String: Any] else { return nil }
        return object["CFBundleIdentifier"] as? String
    }
}
