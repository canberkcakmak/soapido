import Foundation

public enum BrowserGroup {
    public static let safari = "browser.group.safari"
    public static let chrome = "browser.group.chrome"
    public static let brave = "browser.group.brave"
    public static let edge = "browser.group.edge"
    public static let firefox = "browser.group.firefox"
    public static let notes = "browser.group.notes"
}

public enum BrowserEngine: String, Sendable, Equatable {
    case chromium
    case webKit
    case gecko
}

public struct BrowserDescriptor: Sendable, Equatable {
    public let id: String
    public let groupID: String
    public let engine: BrowserEngine
    public let applicationNames: [String]
    public let supportDirectory: URL
    public let cacheDirectory: URL
    public let containerDirectory: URL?

    public var carriesCryptoWallet: Bool { id == "brave" }

    public var carriesOnDeviceModel: Bool { id == "chrome" || id == "edge" }
}

public struct BrowserCatalogue: Sendable {
    private let home: URL
    private let applicationDirectories: [URL]

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        applicationDirectories: [URL]? = nil
    ) {
        self.home = homeDirectory
        self.applicationDirectories = applicationDirectories ?? [
            URL(fileURLWithPath: "/Applications"),
            homeDirectory.appendingPathComponent("Applications"),
        ]
    }

    public func descriptors() -> [BrowserDescriptor] {
        let support = home.appendingPathComponent("Library/Application Support")
        let caches = home.appendingPathComponent("Library/Caches")
        let safariContainer = home
            .appendingPathComponent("Library/Containers/com.apple.Safari/Data/Library")

        return [
            BrowserDescriptor(
                id: "safari",
                groupID: BrowserGroup.safari,
                engine: .webKit,
                applicationNames: ["Safari"],
                supportDirectory: home.appendingPathComponent("Library/Safari"),
                cacheDirectory: safariContainer.appendingPathComponent("Caches"),
                containerDirectory: safariContainer
            ),
            BrowserDescriptor(
                id: "chrome",
                groupID: BrowserGroup.chrome,
                engine: .chromium,
                applicationNames: ["Google Chrome", "Google Chrome Beta", "Google Chrome Canary"],
                supportDirectory: support.appendingPathComponent("Google/Chrome"),
                cacheDirectory: caches.appendingPathComponent("Google/Chrome"),
                containerDirectory: nil
            ),
            BrowserDescriptor(
                id: "brave",
                groupID: BrowserGroup.brave,
                engine: .chromium,
                applicationNames: ["Brave Browser", "Brave Browser Beta", "Brave Browser Nightly"],
                supportDirectory: support.appendingPathComponent("BraveSoftware/Brave-Browser"),
                cacheDirectory: caches.appendingPathComponent("BraveSoftware/Brave-Browser"),
                containerDirectory: nil
            ),
            BrowserDescriptor(
                id: "edge",
                groupID: BrowserGroup.edge,
                engine: .chromium,
                applicationNames: ["Microsoft Edge", "Microsoft Edge Beta", "Microsoft Edge Dev"],
                supportDirectory: support.appendingPathComponent("Microsoft Edge"),
                cacheDirectory: caches.appendingPathComponent("Microsoft Edge"),
                containerDirectory: nil
            ),
            BrowserDescriptor(
                id: "firefox",
                groupID: BrowserGroup.firefox,
                engine: .gecko,
                applicationNames: ["Firefox", "Firefox Developer Edition", "Firefox Nightly"],
                supportDirectory: support.appendingPathComponent("Firefox"),
                cacheDirectory: caches.appendingPathComponent("Firefox"),
                containerDirectory: nil
            ),
        ]
    }

    public func applicationURL(of browser: BrowserDescriptor) -> URL? {
        for directory in applicationDirectories {
            for name in browser.applicationNames {
                let candidate = directory.appendingPathComponent("\(name).app")
                if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            }
        }
        return nil
    }

    public func present() -> [InstalledBrowser] {
        descriptors().compactMap { descriptor in
            let application = applicationURL(of: descriptor)
            let hasData = FileManager.default.fileExists(atPath: descriptor.supportDirectory.path)
            guard application != nil || hasData else { return nil }
            return InstalledBrowser(descriptor: descriptor, applicationURL: application)
        }
    }
}

public struct InstalledBrowser: Sendable, Equatable {
    public let descriptor: BrowserDescriptor
    public let applicationURL: URL?

    public init(descriptor: BrowserDescriptor, applicationURL: URL?) {
        self.descriptor = descriptor
        self.applicationURL = applicationURL
    }
}
