import Foundation

public struct StaleDownload: Sendable, Equatable {
    public let url: URL
    public let ageDays: Int
    public let usedModificationDate: Bool
}

public struct DownloadsInventory: Sendable {
    public static let staleAge: TimeInterval = 30 * 24 * 60 * 60
    public static let maximumRows = 20

    public typealias DateReader = @Sendable (URL) -> (added: Date?, modified: Date?)

    private let directory: URL
    private let now: @Sendable () -> Date
    private let readDates: DateReader

    public init(
        downloadsDirectory: URL,
        now: @escaping @Sendable () -> Date = Date.init,
        readDates: @escaping DateReader = DownloadsInventory.resourceDates
    ) {
        self.directory = downloadsDirectory
        self.now = now
        self.readDates = readDates
    }

    public static func resourceDates(of url: URL) -> (added: Date?, modified: Date?) {
        let values = try? url.resourceValues(
            forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey]
        )
        return (values?.addedToDirectoryDate, values?.contentModificationDate)
    }

    public var downloadsDirectory: URL { directory }

    static func age(
        addedDate: Date?,
        modifiedDate: Date?,
        now: Date
    ) -> (interval: TimeInterval, usedModificationDate: Bool)? {
        if let addedDate {
            return (now.timeIntervalSince(addedDate), false)
        }
        if let modifiedDate {
            return (now.timeIntervalSince(modifiedDate), true)
        }
        return nil
    }

    public static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]

    public func installers() -> [URL] {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return children
            .filter { Self.installerExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public func staleEntries() -> [StaleDownload] {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey]
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )) ?? []

        let reference = now()
        return children
            .compactMap { url -> (url: URL, interval: TimeInterval, usedModified: Bool)? in
                let dates = readDates(url)
                guard let age = Self.age(
                    addedDate: dates.added,
                    modifiedDate: dates.modified,
                    now: reference
                ), age.interval >= Self.staleAge else { return nil }
                return (url, age.interval, age.usedModificationDate)
            }
            .sorted { $0.interval > $1.interval }
            .map {
                StaleDownload(
                    url: $0.url,
                    ageDays: Int($0.interval / (24 * 60 * 60)),
                    usedModificationDate: $0.usedModified
                )
            }
    }
}
