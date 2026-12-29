import Foundation

public struct MemoryLoad: Codable, Sendable, Equatable {
    public let usedBytes: Int64
    public let totalBytes: Int64
    public let spilledBytes: Int64

    public init(usedBytes: Int64, totalBytes: Int64, spilledBytes: Int64) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.spilledBytes = spilledBytes
    }

    public var heldBytes: Int64 { usedBytes + spilledBytes }

    public var usedFraction: Double {
        totalBytes > 0 ? min(max(Double(usedBytes) / Double(totalBytes), 0), 1) : 0
    }

    public init(_ reading: MemoryReading) {
        self.init(usedBytes: reading.usedBytes, totalBytes: reading.totalBytes, spilledBytes: reading.swapUsedBytes)
    }

    public static func current() throws -> MemoryLoad {
        MemoryLoad(MemoryReading(
            try MemorySnapshot.current(), installedBytes: Int64(ProcessInfo.processInfo.physicalMemory)
        ))
    }
}

public struct ReliefRecord: Codable, Sendable, Equatable {
    public struct Closed: Codable, Sendable, Equatable {
        public let name: String
        public let bytes: Int64

        public init(name: String, bytes: Int64) {
            self.name = name
            self.bytes = bytes
        }
    }

    public let closed: [Closed]
    public let before: MemoryLoad
    public let after: MemoryLoad
    public let timestamp: Date

    public init(closed: [Closed], before: MemoryLoad, after: MemoryLoad, timestamp: Date) {
        self.closed = closed
        self.before = before
        self.after = after
        self.timestamp = Date(timeIntervalSince1970: timestamp.timeIntervalSince1970.rounded(.down))
    }

    public var freedBytes: Int64 { before.heldBytes - after.heldBytes }

    public var closedBytes: Int64 { closed.reduce(0) { $0 + $1.bytes } }
}

public final class ReliefLog: @unchecked Sendable {
    static let limit = 200

    private let file: URL
    private let lock = NSLock()

    public init(file: URL) {
        self.file = file
    }

    public static let `default` = ReliefLog(
        file: FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.canberkcakmak.soapido/memory-relief.json")
    )

    public func append(_ record: ReliefRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        let kept: [ReliefRecord]
        do {
            kept = try read()
        } catch is DecodingError {
            try setAside()
            kept = []
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(Array((kept + [record]).suffix(Self.limit))).write(to: file, options: .atomic)
    }

    public func records() -> [ReliefRecord] {
        lock.lock()
        defer { lock.unlock() }
        do {
            return try read()
        } catch {
            CleanerLog.memory.error("memory record unreadable: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func read() throws -> [ReliefRecord] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ReliefRecord].self, from: Data(contentsOf: file))
    }

    private func setAside() throws {
        let kept = file.deletingPathExtension().appendingPathExtension("corrupt-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: file, to: kept)
        CleanerLog.memory.error("memory record unreadable, kept aside at \(kept.lastPathComponent, privacy: .public)")
    }
}
