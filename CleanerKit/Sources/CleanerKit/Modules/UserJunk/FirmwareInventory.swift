import Foundation

public struct DeviceFirmware: Sendable, Equatable {
    public let url: URL
    public let device: String?
    public let version: String?
}

public struct FirmwareInventory: Sendable {
    public static let directoryNames = [
        "iPhone Software Updates",
        "iPad Software Updates",
        "iPod Software Updates",
    ]

    private let home: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = homeDirectory
    }

    public var directories: [URL] {
        Self.directoryNames.map { home.appendingPathComponent("Library/iTunes/\($0)") }
    }

    public func images(in directory: URL) -> [DeviceFirmware] {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return children
            .filter { $0.pathExtension.lowercased() == "ipsw" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let parsed = Self.parse(url.deletingPathExtension().lastPathComponent)
                return DeviceFirmware(url: url, device: parsed.device, version: parsed.version)
            }
    }

    static func parse(_ name: String) -> (device: String?, version: String?) {
        let parts = name.split(separator: "_").map(String.init)
        guard let first = parts.first, first.hasPrefix("iP") else { return (nil, nil) }
        let versions = parts.dropFirst().filter { part in
            part.contains(".") && part.allSatisfy { $0.isNumber || $0 == "." }
        }
        return (String(first.prefix { $0.isLetter }), versions.last)
    }
}
