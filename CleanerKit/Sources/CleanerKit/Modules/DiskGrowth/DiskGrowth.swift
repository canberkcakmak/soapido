import Foundation

public struct DiskGrowth: Sendable, Equatable {
    public struct Change: Sendable, Equatable, Identifiable {
        public let path: String
        public let bytes: Int64

        public init(path: String, bytes: Int64) {
            self.path = path
            self.bytes = bytes
        }

        public var id: String { path }
    }

    public let since: Date
    public let until: Date
    public let filledBytes: Int64
    public let grown: [Change]
    public let shrunk: [Change]

    public static let notableBytes: Int64 = 500_000_000
    private static let explainedShare = 0.7

    public init(from old: DiskSnapshot, to new: DiskSnapshot) {
        since = old.takenAt
        until = new.takenAt
        filledBytes = old.freeBytes - new.freeBytes

        var changes: [String: Int64] = [:]
        for (path, bytes) in new.folders { changes[path] = bytes }
        for (path, bytes) in old.folders { changes[path, default: 0] -= bytes }
        changes = changes.filter { abs($0.value) >= Self.notableBytes }
        var parts: [String: Set<String>] = [:]
        for path in changes.keys {
            var child = path
            while let parent = Self.parent(of: child) {
                if parts[parent, default: []].insert(child).inserted == false { break }
                child = parent
            }
        }
        func culprits(at path: String, sign: Int64) -> [Change] {
            let own = (changes[path] ?? 0) * sign
            let deeper = (parts[path] ?? []).flatMap { culprits(at: $0, sign: sign) }
            let explained = deeper.reduce(0) { $0 + $1.bytes * sign }
            guard own >= Self.notableBytes, Double(explained) < Double(own) * Self.explainedShare else { return deeper }
            return [Change(path: path, bytes: own * sign)]
        }
        let isLarger: (Change, Change) -> Bool = {
            abs($0.bytes) == abs($1.bytes) ? $0.path < $1.path : abs($0.bytes) > abs($1.bytes)
        }
        grown = culprits(at: "/", sign: 1).sorted(by: isLarger)
        shrunk = culprits(at: "/", sign: -1).sorted(by: isLarger)
    }

    private static func parent(of path: String) -> String? {
        guard path != "/", let slash = path.lastIndex(of: "/") else { return nil }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }
}

public enum GrowthPeriod: String, CaseIterable, Sendable, Identifiable {
    case day, week

    public var id: String { rawValue }

    private var seconds: TimeInterval { self == .day ? 86_400 : 7 * 86_400 }

    public func growth(in snapshots: [DiskSnapshot]) -> DiskGrowth? {
        guard let latest = snapshots.last else { return nil }
        let wanted = latest.takenAt.addingTimeInterval(-seconds)
        let candidates = snapshots.dropLast().filter {
            $0.sawPrivateFolders == latest.sawPrivateFolders
                && abs($0.takenAt.timeIntervalSince(wanted)) <= seconds / 2
        }
        let nearest = candidates.min {
            abs($0.takenAt.timeIntervalSince(wanted)) < abs($1.takenAt.timeIntervalSince(wanted))
        }
        return nearest.map { DiskGrowth(from: $0, to: latest) }
    }
}
