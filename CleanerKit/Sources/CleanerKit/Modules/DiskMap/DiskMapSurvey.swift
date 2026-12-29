import Foundation

public final class DiskMapSurvey: @unchecked Sendable {
    public static let shared = DiskMapSurvey()

    static let keptMaps = 6

    private let lock = NSLock()
    private var measured: [String: DiskMapTree] = [:]
    private var live: DiskMapTree?
    private var walkingURL: URL?
    private var stopRequested = false

    public init() {}

    @discardableResult
    public func start(_ walk: DiskMapWalk) -> Bool {
        guard claimTheWalk(of: walk.root) else { return false }

        Task.detached(priority: .utility) { [self] in
            let tree = walk.run(
                isCancelled: { self.isStopping },
                publish: { self.publish($0) }
            )
            finish(tree)
        }
        return true
    }

    func claimTheWalk(of root: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard walkingURL == nil else { return false }
        walkingURL = root
        stopRequested = false
        live = nil
        return true
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopRequested = walkingURL != nil
    }

    public var isStopping: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopRequested
    }

    public var walkingRoot: URL? {
        lock.lock()
        defer { lock.unlock() }
        return walkingURL
    }

    public func publish(_ tree: DiskMapTree) {
        lock.lock()
        defer { lock.unlock() }
        live = tree
    }

    public func finish(_ tree: DiskMapTree) {
        lock.lock()
        defer { lock.unlock() }
        live = nil
        walkingURL = nil
        stopRequested = false
        measured[PathIdentity.canonical(tree.rootURL)] = tree
        guard measured.count > Self.keptMaps else { return }
        if let oldest = measured.min(by: { $0.value.measuredAt < $1.value.measuredAt }) {
            measured.removeValue(forKey: oldest.key)
        }
    }

    public func map(of root: URL) -> DiskMapTree? {
        let key = PathIdentity.canonical(root)
        lock.lock()
        defer { lock.unlock() }
        if let live, PathIdentity.canonical(live.rootURL) == key { return live }
        return measured[key]
    }
}
