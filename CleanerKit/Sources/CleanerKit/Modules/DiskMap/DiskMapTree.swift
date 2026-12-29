import Foundation

public struct DiskMapTree: Sendable, Equatable {
    public let root: DiskMapNode
    public let rootURL: URL
    public let isComplete: Bool
    public let currentURL: URL?
    public let filesCounted: Int
    public let countedOnceFiles: Int
    public let datalessFiles: Int
    public let unreadableCount: Int
    public let omissions: [DiskMapOmission]
    public let measuredAt: Date

    public init(
        root: DiskMapNode,
        rootURL: URL,
        isComplete: Bool,
        currentURL: URL? = nil,
        filesCounted: Int = 0,
        countedOnceFiles: Int = 0,
        datalessFiles: Int = 0,
        unreadableCount: Int = 0,
        omissions: [DiskMapOmission] = [],
        measuredAt: Date = Date()
    ) {
        self.root = root
        self.rootURL = rootURL
        self.isComplete = isComplete
        self.currentURL = currentURL
        self.filesCounted = filesCounted
        self.countedOnceFiles = countedOnceFiles
        self.datalessFiles = datalessFiles
        self.unreadableCount = unreadableCount
        self.omissions = omissions
        self.measuredAt = measuredAt
    }

    public var allocatedBytes: Int64 { root.allocatedBytes }

    public func resolving(_ names: [String]) -> (node: DiskMapNode, names: [String]) {
        var node = root
        var reached: [String] = []
        for name in names {
            guard let child = node.child(named: name) else { break }
            node = child
            reached.append(name)
        }
        return (node, reached)
    }
}
