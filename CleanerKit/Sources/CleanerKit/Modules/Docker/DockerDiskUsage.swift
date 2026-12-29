import Foundation

public struct DockerImageUsage: Sendable, Equatable, Decodable {
    public let id: String
    public let repoTags: [String]
    public let bytes: Int64
    public let sharedBytes: Int64
    public let containerCount: Int
    public let labels: [String: String]

    public var uniqueBytes: Int64 { max(0, bytes - sharedBytes) }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case repoTags = "RepoTags"
        case size = "Size"
        case sharedSize = "SharedSize"
        case containers = "Containers"
        case labels = "Labels"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        repoTags = try container.decodeIfPresent([String].self, forKey: .repoTags) ?? []
        bytes = try container.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        // -1 is the daemon's "not computed", which is not a size.
        sharedBytes = max(0, try container.decodeIfPresent(Int64.self, forKey: .sharedSize) ?? 0)
        containerCount = max(0, try container.decodeIfPresent(Int.self, forKey: .containers) ?? 0)
        labels = try container.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
    }

    public init(
        id: String,
        repoTags: [String],
        bytes: Int64,
        sharedBytes: Int64,
        containerCount: Int,
        labels: [String: String] = [:]
    ) {
        self.id = id
        self.repoTags = repoTags
        self.bytes = bytes
        self.sharedBytes = sharedBytes
        self.containerCount = containerCount
        self.labels = labels
    }
}

public struct DockerMount: Sendable, Equatable, Decodable {
    public let type: String
    public let name: String?
    public let destination: String

    enum CodingKeys: String, CodingKey {
        case type = "Type"
        case name = "Name"
        case destination = "Destination"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name)
        destination = try container.decodeIfPresent(String.self, forKey: .destination) ?? ""
    }

    public init(type: String, name: String?, destination: String) {
        self.type = type
        self.name = name
        self.destination = destination
    }

    public var isVolume: Bool { type == "volume" }
}

public struct DockerContainerUsage: Sendable, Equatable, Decodable {
    public let id: String
    public let names: [String]
    public let imageReference: String
    public let imageID: String
    public let state: String
    public let status: String
    public let writableBytes: Int64
    public let mounts: [DockerMount]
    public let labels: [String: String]

    public var isRunning: Bool { state == "running" || state == "restarting" }

    public var displayName: String {
        let first = names.first ?? id
        return first.hasPrefix("/") ? String(first.dropFirst()) : first
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case names = "Names"
        case image = "Image"
        case imageID = "ImageID"
        case state = "State"
        case status = "Status"
        case sizeRw = "SizeRw"
        case mounts = "Mounts"
        case labels = "Labels"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        names = try container.decodeIfPresent([String].self, forKey: .names) ?? []
        imageReference = try container.decodeIfPresent(String.self, forKey: .image) ?? ""
        imageID = try container.decodeIfPresent(String.self, forKey: .imageID) ?? ""
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        writableBytes = max(0, try container.decodeIfPresent(Int64.self, forKey: .sizeRw) ?? 0)
        mounts = try container.decodeIfPresent([DockerMount].self, forKey: .mounts) ?? []
        labels = try container.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
    }

    public init(
        id: String,
        names: [String],
        imageReference: String,
        imageID: String,
        state: String,
        status: String,
        writableBytes: Int64,
        mounts: [DockerMount] = [],
        labels: [String: String] = [:]
    ) {
        self.id = id
        self.names = names
        self.imageReference = imageReference
        self.imageID = imageID
        self.state = state
        self.status = status
        self.writableBytes = writableBytes
        self.mounts = mounts
        self.labels = labels
    }
}

public struct DockerVolumeUsage: Sendable, Equatable, Decodable {
    public let name: String
    public let labels: [String: String]
    /// Nil when the daemon did not compute it; it writes -1 for that.
    public let bytes: Int64?
    public let referenceCount: Int?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case labels = "Labels"
        case usageData = "UsageData"
    }

    private struct RawUsage: Decodable {
        let size: Int64?
        let refCount: Int?

        enum CodingKeys: String, CodingKey {
            case size = "Size"
            case refCount = "RefCount"
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        labels = try container.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
        let usage = try container.decodeIfPresent(RawUsage.self, forKey: .usageData)
        bytes = usage?.size.flatMap { $0 < 0 ? nil : $0 }
        referenceCount = usage?.refCount.flatMap { $0 < 0 ? nil : $0 }
    }

    public init(
        name: String,
        labels: [String: String] = [:],
        bytes: Int64?,
        referenceCount: Int?
    ) {
        self.name = name
        self.labels = labels
        self.bytes = bytes
        self.referenceCount = referenceCount
    }
}

public struct DockerBuildCacheRecord: Sendable, Equatable, Decodable {
    public let id: String
    public let bytes: Int64
    public let isInUse: Bool
    public let isShared: Bool

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case size = "Size"
        case inUse = "InUse"
        case shared = "Shared"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        bytes = max(0, try container.decodeIfPresent(Int64.self, forKey: .size) ?? 0)
        isInUse = try container.decodeIfPresent(Bool.self, forKey: .inUse) ?? false
        isShared = try container.decodeIfPresent(Bool.self, forKey: .shared) ?? false
    }

    public init(id: String, bytes: Int64, isInUse: Bool, isShared: Bool) {
        self.id = id
        self.bytes = bytes
        self.isInUse = isInUse
        self.isShared = isShared
    }
}

public struct DockerDiskUsage: Sendable, Equatable, Decodable {
    public let layerBytes: Int64
    public let images: [DockerImageUsage]
    public let containers: [DockerContainerUsage]
    public let volumes: [DockerVolumeUsage]
    public let buildCache: [DockerBuildCacheRecord]

    enum CodingKeys: String, CodingKey {
        case layersSize = "LayersSize"
        case images = "Images"
        case containers = "Containers"
        case volumes = "Volumes"
        case buildCache = "BuildCache"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        layerBytes = max(0, try container.decodeIfPresent(Int64.self, forKey: .layersSize) ?? 0)
        images = try container.decodeIfPresent([DockerImageUsage].self, forKey: .images) ?? []
        containers = try container
            .decodeIfPresent([DockerContainerUsage].self, forKey: .containers) ?? []
        volumes = try container.decodeIfPresent([DockerVolumeUsage].self, forKey: .volumes) ?? []
        buildCache = try container
            .decodeIfPresent([DockerBuildCacheRecord].self, forKey: .buildCache) ?? []
    }

    public init(
        layerBytes: Int64,
        images: [DockerImageUsage],
        containers: [DockerContainerUsage],
        volumes: [DockerVolumeUsage],
        buildCache: [DockerBuildCacheRecord]
    ) {
        self.layerBytes = layerBytes
        self.images = images
        self.containers = containers
        self.volumes = volumes
        self.buildCache = buildCache
    }
}
