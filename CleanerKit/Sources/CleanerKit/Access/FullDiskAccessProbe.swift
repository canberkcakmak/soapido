import Foundation

public enum FullDiskAccessStatus: Sendable, Equatable {
    case granted
    case notGranted
    case undetermined
}

/// There is no public API for this (Apple DTS 114452).
public struct FullDiskAccessProbe: Sendable {
    static let probePath = "/Library/Application Support/com.apple.TCC/TCC.db"

    private let fileSystem: AccessFileSystem

    public init(fileSystem: AccessFileSystem = .live) {
        self.fileSystem = fileSystem
    }

    /// Not cached: the permission can be granted while the app runs.
    public func status() -> FullDiskAccessStatus {
        let url = URL(fileURLWithPath: Self.probePath)
        guard let code = fileSystem.read(url, false) else { return .granted }
        switch code {
        case EPERM, EACCES: return .notGranted
        default: return .undetermined
        }
    }
}
