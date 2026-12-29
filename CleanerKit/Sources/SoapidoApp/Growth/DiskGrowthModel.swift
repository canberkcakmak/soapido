import CleanerKit
import Foundation

@MainActor
@Observable
final class DiskGrowthModel {
    private(set) var snapshots: [DiskSnapshot] = []
    private(set) var isWeighing = false
    private(set) var hasLoaded = false
    var period = GrowthPeriod.day

    private static let interval: TimeInterval = 20 * 60 * 60

    private let log: DiskSnapshotLog
    private let weigh: @Sendable () throws -> DiskSnapshot?
    private let mayRunQuietly: () -> Bool
    private let now: () -> Date

    init(
        log: DiskSnapshotLog = .default,
        weigh: @escaping @Sendable () throws -> DiskSnapshot? = DiskGrowthModel.weighDisk,
        mayRunQuietly: @escaping () -> Bool = { !ProcessInfo.processInfo.isLowPowerModeEnabled },
        now: @escaping () -> Date = Date.init
    ) {
        self.log = log
        self.weigh = weigh
        self.mayRunQuietly = mayRunQuietly
        self.now = now
    }

    var growth: DiskGrowth? { period.growth(in: snapshots) }
    var lastWeighedAt: Date? { snapshots.last?.takenAt }

    func load() async {
        guard !hasLoaded else { return }
        let log = log
        let stored = await Task.detached(priority: .utility) { log.snapshots() }.value
        guard !hasLoaded else { return }
        show(stored)
    }

    func show(_ stored: [DiskSnapshot]) {
        snapshots = stored
        hasLoaded = true
    }

    func weighIfDue() async {
        await load()
        if let last = lastWeighedAt, now().timeIntervalSince(last) < Self.interval { return }
        guard mayRunQuietly() else { return }
        await weighNow()
    }

    func weighNow() async {
        guard !isWeighing else { return }
        isWeighing = true
        defer { isWeighing = false }
        let log = log
        let weigh = weigh
        do {
            show(try await Task.detached(priority: .utility) {
                if let snapshot = try weigh() { try log.append(snapshot) }
                return log.snapshots()
            }.value)
        } catch {
            CleanerLog.app.error("disk not weighed: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static func weighDisk() throws -> DiskSnapshot? {
        let seesAll = FullDiskAccessProbe().status() == .granted
        guard let weights = FolderWeighing(skipping: { !seesAll && PrivacyGate.prompts(at: $0) }).run() else { return nil }
        let capacity = try HomeVolumeCapacity.read(for: FileManager.default.homeDirectoryForCurrentUser)
        return DiskSnapshot(
            takenAt: Date(), freeBytes: capacity.availableBytes, sawPrivateFolders: seesAll, folders: weights.bytes
        )
    }
}
