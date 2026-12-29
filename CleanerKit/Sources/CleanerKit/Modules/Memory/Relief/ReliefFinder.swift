import Foundation

/// Finds what holds memory without anybody using it.
public struct ReliefFinder: Sendable {
    static let deviceRest: TimeInterval = 60 * 60
    static let sessionRest: TimeInterval = 60 * 60
    public static let sessionForgotten: TimeInterval = 24 * 60 * 60
    static let compilerRest: TimeInterval = 10 * 60
    static let applicationRest: TimeInterval = 8 * 60 * 60
    static let smallest: Int64 = 50_000_000
    static let smallestApplication: Int64 = 300_000_000
    static let quietShare = 0.05
    static let restingApplicationShare = 0.25

    private static let gradleClients = ["org.gradle.wrapper.GradleWrapperMain", "org.gradle.launcher.GradleMain"]
    private static let simulatorBundle = "/Simulator.app"

    private let details: ProcessDetails
    private let devices: DeviceUse
    private let listeningPorts: @Sendable (pid_t) -> [UInt16]
    private let own: pid_t

    public init(
        details: ProcessDetails = .live,
        devices: DeviceUse = .live,
        listeningPorts: @escaping @Sendable (pid_t) -> [UInt16] = ListeningSockets.listeningPorts(of:),
        own: pid_t = getpid()
    ) {
        self.details = details
        self.devices = devices
        self.listeningPorts = listeningPorts
        self.own = own
    }

    public func look(
        at processes: [RunningProcess],
        since earlier: ProcessorUse,
        lastInFront: [String: Date],
        now: Date = Date()
    ) -> ReliefFindings {
        let moment = Moment(
            use: ProcessorUse(processes, at: now), earlier: earlier, lastInFront: lastInFront, now: now
        )
        let leftovers = leftBehind(in: processes, at: moment)
        let claimed = Set(leftovers.flatMap { $0.holder.processes.map(\.pid) })
        let holders = MemoryHolders.heaviest(processes, excluding: own, details: details)
        let hosts = Self.hosts(among: holders)
        let isBuilding = isBuilding(processes, holders: holders, at: moment)
        let canAskAndroid = processes.contains { $0.name == "adb" }

        func candidate(_ holder: MemoryHolder) -> ReliefCandidate? {
            guard holder.canEnd else { return nil }
            switch holder.kind {
            case .simulator(let udid, let deviceSet):
                return simulator(holder, folder: URL(fileURLWithPath: deviceSet).appendingPathComponent(udid), at: moment)
            case .androidDevice(let emulator):
                // Asking would start Android's bridge where it does not run.
                guard canAskAndroid, let emulator, let touched = devices.android(emulator) else { return nil }
                return device(holder, lastUsed: touched, isWatched: false, at: moment)
            case .agentSession:
                return session(holder, at: moment)
            case .buildHelper:
                return compiler(holder, isBuilding: isBuilding, at: moment)
            case .application(let path):
                guard !hosts.contains(holder.id) else { return nil }
                return application(holder, path: path, at: moment)
            case .sharedService, .leftover, .program, .family:
                return nil
            }
        }

        var found = leftovers
        var inUse: [ReliefFindings.InUse] = []
        for holder in holders {
            let members = (holder.kind == .family ? holder.parts : [holder])
                .filter { member in !member.processes.contains { claimed.contains($0.pid) } }
            var used: [MemoryHolder] = []
            for member in members {
                if let candidate = candidate(member) {
                    found.append(candidate)
                } else if member.kind != .sharedService {
                    used.append(member)
                }
            }
            if holder.kind == .family, !used.isEmpty {
                inUse.append(ReliefFindings.InUse(
                    id: holder.id, name: holder.name, count: used.count,
                    bytes: used.reduce(0) { $0 + $1.footprintBytes }
                ))
            }
        }
        return ReliefFindings(
            candidates: found.filter { $0.bytes >= Self.smallest }.sorted { $0.bytes > $1.bytes },
            inUse: inUse.sorted { $0.bytes > $1.bytes },
            takenAt: now
        )
    }

    private struct Moment {
        let use: ProcessorUse
        let earlier: ProcessorUse
        let lastInFront: [String: Date]
        let now: Date

        func share(of holder: MemoryHolder) -> Double? {
            use.share(of: holder, since: earlier, cores: 1)
        }

        func isQuiet(_ holder: MemoryHolder) -> Bool {
            share(of: holder).map { $0 < ReliefFinder.quietShare } ?? false
        }

        func age(of holder: MemoryHolder) -> TimeInterval {
            holder.openedAt.map(now.timeIntervalSince) ?? 0
        }
    }

    // MARK: - Phones

    private func simulator(_ holder: MemoryHolder, folder: URL, at moment: Moment) -> ReliefCandidate? {
        let applications = holder.processes.filter { $0.path.contains("/Containers/Bundle/Application/") }
        if !applications.isEmpty {
            let installed = MemoryHolder(id: holder.id, name: holder.name, kind: holder.kind, processes: applications)
            guard let share = moment.share(of: installed), share < Self.restingApplicationShare else { return nil }
        }
        let started = applications.map(\.startTime).max().map(Date.init(timeIntervalSince1970:))
        guard let used = [devices.simulator(folder), started].compactMap({ $0 }).max() else { return nil }
        let isWatched = moment.lastInFront.contains { path, date in
            path.hasSuffix(Self.simulatorBundle) && moment.now.timeIntervalSince(date) < Self.deviceRest
        }
        return device(holder, lastUsed: used, isWatched: isWatched, at: moment)
    }

    private func device(
        _ holder: MemoryHolder, lastUsed: Date, isWatched: Bool, at moment: Moment
    ) -> ReliefCandidate? {
        let used = max(lastUsed, holder.openedAt ?? .distantPast)
        guard moment.now.timeIntervalSince(used) >= Self.deviceRest else { return nil }
        return ReliefCandidate(holder: holder, reason: .unused(since: used), isIdle: !isWatched)
    }

    // MARK: - Chats, builds and applications

    private func session(_ holder: MemoryHolder, at moment: Moment) -> ReliefCandidate? {
        guard case .idle(let since) = holder.activity, moment.isQuiet(holder) else { return nil }
        let rest = moment.now.timeIntervalSince(since)
        guard rest >= Self.sessionRest else { return nil }
        return ReliefCandidate(holder: holder, reason: .unused(since: since), isIdle: rest >= Self.sessionForgotten)
    }

    private func compiler(_ holder: MemoryHolder, isBuilding: Bool, at moment: Moment) -> ReliefCandidate? {
        let rest: TimeInterval
        switch holder.activity {
        case .working: return nil
        case .idle(let since): rest = moment.now.timeIntervalSince(since)
        case nil:
            guard !isBuilding else { return nil }
            rest = moment.age(of: holder)
        }
        guard rest >= Self.compilerRest, moment.isQuiet(holder) else { return nil }
        return ReliefCandidate(holder: holder, reason: .resting, isIdle: true)
    }

    private func isBuilding(_ processes: [RunningProcess], holders: [MemoryHolder], at moment: Moment) -> Bool {
        let compilers = holders.flatMap { $0.kind == .family ? $0.parts : [$0] }.filter { $0.kind == .buildHelper }
        let isAtWork = compilers.contains { compiler in
            switch compiler.activity {
            case .working: true
            case .idle(let since): moment.now.timeIntervalSince(since) < Self.compilerRest
            case nil: false
            }
        }
        return isAtWork || processes.contains { process in
            process.name == "java"
                && details.launch(process.pid).arguments.contains { Self.gradleClients.contains($0) }
        }
    }

    private func application(_ holder: MemoryHolder, path: String, at moment: Moment) -> ReliefCandidate? {
        guard let front = moment.lastInFront[path],
              moment.now.timeIntervalSince(front) >= Self.applicationRest,
              holder.footprintBytes >= Self.smallestApplication, !holder.isDocker
        else { return nil }
        return ReliefCandidate(holder: holder, reason: .unused(since: front), isIdle: false)
    }

    private static func hosts(among holders: [MemoryHolder]) -> Set<String> {
        let single = holders.flatMap { $0.kind == .family ? $0.parts : [$0] }
        var holderOf: [pid_t: String] = [:]
        for holder in single {
            for process in holder.processes { holderOf[process.pid] = holder.id }
        }
        return Set(single.flatMap { holder in
            holder.processes.compactMap { process in
                holderOf[process.parentPID].flatMap { $0 == holder.id ? nil : $0 }
            }
        })
    }

    // MARK: - Leftovers

    private func leftBehind(in processes: [RunningProcess], at moment: Moment) -> [ReliefCandidate] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return AgentLeftoverFinder(
            processes: processes,
            readLaunch: details.launch,
            listeningPorts: listeningPorts,
            now: moment.now,
            ownPID: own
        ).leftovers().filter { !isWorking($0.root) }.map { leftover in
            let holder = MemoryHolder(
                id: "leftover:\(leftover.root.pid)",
                name: leftover.root.name,
                detail: leftover.commandSummary.isEmpty ? nil : leftover.commandSummary,
                kind: .leftover,
                processes: leftover.pids.compactMap { byPID[$0] }
            )
            return ReliefCandidate(
                holder: holder, reason: .leftBehind, isIdle: isUnreachable(leftover, isQuiet: moment.isQuiet(holder))
            )
        }
    }

    private func isWorking(_ process: RunningProcess) -> Bool {
        details.claudeSession(process, details.launch(process.pid).environment)?.activity == .working
    }

    private func isUnreachable(_ leftover: AgentLeftover, isQuiet: Bool) -> Bool {
        let arguments = details.launch(leftover.root.pid).arguments
        switch leftover.reason {
        case .hungCapture:
            return true
        case .driverEnded:
            let port = arguments.first { $0.hasPrefix("--remote-debugging-port=") }?.split(separator: "=").last
            return isQuiet && (port == nil || port == "0")
        case .clientGone:
            let tool = DetachedTool.recognize(path: leftover.root.path, name: leftover.root.name, arguments: arguments)
            return isQuiet && (tool?.role == .stdioServer || tool?.role == .companion)
        case .ownerEnded:
            return false
        }
    }
}
