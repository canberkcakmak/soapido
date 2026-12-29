import Foundation

public struct BrowserProfile: Sendable, Equatable {
    public let id: String
    public let name: String
    public let supportURL: URL
    public let cacheURL: URL

    public init(id: String, name: String, supportURL: URL, cacheURL: URL) {
        self.id = id
        self.name = name
        self.supportURL = supportURL
        self.cacheURL = cacheURL
    }
}

/// Finds the profiles of one browser.
public struct BrowserProfileInventory: Sendable {
    public init() {}

    public func profiles(of browser: BrowserDescriptor) -> [BrowserProfile] {
        switch browser.engine {
        case .chromium: return chromiumProfiles(of: browser)
        case .webKit: return webKitProfiles(of: browser)
        case .gecko: return geckoProfiles(of: browser)
        }
    }

    // MARK: - Chromium

    private func chromiumProfiles(of browser: BrowserDescriptor) -> [BrowserProfile] {
        let named = chromiumProfileNames(of: browser)
        var profiles: [BrowserProfile] = []
        var seen: Set<String> = []

        for directory in chromiumProfileDirectories(of: browser) {
            let id = directory.lastPathComponent
            guard seen.insert(id).inserted else { continue }
            profiles.append(
                BrowserProfile(
                    id: id,
                    name: named[id] ?? id,
                    supportURL: directory,
                    cacheURL: browser.cacheDirectory.appendingPathComponent(id)
                )
            )
        }
        return profiles.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private func chromiumProfileDirectories(of browser: BrowserDescriptor) -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: browser.supportDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries.filter { entry in
            FileManager.default.fileExists(
                atPath: entry.appendingPathComponent("Preferences").path
            )
        }
    }

    private func chromiumProfileNames(of browser: BrowserDescriptor) -> [String: String] {
        let url = browser.supportDirectory.appendingPathComponent("Local State")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = root["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: Any] else { return [:] }

        var names: [String: String] = [:]
        for (directory, entry) in cache {
            guard let entry = entry as? [String: Any],
                  let name = entry["name"] as? String,
                  !name.isEmpty else { continue }
            names[directory] = name
        }
        return names
    }

    // MARK: - Safari

    private func webKitProfiles(of browser: BrowserDescriptor) -> [BrowserProfile] {
        guard FileManager.default.fileExists(atPath: browser.supportDirectory.path)
            || browser.containerDirectory.map({
                FileManager.default.fileExists(atPath: $0.path)
            }) == true else { return [] }

        return [
            BrowserProfile(
                id: "Default",
                name: L("browser.profile.default"),
                supportURL: browser.supportDirectory,
                cacheURL: browser.cacheDirectory
            )
        ]
    }

    // MARK: - Firefox

    private func geckoProfiles(of browser: BrowserDescriptor) -> [BrowserProfile] {
        let root = browser.supportDirectory.appendingPathComponent("Profiles")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries
            .filter { entry in
                FileManager.default.fileExists(atPath: entry.appendingPathComponent("prefs.js").path)
            }
            .map { entry in
                let id = entry.lastPathComponent
                return BrowserProfile(
                    id: id,
                    name: Self.geckoProfileName(of: id),
                    supportURL: entry,
                    cacheURL: browser.cacheDirectory
                        .appendingPathComponent("Profiles")
                        .appendingPathComponent(id)
                )
            }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    static func geckoProfileName(of directoryName: String) -> String {
        guard let separator = directoryName.firstIndex(of: "."),
              case let name = String(directoryName[directoryName.index(after: separator)...]),
              !name.isEmpty else { return directoryName }
        return name
    }
}
