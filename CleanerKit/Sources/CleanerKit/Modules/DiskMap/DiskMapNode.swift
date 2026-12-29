import Foundation

public struct DiskMapOmission: Sendable, Equatable, Identifiable {
    public enum Reason: Sendable, Equatable {
        case privacyChoice
        case denied(errnoValue: Int32?)
    }

    public let url: URL
    public let reason: Reason

    public init(url: URL, reason: Reason) {
        self.url = url
        self.reason = reason
    }

    public var id: String { url.path }
}

public struct DiskMapNode: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case directory
        case package
        case folded
        case file
        case rest(items: Int)
    }

    public let url: URL?
    public let name: String
    public let allocatedBytes: Int64
    public let kind: Kind
    public let children: [DiskMapNode]
    public let omissions: [DiskMapOmission]
    public let isComplete: Bool

    public init(
        url: URL?,
        name: String,
        allocatedBytes: Int64,
        kind: Kind,
        children: [DiskMapNode] = [],
        omissions: [DiskMapOmission] = [],
        isComplete: Bool = true
    ) {
        self.url = url
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.kind = kind
        self.children = children
        self.omissions = omissions
        self.isComplete = isComplete
    }

    /// Stable across two snapshots of the same walk, so a redraw does not restart every slice's
    /// animation.
    public var id: String { url?.path ?? "rest:\(name)" }

    public var isEnterable: Bool {
        guard case .directory = kind else { return false }
        return !children.isEmpty
    }

    public func child(named name: String) -> DiskMapNode? {
        children.first { $0.name == name }
    }
}
