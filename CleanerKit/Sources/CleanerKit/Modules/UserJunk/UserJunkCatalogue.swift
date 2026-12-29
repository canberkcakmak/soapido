import Foundation

public enum JunkGroup {
    public static let trash = "junk.group.trash"
    public static let deviceBackups = "junk.group.backups"
    public static let firmware = "junk.group.firmware"
    public static let mail = "junk.group.mail"
    public static let downloads = "junk.group.downloads"
    public static let installers = "junk.group.installers"
    public static let notes = "junk.group.notes"
}

public struct UserJunkCatalogue: Sendable {
    private let home: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = homeDirectory
    }

    public var mailDownloadsDirectory: URL {
        home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
    }

    public var mailStorageDirectory: URL {
        home.appendingPathComponent("Library/Mail")
    }

    public func locations() -> [CleanupLocation] {
        [
            CleanupLocation(
                id: "junk.mail.downloads",
                groupID: JunkGroup.mail,
                title: L("junk.mail.downloads.title"),
                url: mailDownloadsDirectory,
                sizing: .measured,
                evidence: .certain,
                risk: .off,
                method: .trash,
                reversibility: .trash,
                warning: L("junk.mail.downloads.warning")
            ),
            CleanupLocation(
                id: "junk.mail.storage",
                groupID: JunkGroup.mail,
                title: L("junk.mail.storage.title"),
                url: mailStorageDirectory,
                sizing: .notSized,
                evidence: .certain,
                risk: .info,
                method: .notRemovable(reason: L("junk.mail.storage.reason")),
                reversibility: .none,
                warning: L("junk.mail.storage.warning")
            ),
        ]
    }
}
