import Foundation

public struct AccessReport: Sendable, Equatable {
    public let fullDiskAccess: FullDiskAccessStatus
    public let codeSignature: CodeSignatureStatus
    public let obstacles: [AccessObstacle]
    public let unreadableFileCount: Int
    public let isTruncated: Bool

    public init(
        fullDiskAccess: FullDiskAccessStatus,
        codeSignature: CodeSignatureStatus,
        obstacles: [AccessObstacle],
        unreadableFileCount: Int,
        isTruncated: Bool
    ) {
        self.fullDiskAccess = fullDiskAccess
        self.codeSignature = codeSignature
        self.obstacles = obstacles
        self.unreadableFileCount = unreadableFileCount
        self.isTruncated = isTruncated
    }

    public static let clear = AccessReport(
        fullDiskAccess: .undetermined,
        codeSignature: .undetermined,
        obstacles: [],
        unreadableFileCount: 0,
        isTruncated: false
    )

    public var isEmpty: Bool { obstacles.isEmpty }

    public func obstacles(of kind: AccessObstacle.Kind) -> [AccessObstacle] {
        obstacles.filter { $0.kind == kind }
    }

    public var fullDiskAccessWouldHelp: Bool {
        fullDiskAccess == .notGranted && !obstacles(of: .privacyControl).isEmpty
    }
}
