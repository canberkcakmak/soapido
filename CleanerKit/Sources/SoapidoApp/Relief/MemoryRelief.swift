import CleanerKit
import Foundation

struct ReliefReaders: Sendable {
    var devices: DeviceUse = .live
    var listeningPorts: @Sendable (pid_t) -> [UInt16] = ListeningSockets.listeningPorts(of:)
    var lastInFront: @MainActor @Sendable () -> [String: Date]
    var load: @Sendable () throws -> MemoryLoad = { try MemoryLoad.current() }
    var areRunning: @Sendable ([RunningProcess]) -> Bool = { ProcessList.isAnyRunning($0) }
    var log: ReliefLog = .default
    var wait: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    @MainActor static var live: ReliefReaders {
        let history = FrontmostHistory()
        return ReliefReaders(lastInFront: { history.lastInFront() })
    }
}

struct ReliefResult: Equatable {
    let closed: [ReliefCandidate]
    let spared: [ReliefCandidate]
    let failures: [String]
    let record: ReliefRecord?
}

@MainActor
@Observable
final class MemoryRelief {
    enum Phase: Equatable {
        case idle
        case looking
        case review
        case closing(done: Int, total: Int)
        case finished(ReliefResult)
        case unreadable(String)
    }

    static let span: Duration = .seconds(3)
    static let interval: Duration = .seconds(60)
    static let freshness: TimeInterval = 90
    static let patience = 40
    static let pollInterval: Duration = .milliseconds(500)
    static let settling: Duration = .seconds(2)

    private(set) var phase: Phase = .idle
    private(set) var findings: ReliefFindings?
    private(set) var selection: Set<String> = []
    private(set) var lastRecord: ReliefRecord?

    @ObservationIgnored private let readProcesses: @Sendable () throws -> [RunningProcess]
    @ObservationIgnored private let finder: ReliefFinder
    @ObservationIgnored private let readers: ReliefReaders
    @ObservationIgnored private let close: @MainActor (MemoryHolder) async -> String?
    @ObservationIgnored private var looking: Task<Look, any Error>?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var watchers = 0

    init(
        readProcesses: @escaping @Sendable () throws -> [RunningProcess],
        details: ProcessDetails,
        readers: ReliefReaders,
        close: @escaping @MainActor (MemoryHolder) async -> String?
    ) {
        self.readProcesses = readProcesses
        finder = ReliefFinder(
            details: details, devices: readers.devices, listeningPorts: readers.listeningPorts
        )
        self.readers = readers
        self.close = close
        lastRecord = readers.log.records().last
    }

    var isPresented: Bool { phase != .idle }

    var idleBytes: Int64 { findings?.idleBytes ?? 0 }

    var selectedBytes: Int64 { chosen.reduce(0) { $0 + $1.bytes } }

    private var chosen: [ReliefCandidate] { findings?.candidates.filter { selection.contains($0.id) } ?? [] }

    // MARK: - Looking

    func startWatching() {
        watchers += 1
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let wait = self?.readers.wait else { return }
                do { try await wait(Self.interval) } catch { return }
            }
        }
    }

    func stopWatching() {
        guard watchers > 0 else { return }
        watchers -= 1
        guard watchers == 0 else { return }
        watching?.cancel()
        watching = nil
    }

    func refresh() async {
        guard mayReplaceFindings else { return }
        do {
            let look = try await look()
            if mayReplaceFindings { findings = look.findings }
        } catch {
            CleanerLog.memory.notice("could not look for idle memory: \(error.localizedDescription, privacy: .public)")
        }
    }

    private var mayReplaceFindings: Bool {
        switch phase {
        case .idle, .finished, .unreadable: return true
        case .looking, .review, .closing: return false
        }
    }

    private struct Look: Sendable {
        let findings: ReliefFindings
        let running: Set<pid_t>
    }

    private func look() async throws -> Look {
        if let looking { return try await looking.value }
        let read = readProcesses
        let finder = finder
        let readers = readers
        let task = Task { @MainActor in
            let earlier = try await Task.detached(priority: .userInitiated) { ProcessorUse(try read()) }.value
            try await readers.wait(Self.span)
            let lastInFront = readers.lastInFront()
            return try await Task.detached(priority: .userInitiated) {
                let processes = try read()
                return Look(
                    findings: finder.look(at: processes, since: earlier, lastInFront: lastInFront),
                    running: Set(processes.map(\.pid))
                )
            }.value
        }
        looking = task
        defer { looking = nil }
        return try await task.value
    }

    // MARK: - Choosing

    func open() async {
        switch phase {
        case .looking, .review, .closing: return
        case .idle, .finished, .unreadable: break
        }
        if let findings, Date().timeIntervalSince(findings.takenAt) < Self.freshness {
            return review(findings)
        }
        phase = .looking
        do {
            let look = try await look()
            guard phase == .looking else { return }
            review(look.findings)
        } catch {
            CleanerLog.memory.error("could not look for idle memory: \(error.localizedDescription, privacy: .public)")
            if phase == .looking { phase = .unreadable(error.localizedDescription) }
        }
    }

    private func review(_ findings: ReliefFindings) {
        self.findings = findings
        selection = Set(findings.candidates.filter(\.isIdle).map(\.id))
        phase = .review
    }

    func toggle(_ candidate: ReliefCandidate) {
        guard phase == .review else { return }
        selection.formSymmetricDifference([candidate.id])
    }

    func dismiss() {
        if case .closing = phase { return }
        phase = .idle
    }

    // MARK: - Closing

    func confirm() async {
        guard phase == .review else { return }
        let wanted = chosen
        guard !wanted.isEmpty else { return }
        phase = .closing(done: 0, total: wanted.count)

        let look: Look
        do {
            look = try await self.look()
        } catch {
            CleanerLog.memory.error("nothing closed, the last look failed: \(error.localizedDescription, privacy: .public)")
            phase = .unreadable(error.localizedDescription)
            return
        }
        let still = Dictionary(look.findings.candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let targets = wanted.compactMap { still[$0.id] }
        let spared = wanted.filter { candidate in
            still[candidate.id] == nil && candidate.holder.processes.first.map { look.running.contains($0.pid) } == true
        }

        let before = measure()
        let (closed, failures) = await closeAll(targets, outOf: wanted.count)
        await pause(Self.settling)
        let after = measure()
        findings = nil
        let record = record(of: closed, before: before, after: after)
        phase = .finished(ReliefResult(closed: closed, spared: spared, failures: failures, record: record))
        if let record { keep(record) }
    }

    private func closeAll(_ targets: [ReliefCandidate], outOf total: Int) async -> ([ReliefCandidate], [String]) {
        var closed: [ReliefCandidate] = []
        var failures: [String] = []
        await withTaskGroup(of: (ReliefCandidate, String?).self) { group in
            for target in targets {
                group.addTask { (target, await self.closeAndWait(target.holder)) }
            }
            for await (target, failure) in group {
                if let failure { failures.append(failure) } else { closed.append(target) }
                phase = .closing(done: closed.count + failures.count, total: total)
            }
        }
        return (closed.sorted { $0.bytes > $1.bytes }, failures)
    }

    private func closeAndWait(_ holder: MemoryHolder) async -> String? {
        if let failure = await close(holder) { return failure }
        let areRunning = readers.areRunning
        for _ in 0..<Self.patience {
            let isRunning = await Task.detached(priority: .userInitiated) { areRunning(holder.processes) }.value
            guard isRunning else { return nil }
            await pause(Self.pollInterval)
        }
        CleanerLog.memory.error("\(holder.name, privacy: .public) was asked to close and still runs")
        return L("relief.still_running", holder.fullName)
    }

    private func pause(_ duration: Duration) async {
        do {
            try await readers.wait(duration)
        } catch {
            CleanerLog.memory.notice("a wait was cut short: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func measure() -> MemoryLoad? {
        do {
            return try readers.load()
        } catch {
            CleanerLog.memory.error("memory not measured: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - The record

    func records() -> [ReliefRecord] { readers.log.records().reversed() }

    private func record(of closed: [ReliefCandidate], before: MemoryLoad?, after: MemoryLoad?) -> ReliefRecord? {
        guard !closed.isEmpty, let before, let after else { return nil }
        return ReliefRecord(
            closed: closed.map { ReliefRecord.Closed(name: $0.holder.fullName, bytes: $0.bytes) },
            before: before,
            after: after,
            timestamp: Date()
        )
    }

    private func keep(_ record: ReliefRecord) {
        lastRecord = record
        do {
            try readers.log.append(record)
        } catch {
            CleanerLog.memory.error("memory relief not recorded: \(error.localizedDescription, privacy: .public)")
        }
    }
}
