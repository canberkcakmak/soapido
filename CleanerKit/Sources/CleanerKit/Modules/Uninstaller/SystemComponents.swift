import Foundation

public struct SystemExtensionRecord: Sendable, Equatable {
    public let identifier: String
    public let teamIdentifier: String?
    public let containerPath: String?
    public let state: String?
    public let stagedDirectory: URL?
    public let categories: [String]

    public init(
        identifier: String,
        teamIdentifier: String?,
        containerPath: String?,
        state: String?,
        stagedDirectory: URL?,
        categories: [String]
    ) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
        self.containerPath = containerPath
        self.state = state
        self.stagedDirectory = stagedDirectory
        self.categories = categories
    }

    public var isNetworkExtension: Bool {
        categories.contains { $0.hasSuffix("network_extension") }
    }
}

/// Reads `/Library/SystemExtensions/db.plist`, which is the system's own record and is world-readable.
public enum SystemExtensionDatabase {
    public static func url(systemRoot: URL = URL(fileURLWithPath: "/")) -> URL {
        systemRoot.appendingPathComponent("Library/SystemExtensions/db.plist")
    }

    public static func read(at url: URL) -> [SystemExtensionRecord] {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ) as? [String: Any],
              let extensions = root["extensions"] as? [[String: Any]]
        else { return [] }

        return extensions.compactMap { entry in
            guard let identifier = entry["identifier"] as? String else { return nil }
            return SystemExtensionRecord(
                identifier: identifier,
                teamIdentifier: entry["teamID"] as? String,
                containerPath: (entry["container"] as? [String: Any])?["bundlePath"] as? String,
                state: entry["state"] as? String,
                stagedDirectory: stagedDirectory(from: entry),
                categories: entry["categories"] as? [String] ?? []
            )
        }
    }

    private static func stagedDirectory(from entry: [String: Any]) -> URL? {
        guard let staged = entry["stagedBundleURL"] as? [String: Any],
              let relative = staged["relative"] as? String,
              let url = URL(string: relative), url.isFileURL
        else { return nil }
        return url.deletingLastPathComponent()
    }
}

public struct AudioPlugIn: Sendable, Equatable {
    public let url: URL
    public let bundleID: String?
    public let teamIdentifier: String?

    public init(url: URL, bundleID: String?, teamIdentifier: String?) {
        self.url = url
        self.bundleID = bundleID
        self.teamIdentifier = teamIdentifier
    }
}

public enum AudioPlugInInventory {
    public static func directory(systemRoot: URL = URL(fileURLWithPath: "/")) -> URL {
        systemRoot.appendingPathComponent("Library/Audio/Plug-Ins/HAL")
    }

    public static func plugIns(in directory: URL, readsSignatures: Bool = true) -> [AudioPlugIn] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                AudioPlugIn(
                    url: url,
                    bundleID: ApplicationBundleReader.bundleIdentifier(of: url),
                    teamIdentifier: readsSignatures
                        ? ApplicationSignatureProbe.staticCode(at: url)
                            .flatMap(ApplicationSignatureProbe.teamIdentifier(of:))
                        : nil
                )
            }
    }
}

public enum SystemComponentMatch {
    public static func extensions(
        _ records: [SystemExtensionRecord],
        of application: ApplicationBundle
    ) -> [SystemExtensionRecord] {
        let path = PathIdentity.canonical(application.url)
        return records.filter { record in
            if let container = record.containerPath {
                return PathIdentity.canonical(URL(fileURLWithPath: container)) == path
            }
            guard let team = application.teamIdentifier else { return false }
            return record.teamIdentifier == team
        }
    }

    public static func plugIns(
        _ plugIns: [AudioPlugIn],
        of application: ApplicationBundle
    ) -> [AudioPlugIn] {
        plugIns.filter { plugIn in
            guard let identifier = plugIn.bundleID else { return false }
            if application.claims(identifier: identifier) { return true }
            if let team = application.teamIdentifier, plugIn.teamIdentifier == team { return true }
            guard let maker = InstalledApplications.makerPrefix(of: identifier),
                  let own = application.bundleID.flatMap(InstalledApplications.makerPrefix(of:))
            else { return false }
            return maker == own
        }
    }
}
