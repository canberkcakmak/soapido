import Foundation

public struct DerivedDataRoot: Sendable, Equatable {
    public enum Source: String, Sendable {
        case xcodeDefault
        case xcodeCustomLocation
        case xcodeBuildMCP

        public var label: String {
            switch self {
            case .xcodeDefault: return "Xcode"
            case .xcodeCustomLocation: return L("deriveddata.source.custom")
            case .xcodeBuildMCP: return "XcodeBuildMCP"
            }
        }
    }

    public let url: URL
    public let source: Source
    public let workspaceName: String?

    public init(url: URL, source: Source, workspaceName: String? = nil) {
        self.url = url
        self.source = source
        self.workspaceName = workspaceName
    }

    public var title: String {
        guard let workspaceName else { return L("deriveddata.title", source.label) }
        return L("deriveddata.title.workspace", workspaceName, source.label)
    }
}

/// Finds every DerivedData tree on the machine.
public struct DerivedDataDiscovery: Sendable {
    private let homeDirectory: URL
    private let readXcodeDefault: @Sendable (String) -> String?

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        readXcodeDefault: @escaping @Sendable (String) -> String? = DerivedDataDiscovery.xcodeDefault
    ) {
        self.homeDirectory = homeDirectory
        self.readXcodeDefault = readXcodeDefault
    }

    public static func xcodeDefault(_ key: String) -> String? {
        UserDefaults(suiteName: "com.apple.dt.Xcode")?.string(forKey: key)
    }

    public func roots() -> [DerivedDataRoot] {
        var found: [DerivedDataRoot] = []
        var seenPaths: Set<String> = []

        func append(_ root: DerivedDataRoot) {
            let key = root.url.resolvingSymlinksInPath().standardized.path
            guard isDirectory(root.url), seenPaths.insert(key).inserted else { return }
            found.append(root)
        }

        if let custom = customLocation() {
            append(DerivedDataRoot(url: custom, source: .xcodeCustomLocation))
        }
        append(DerivedDataRoot(url: defaultLocation, source: .xcodeDefault))
        found.append(contentsOf: buildMCPRoots().filter { root in
            let key = root.url.resolvingSymlinksInPath().standardized.path
            return seenPaths.insert(key).inserted
        })

        return found
    }

    var defaultLocation: URL {
        homeDirectory.appendingPathComponent("Library/Developer/Xcode/DerivedData")
    }

    var buildMCPWorkspacesDirectory: URL {
        homeDirectory.appendingPathComponent("Library/Developer/XcodeBuildMCP/workspaces")
    }

    private func customLocation() -> URL? {
        Self.customLocation(from: readXcodeDefault("IDECustomDerivedDataLocation"))
    }

    /// May be relative to the workspace, and then holds only a fragment.
    static func customLocation(from raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: trimmed)
    }

    private func buildMCPRoots() -> [DerivedDataRoot] {
        let workspaces = (try? FileManager.default.contentsOfDirectory(
            at: buildMCPWorkspacesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        return workspaces
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { workspace in
                let derivedData = workspace.appendingPathComponent("DerivedData")
                guard isDirectory(derivedData) else { return nil }
                return DerivedDataRoot(
                    url: derivedData,
                    source: .xcodeBuildMCP,
                    workspaceName: Self.workspaceName(from: workspace.lastPathComponent)
                )
            }
    }

    static func workspaceName(from directoryName: String) -> String {
        guard let separator = directoryName.lastIndex(of: "-") else { return directoryName }
        let suffix = directoryName[directoryName.index(after: separator)...]
        let isHash = suffix.count == 12 && suffix.allSatisfy(\.isHexDigit)
        guard isHash else { return directoryName }
        return String(directoryName[..<separator])
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
        return isDirectory.boolValue
    }
}
