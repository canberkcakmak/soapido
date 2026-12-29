import Foundation

public struct VolumeReading: Sendable, Identifiable, Equatable {
    public let url: URL
    public let name: String
    public let totalBytes: Int64
    public let availableBytes: Int64
    public let isInternal: Bool
    public let isReadOnly: Bool
    public let isBoot: Bool

    public init(
        url: URL,
        name: String,
        totalBytes: Int64,
        availableBytes: Int64,
        isInternal: Bool,
        isReadOnly: Bool,
        isBoot: Bool
    ) {
        self.url = url
        self.name = name
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.isInternal = isInternal
        self.isReadOnly = isReadOnly
        self.isBoot = isBoot
    }

    public var id: String { url.path }
    public var usedBytes: Int64 { max(totalBytes - availableBytes, 0) }
}

extension MountedVolumes {
    public static func readings() -> [VolumeReading] {
        let bootPath = VolumeCapacity.volumeURL(for: URL(fileURLWithPath: "/"))?.path
        let keys: [URLResourceKey] = [
            .volumeNameKey, .volumeIsReadOnlyKey, .volumeIsInternalKey,
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        let readings = mountedURLs(includingKeys: keys).compactMap { url -> VolumeReading? in
            let probe = URL(fileURLWithPath: url.path)
            guard let values = try? probe.resourceValues(forKeys: Set(keys)),
                  let total = values.volumeTotalCapacity, total > 0
            else { return nil }
            return VolumeReading(
                url: url,
                name: values.volumeName ?? url.path,
                totalBytes: Int64(total),
                availableBytes: min(Self.availableBytes(from: values), Int64(total)),
                isInternal: values.volumeIsInternal ?? true,
                isReadOnly: values.volumeIsReadOnly ?? false,
                isBoot: url.path == bootPath
            )
        }
        return sorted(readings)
    }

    static func sorted(_ readings: [VolumeReading]) -> [VolumeReading] {
        readings.sorted { left, right in
            left.isBoot == right.isBoot
                ? left.name.localizedStandardCompare(right.name) == .orderedAscending
                : left.isBoot
        }
    }

    /// Counts what macOS would purge on demand.
    private static func availableBytes(from values: URLResourceValues) -> Int64 {
        let important = values.volumeAvailableCapacityForImportantUsage ?? 0
        guard important <= 0 else { return important }
        return Int64(values.volumeAvailableCapacity ?? 0)
    }
}
