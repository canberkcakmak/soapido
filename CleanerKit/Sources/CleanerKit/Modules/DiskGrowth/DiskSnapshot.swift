import Foundation

public struct DiskSnapshot: Codable, Sendable, Equatable {
    public let takenAt: Date
    public let freeBytes: Int64
    public let sawPrivateFolders: Bool
    public let folders: [String: Int64]

    public init(takenAt: Date, freeBytes: Int64, sawPrivateFolders: Bool, folders: [String: Int64]) {
        self.takenAt = Date(timeIntervalSince1970: takenAt.timeIntervalSince1970.rounded(.down))
        self.freeBytes = freeBytes
        self.sawPrivateFolders = sawPrivateFolders
        self.folders = folders
    }
}

public final class DiskSnapshotLog: @unchecked Sendable {
    static let limit = 32

    private let folder: URL
    private let lock = NSLock()

    public init(folder: URL) {
        self.folder = folder
    }

    public static let `default` = DiskSnapshotLog(
        folder: FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.canberkcakmak.soapido/disk-snapshots")
    )

    public func append(_ snapshot: DiskSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("\(Int(snapshot.takenAt.timeIntervalSince1970)).json")
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
        for old in try files().dropLast(Self.limit) { try FileManager.default.removeItem(at: old) }
    }

    public func snapshots() -> [DiskSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        do {
            return try files().compactMap { file in
                do {
                    return try JSONDecoder().decode(DiskSnapshot.self, from: Data(contentsOf: file))
                } catch {
                    CleanerLog.measurement.error("disk snapshot unreadable: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
        } catch {
            CleanerLog.measurement.error("disk snapshots not listed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
