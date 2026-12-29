import Foundation

public struct DockerInfo: Sendable, Equatable, Decodable {
    public let memoryBytes: Int64

    enum CodingKeys: String, CodingKey {
        case memoryBytes = "MemTotal"
    }

    public init(memoryBytes: Int64) {
        self.memoryBytes = memoryBytes
    }
}

/// As `docker stats` counts it: usage minus the reclaimable file cache.
public struct DockerContainerMemory: Sendable, Equatable, Decodable {
    public let usedBytes: Int64

    private enum CodingKeys: String, CodingKey { case memoryStats = "memory_stats" }
    private enum MemoryKeys: String, CodingKey { case usage, stats }
    /// cgroup v2 names it `inactive_file`, v1 `total_inactive_file`.
    private enum StatsKeys: String, CodingKey {
        case inactiveFile = "inactive_file"
        case totalInactiveFile = "total_inactive_file"
    }

    public init(usedBytes: Int64) {
        self.usedBytes = usedBytes
    }

    public init(from decoder: any Decoder) throws {
        let memory = try decoder.container(keyedBy: CodingKeys.self)
            .nestedContainer(keyedBy: MemoryKeys.self, forKey: .memoryStats)
        let usage = try memory.decodeIfPresent(Int64.self, forKey: .usage) ?? 0
        var cache: Int64 = 0
        if memory.contains(.stats) {
            let stats = try memory.nestedContainer(keyedBy: StatsKeys.self, forKey: .stats)
            cache = try stats.decodeIfPresent(Int64.self, forKey: .inactiveFile)
                ?? stats.decodeIfPresent(Int64.self, forKey: .totalInactiveFile)
                ?? 0
        }
        usedBytes = max(0, usage - cache)
    }
}

public struct DockerMemory: Sendable, Equatable {
    public let allocatedBytes: Int64
    public let containersUsedBytes: Int64
    public let runningContainers: Int

    public init(allocatedBytes: Int64, containersUsedBytes: Int64, runningContainers: Int) {
        self.allocatedBytes = allocatedBytes
        self.containersUsedBytes = containersUsedBytes
        self.runningContainers = runningContainers
    }

    /// Asked of the daemon: Docker Desktop's settings live in its group container, and opening that raises a
    /// macOS prompt.
    public static func read(
        resolver: DockerEndpointResolver = DockerEndpointResolver(),
        makeAPI: (DockerEndpoint) -> DockerAPI = { DockerAPI(transport: DockerSocketTransport(socketPath: $0.socketPath)) }
    ) throws -> DockerMemory {
        var api = makeAPI(try resolver.resolve())
        api = api.speaking(try api.ping())
        let allocated = try api.info().memoryBytes
        let running = try api.runningContainers().filter(\.isRunning)
        var used: Int64 = 0
        for container in running {
            do {
                used += try api.memoryStats(ofContainer: container.id).usedBytes
            } catch {
                CleanerLog.measurement.notice(
                    "docker stats skipped \(container.id, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        }
        return DockerMemory(allocatedBytes: allocated, containersUsedBytes: used, runningContainers: running.count)
    }

    public static func current() async throws -> DockerMemory {
        try await Task.detached(priority: .utility) { try read() }.value
    }
}

public enum DockerMemoryAdvice: Sendable, Equatable {
    case restart(excessBytes: Int64)
    case lowerLimit(toGigabytes: Int)
}

extension DockerMemory {
    static let gibibyte: Int64 = 1 << 30
    static let worthwhileSavingGigabytes = 4

    public var configuredGigabytes: Int {
        Int((Double(allocatedBytes) / Double(Self.gibibyte)).rounded(.up))
    }

    public func advice(heldBytes: Int64?) -> [DockerMemoryAdvice] {
        var advice: [DockerMemoryAdvice] = []
        if let heldBytes {
            let excess = heldBytes - containersUsedBytes
            if excess >= 2 * Self.gibibyte, heldBytes >= 2 * containersUsedBytes {
                advice.append(.restart(excessBytes: excess))
            }
        }
        let target = max(4, Int((Double(containersUsedBytes) * 2 / Double(Self.gibibyte)).rounded(.up)))
        if configuredGigabytes - target >= Self.worthwhileSavingGigabytes {
            advice.append(.lowerLimit(toGigabytes: target))
        }
        return advice
    }
}
