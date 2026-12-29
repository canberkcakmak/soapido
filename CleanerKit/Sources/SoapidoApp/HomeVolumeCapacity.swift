import CleanerKit
import Foundation

struct HomeVolumeCapacity: Sendable, Equatable {
    let availableBytes: Int64
    let totalBytes: Int64
    let volumeURL: URL?

    static func read(for url: URL) throws -> HomeVolumeCapacity {
        HomeVolumeCapacity(
            availableBytes: try VolumeCapacity.availableBytes(for: url),
            totalBytes: try VolumeCapacity.totalBytes(for: url),
            volumeURL: VolumeCapacity.volumeURL(for: url)
        )
    }
}
