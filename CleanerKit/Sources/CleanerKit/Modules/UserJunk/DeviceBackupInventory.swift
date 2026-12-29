import Foundation

public struct DeviceBackup: Sendable, Equatable {
    public let url: URL
    public let deviceName: String?
    public let productName: String?
    public let productVersion: String?
    public let lastBackupDate: Date?
    public let isEncrypted: Bool?
    public let isFinished: Bool
    public let hasMetadata: Bool
    public let statusURL: URL
    public let statusModificationDate: Date?
}

public struct DeviceBackupInventory: Sendable {
    private let home: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = homeDirectory
    }

    public var directory: URL {
        home.appendingPathComponent("Library/Application Support/MobileSync/Backup")
    }

    public func backups() -> [DeviceBackup] {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )) ?? []

        return children
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map(backup(at:))
    }

    private func backup(at url: URL) -> DeviceBackup {
        let info = plist(at: url.appendingPathComponent("Info.plist"))
        let deviceName = (info?["Display Name"] as? String) ?? (info?["Device Name"] as? String)

        let manifest = plist(at: url.appendingPathComponent("Manifest.plist"))
        let statusURL = url.appendingPathComponent("Status.plist")
        let status = plist(at: statusURL)
        // An unreadable or absent status must not disable the row.
        let snapshotState = status?["SnapshotState"] as? String

        return DeviceBackup(
            url: url,
            deviceName: deviceName,
            productName: info?["Product Name"] as? String,
            productVersion: info?["Product Version"] as? String,
            lastBackupDate: info?["Last Backup Date"] as? Date,
            isEncrypted: manifest?["IsEncrypted"] as? Bool,
            isFinished: snapshotState.map { $0 == "finished" } ?? true,
            hasMetadata: deviceName != nil,
            statusURL: statusURL,
            statusModificationDate: PreconditionCheck.modificationDate(of: statusURL)
        )
    }

    private func plist(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let value = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ) as? [String: Any] else { return nil }
        return value
    }
}
