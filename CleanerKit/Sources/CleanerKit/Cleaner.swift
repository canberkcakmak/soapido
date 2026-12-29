import Foundation

public enum Availability: Sendable, Equatable {
    case available
    case unavailable(reason: String)
    case needsPermission(name: String)
}

public struct UnreadablePath: Sendable, Equatable {
    public let url: URL
    public let root: URL?
    public let errnoValue: Int32?

    public init(url: URL, root: URL?, errnoValue: Int32?) {
        self.url = url
        self.root = root
        self.errnoValue = errnoValue
    }
}

public struct ScanFailure: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String

    public init(id: String, title: String, detail: String) {
        self.id = id
        self.title = title
        self.detail = detail
    }
}

public struct ScanCount: Sendable, Equatable, Identifiable {
    public let id: String
    public let value: Int

    public init(id: String, value: Int) {
        self.id = id
        self.value = value
    }
}

public struct ScanResult: Sendable {
    public let items: [CleanupItem]
    public let unreadablePaths: [UnreadablePath]
    public let unreadableFileCount: Int
    public let failures: [ScanFailure]
    public let counts: [ScanCount]

    public init(
        items: [CleanupItem],
        unreadablePaths: [UnreadablePath],
        unreadableFileCount: Int,
        failures: [ScanFailure],
        counts: [ScanCount] = []
    ) {
        self.items = items
        self.unreadablePaths = unreadablePaths
        self.unreadableFileCount = unreadableFileCount
        self.failures = failures
        self.counts = counts
    }

    public init(items: [CleanupItem], counts: [ScanCount] = []) {
        self.init(
            items: items,
            unreadablePaths: [],
            unreadableFileCount: 0,
            failures: [],
            counts: counts
        )
    }
}

public struct ScanProgress: Sendable {
    public let subject: String
    public let itemsFound: Int

    public init(subject: String, itemsFound: Int) {
        self.subject = subject
        self.itemsFound = itemsFound
    }
}

public protocol Cleaner: Sendable {
    var joinsDimensionCleanup: Bool { get }

    var id: String { get }
    var title: String { get }
    var dimension: ResourceDimension { get }
    var plannedGroupIDs: [String] { get }
    var measuresAfterScan: Bool { get }

    func probe() async -> Availability
    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult
}

public extension Cleaner {
    public var joinsDimensionCleanup: Bool { true }

    var plannedGroupIDs: [String] { [] }

    var measuresAfterScan: Bool { false }

    func scan() async -> ScanResult {
        await scan(reporting: { _ in })
    }
}
