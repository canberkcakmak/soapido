import Foundation

public enum PermissionStatus: Sendable, Equatable {
    case granted
    case denied
    case notAsked
    case undetermined
}

public struct PermissionEntry: Sendable, Identifiable, Equatable {
    public enum Gate: Sendable, Equatable {
        case fullDiskAccess
        case personalFolder(URL)
    }

    public let gate: Gate
    public let title: String
    public let status: PermissionStatus

    public init(gate: Gate, title: String, status: PermissionStatus) {
        self.gate = gate
        self.title = title
        self.status = status
    }

    public var id: String {
        switch gate {
        case .fullDiskAccess: return "full-disk-access"
        case .personalFolder(let url): return url.path
        }
    }

    public var url: URL? {
        switch gate {
        case .fullDiskAccess: return nil
        case .personalFolder(let url): return url
        }
    }
}

public struct PermissionInventory: Sendable {
    private let home: URL
    private let fileSystem: AccessFileSystem
    private let fullDiskAccess: @Sendable () -> FullDiskAccessStatus
    private let displayName: @Sendable (URL) -> String

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileSystem: AccessFileSystem = .live,
        fullDiskAccess: @escaping @Sendable () -> FullDiskAccessStatus = {
            FullDiskAccessProbe().status()
        },
        displayName: @escaping @Sendable (URL) -> String = PermissionInventory.localizedName
    ) {
        self.home = home
        self.fileSystem = fileSystem
        self.fullDiskAccess = fullDiskAccess
        self.displayName = displayName
    }

    public func entries(personalFoldersOn: Bool) -> [PermissionEntry] {
        let fullDisk = PermissionEntry(
            gate: .fullDiskAccess,
            title: L("permission.full_disk_access"),
            status: Self.status(of: fullDiskAccess())
        )
        let folders = ProtectedFolders.folders(inHome: home).map { folder in
            PermissionEntry(
                gate: .personalFolder(folder),
                title: displayName(folder),
                status: personalFoldersOn ? status(ofFolder: folder) : .notAsked
            )
        }
        return [fullDisk] + folders
    }

    private func status(ofFolder url: URL) -> PermissionStatus {
        guard let code = fileSystem.read(url, true) else { return .granted }
        switch code {
        case EPERM, EACCES: return .denied
        default: return .undetermined
        }
    }

    private static func status(of fullDiskAccess: FullDiskAccessStatus) -> PermissionStatus {
        switch fullDiskAccess {
        case .granted: return .granted
        case .notGranted: return .denied
        case .undetermined: return .undetermined
        }
    }

    public static let localizedName: @Sendable (URL) -> String = { url in
        let name = FileManager.default.displayName(atPath: url.path)
        return name.isEmpty ? url.lastPathComponent : name
    }
}
