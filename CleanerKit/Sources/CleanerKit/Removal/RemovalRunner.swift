import Foundation

public struct RemovalProgress: Sendable {
    public let subject: String
    public let completedPaths: Int
    public let totalPaths: Int

    public init(subject: String, completedPaths: Int, totalPaths: Int) {
        self.subject = subject
        self.completedPaths = completedPaths
        self.totalPaths = totalPaths
    }
}

public enum RemovalOutcome: Sendable {
    case removed(record: RemovalRecord, logFailure: String?)
    case skipped(reason: String)
    case failed(reason: String)
}

public struct RemovalAttempt: Sendable, Identifiable {
    public let path: URL?
    public let subject: String
    public let outcome: RemovalOutcome

    public init(path: URL, outcome: RemovalOutcome) {
        self.path = path
        self.subject = path.path
        self.outcome = outcome
    }

    public init(subject: String, outcome: RemovalOutcome) {
        self.path = nil
        self.subject = subject
        self.outcome = outcome
    }

    public var id: String { subject }
}

public struct RemovalItemResult: Sendable, Identifiable {
    public let itemID: String
    public let title: String
    public let action: PlannedAction
    public let attempts: [RemovalAttempt]

    public init(itemID: String, title: String, action: PlannedAction, attempts: [RemovalAttempt]) {
        self.itemID = itemID
        self.title = title
        self.action = action
        self.attempts = attempts
    }

    public var id: String { itemID }

    public var removedCount: Int {
        attempts.filter { if case .removed = $0.outcome { return true } else { return false } }.count
    }

    public var skippedCount: Int {
        attempts.filter { if case .skipped = $0.outcome { return true } else { return false } }.count
    }

    public var failedCount: Int {
        attempts.filter { if case .failed = $0.outcome { return true } else { return false } }.count
    }

    public var recordedBytes: Int64 {
        attempts.reduce(0) { total, attempt in
            guard case .removed(let record, _) = attempt.outcome else { return total }
            return total + record.allocatedBytes
        }
    }

    public var trashURLs: [URL] {
        attempts.compactMap { attempt in
            guard case .removed(let record, _) = attempt.outcome else { return nil }
            return record.trashedURL
        }
    }
}

public struct RemovalRunResult: Sendable {
    public let items: [RemovalItemResult]
    public let gains: [VolumeGain]
    public let finishedAt: Date

    public init(items: [RemovalItemResult], gains: [VolumeGain], finishedAt: Date) {
        self.items = items
        self.gains = gains
        self.finishedAt = finishedAt
    }

    public var singleGain: VolumeGain? { gains.count == 1 ? gains.first : nil }

    public var removedCount: Int { items.reduce(0) { $0 + $1.removedCount } }
    public var skippedCount: Int { items.reduce(0) { $0 + $1.skippedCount } }
    public var failedCount: Int { items.reduce(0) { $0 + $1.failedCount } }
    public var recordedBytes: Int64 { items.reduce(0) { $0 + $1.recordedBytes } }
    public var trashURLs: [URL] { items.flatMap(\.trashURLs) }

    /// macOS does not always return a trashed item's new URL, so this checks the action instead.
    public var movedAnythingToTheTrash: Bool {
        items.contains { $0.action == .trash && $0.removedCount > 0 }
    }

    public var removedAnythingThroughACall: Bool {
        items.contains { item in
            guard case .run = item.action else { return false }
            return item.removedCount > 0
        }
    }
}

public protocol RemovalRunning: Sendable {
    func run(
        plan: RemovalPlan,
        reporting: @escaping @Sendable (RemovalProgress) -> Void
    ) -> RemovalRunResult
}

public extension RemovalRunning {
    /// Not in the protocol, where a conformance could satisfy the requirement with this overload and recurse.
    func run(plan: RemovalPlan) -> RemovalRunResult {
        run(plan: plan, reporting: { _ in })
    }
}

public struct RemovalRunner: RemovalRunning {
    private let log: RemovalLog
    private let now: @Sendable () -> Date
    private let volumes: VolumeProbe
    private let calls: RemovalCallRunner
    private let finder: FinderTrash
    private let liveProcesses: @Sendable () -> LiveProcesses?
    private let runningAndroidDevices: @Sendable () -> Set<String>?

    public init(
        log: RemovalLog = .default,
        now: @escaping @Sendable () -> Date = Date.init,
        volumes: VolumeProbe = .live,
        calls: RemovalCallRunner = RemovalCallRunner(),
        finder: FinderTrash = FinderTrash(),
        liveProcesses: @escaping @Sendable () -> LiveProcesses? = LiveProcesses.current,
        runningAndroidDevices: @escaping @Sendable () -> Set<String>? = AndroidEmulator.runningDeviceNames
    ) {
        self.liveProcesses = liveProcesses
        self.runningAndroidDevices = runningAndroidDevices
        self.log = log
        self.now = now
        self.volumes = volumes
        self.calls = calls
        self.finder = finder
    }

    public func run(
        plan: RemovalPlan,
        reporting: @escaping @Sendable (RemovalProgress) -> Void
    ) -> RemovalRunResult {
        var items: [RemovalItemResult] = []
        let gains = VolumeCapacity.measureGains(at: targets(of: plan), using: volumes) {
            items = perform(plan: plan, reporting: reporting)
        }
        return RemovalRunResult(items: items, gains: gains, finishedAt: now())
    }

    private func targets(of plan: RemovalPlan) -> [VolumeTarget] {
        var targets: [VolumeTarget] = []
        var seen: Set<String> = []
        for entry in plan.executable {
            let source = entry.paths.first ?? plan.volumeURL
            let url = volumes.volumeURL(source)
                ?? volumes.volumeURL(plan.volumeURL)
                ?? plan.volumeURL
            guard seen.insert(url.path).inserted else { continue }
            targets.append(VolumeTarget(url: url, name: volumes.volumeName(url)))
        }
        if targets.isEmpty {
            let url = volumes.volumeURL(plan.volumeURL) ?? plan.volumeURL
            targets.append(VolumeTarget(url: url, name: volumes.volumeName(url)))
        }
        return targets
    }

    private func perform(
        plan: RemovalPlan,
        reporting: @Sendable (RemovalProgress) -> Void
    ) -> [RemovalItemResult] {
        var results: [RemovalItemResult] = []
        var completed = 0

        for entry in plan.executable {
            var attempts: [RemovalAttempt] = []
            if entry.calls.isEmpty {
                let method = entry.pathMethod
                for path in entry.paths {
                    reporting(RemovalProgress(
                        subject: path.path,
                        completedPaths: completed,
                        totalPaths: plan.pathCount
                    ))
                    attempts.append(RemovalAttempt(
                        path: path,
                        outcome: outcome(for: path, in: entry, method: method)
                    ))
                    completed += 1
                }
            } else {
                for target in entry.calls {
                    reporting(RemovalProgress(
                        subject: target.call.label,
                        completedPaths: completed,
                        totalPaths: plan.pathCount
                    ))
                    attempts.append(RemovalAttempt(
                        subject: target.call.label,
                        outcome: outcome(of: target, in: entry)
                    ))
                    completed += 1
                }
            }
            results.append(RemovalItemResult(
                itemID: entry.itemID,
                title: entry.title,
                action: entry.action,
                attempts: attempts
            ))
        }
        return results
    }

    private func outcome(of target: CallTarget, in entry: PlannedRemoval) -> RemovalOutcome {
        let moment = now()
        if let failed = (entry.preconditions + target.preconditions).first(where: {
            !isStillSatisfied($0, at: entry.paths.first ?? URL(fileURLWithPath: "/"), now: moment)
        }) {
            return .skipped(reason: L("result.skipped.precondition", failed.statement))
        }
        do {
            try calls.perform(target.call)
        } catch {
            return .failed(reason: error.localizedDescription)
        }
        // Logged with the size from the scan: simulator runtimes would otherwise count as zero.
        let bytes = target.estimatedBytes ?? 0
        let record = RemovalRecord(
            path: target.title,
            logicalBytes: bytes,
            allocatedBytes: bytes,
            unreadableFiles: 0,
            cloneStatusUnknownFiles: 0,
            evidence: entry.evidence,
            method: RemovalRecord.callMethod,
            trashedURL: nil,
            timestamp: moment
        )
        do {
            try log.append(record)
            return .removed(record: record, logFailure: nil)
        } catch {
            return .removed(record: record, logFailure: error.localizedDescription)
        }
    }

    private func outcome(
        for path: URL,
        in entry: PlannedRemoval,
        method: RemovalMethod
    ) -> RemovalOutcome {
        // lstat: `fileExists` follows links and would miss a broken symlink.
        guard (try? FileMeasurement.facts(of: path)) != nil else {
            return .skipped(reason: L("result.skipped.gone"))
        }

        let moment = now()
        if let failed = entry.preconditions.first(where: { !isStillSatisfied($0, at: path, now: moment) }) {
            return .skipped(reason: L("result.skipped.precondition", failed.statement))
        }

        do {
            let record = try Remover.remove(
                url: path,
                method: method,
                evidence: entry.evidence,
                log: log,
                finder: finder
            )
            return .removed(record: record, logFailure: nil)
        } catch RemovalError.recordNotWritten(let record, let underlying) {
            return .removed(record: record, logFailure: underlying.localizedDescription)
        } catch {
            return .failed(reason: error.localizedDescription)
        }
    }

    private func isStillSatisfied(_ precondition: Precondition, at path: URL, now: Date) -> Bool {
        switch precondition.check {
        case .statedAtScanTime:
            return precondition.isSatisfied
        case .applicationNotRunning(let bundlePath):
            return !RunningApplications.isRunning(bundlePath: bundlePath)
        case .dockerVolumeUnattached(let name):
            return calls.isUnattached(volume: name)
        case .claudeSessionOver:
            return SessionOffer.isStillOver(path, agent: .claudeCode, live: liveProcesses())
        case .androidDeviceOff(let name):
            return runningAndroidDevices().map { !$0.contains(name) } ?? false
        case .fileUnchanged(let url, let modifiedAt):
            return PreconditionCheck.modificationDate(of: url) == modifiedAt
        case .contentUnchanged(let url, let modifiedAt, let allocatedBytes):
            // Size and date together: `cp -p` keeps the date, and an edit can keep the size.
            return PreconditionCheck.modificationDate(of: url) == modifiedAt
                && PreconditionCheck.allocatedBytes(of: url) == allocatedBytes
        case .nothingRunningUnder(let url):
            return RunningPrograms.status(under: url) == .notRunning
        case .untouchedFor(let seconds):
            // Rebuilt from the path: a URL caches resource values and would repeat the scan's reading.
            let fresh = URL(fileURLWithPath: path.path)
            guard let modified = try? fresh
                .resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
            else {
                return false
            }
            return now.timeIntervalSince(modified) >= seconds
        }
    }
}
