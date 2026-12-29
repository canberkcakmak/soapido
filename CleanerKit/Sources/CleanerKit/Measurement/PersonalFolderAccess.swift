import Foundation

public struct PersonalFolderAccess: Sendable {
    public typealias Read = @Sendable (URL) -> Void

    private let home: URL
    private let read: Read

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        read: @escaping Read = PersonalFolderAccess.listDirectory
    ) {
        self.home = homeDirectory
        self.read = read
    }

    /// Listing the directory, because that is what TCC gates.
    public static func listDirectory(_ url: URL) {
        _ = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil,
            options: []
        )
    }

    public func folders() -> [URL] {
        ProtectedFolders.folders(inHome: home)
    }

    public func request() {
        for folder in folders() { read(folder) }
    }
}
