import Foundation

public enum VolumeCapacityError: Error {
    case capacityUnavailable(URL)
}

extension VolumeCapacityError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .capacityUnavailable(let url):
            return L("error.volume.capacity_unavailable", url.path)
        }
    }
}

public struct VolumeTarget: Sendable, Equatable {
    public let url: URL
    public let name: String?

    public init(url: URL, name: String?) {
        self.url = url
        self.name = name
    }
}

public struct VolumeGain: Sendable, Identifiable {
    public let volumeURL: URL
    public let volumeName: String?
    public let gainBytes: Int64?
    public let failure: String?

    public init(volumeURL: URL, volumeName: String?, gainBytes: Int64?, failure: String?) {
        self.volumeURL = volumeURL
        self.volumeName = volumeName
        self.gainBytes = gainBytes
        self.failure = failure
    }

    public var id: String { volumeURL.path }
    public var displayName: String { volumeName ?? volumeURL.path }
}

public struct VolumeProbe: Sendable {
    public let volumeURL: @Sendable (URL) -> URL?
    public let volumeName: @Sendable (URL) -> String?
    public let availableBytes: @Sendable (URL) throws -> Int64

    public init(
        volumeURL: @escaping @Sendable (URL) -> URL?,
        volumeName: @escaping @Sendable (URL) -> String?,
        availableBytes: @escaping @Sendable (URL) throws -> Int64
    ) {
        self.volumeURL = volumeURL
        self.volumeName = volumeName
        self.availableBytes = availableBytes
    }

    public static let live = VolumeProbe(
        volumeURL: { VolumeCapacity.volumeURL(for: $0) },
        volumeName: { VolumeCapacity.volumeName(for: $0) },
        availableBytes: { try VolumeCapacity.availableBytes(for: $0) }
    )
}

public enum VolumeCapacity {
    public static func availableBytes(for url: URL) throws -> Int64 {
        let freshURL = URL(fileURLWithPath: url.path)
        let values = try freshURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values.volumeAvailableCapacityForImportantUsage else {
            throw VolumeCapacityError.capacityUnavailable(url)
        }
        return available
    }

    public static func totalBytes(for url: URL) throws -> Int64 {
        let probe = URL(fileURLWithPath: url.path)
        let values = try probe.resourceValues(forKeys: [.volumeTotalCapacityKey])
        guard let total = values.volumeTotalCapacity else {
            throw VolumeCapacityError.capacityUnavailable(probe)
        }
        return Int64(total)
    }

    public static func volumeURL(for url: URL) -> URL? {
        let probe = URL(fileURLWithPath: url.path)
        return (try? probe.resourceValues(forKeys: [.volumeURLKey]))?.volume
    }

    public static func volumeName(for url: URL) -> String? {
        let probe = URL(fileURLWithPath: url.path)
        return (try? probe.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
    }

    public static func measureGains(
        at volumes: [VolumeTarget],
        using probe: VolumeProbe = .live,
        during work: () -> Void
    ) -> [VolumeGain] {
        let before = volumes.map { volume in
            (volume: volume, reading: Result { try probe.availableBytes(volume.url) })
        }

        work()

        return before.map { pair in
            do {
                let start = try pair.reading.get()
                let end = try probe.availableBytes(pair.volume.url)
                return VolumeGain(
                    volumeURL: pair.volume.url,
                    volumeName: pair.volume.name,
                    gainBytes: end - start,
                    failure: nil
                )
            } catch {
                return VolumeGain(
                    volumeURL: pair.volume.url,
                    volumeName: pair.volume.name,
                    gainBytes: nil,
                    failure: error.localizedDescription
                )
            }
        }
    }
}
