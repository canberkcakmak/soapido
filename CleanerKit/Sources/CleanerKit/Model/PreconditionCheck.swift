import Foundation

public enum PreconditionCheck: Sendable, Equatable {
    case statedAtScanTime
    case untouchedFor(seconds: TimeInterval)
    case fileUnchanged(url: URL, modifiedAt: Date?)
    case contentUnchanged(url: URL, modifiedAt: Date?, allocatedBytes: Int64?)
    case nothingRunningUnder(url: URL)
    case applicationNotRunning(bundlePath: String)
    case dockerVolumeUnattached(name: String)
    case claudeSessionOver
    case androidDeviceOff(name: String)

    public static func modificationDate(of url: URL) -> Date? {
        FileDates.modificationDate(of: url)
    }

    public static func allocatedBytes(of url: URL) -> Int64? {
        try? FileMeasurement.facts(of: url).allocatedBytes
    }
}
