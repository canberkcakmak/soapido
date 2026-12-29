import Darwin
import Foundation

public enum ServerGroup {
    public static let forgotten = "server.forgotten"
    public static let agentLeftovers = "server.agent-leftovers"
}

public struct DevServerCleaner: Cleaner {
    public let id = "dev-servers"
    public var title: String { L("server.module.title") }
    public let dimension = ResourceDimension.memory
    public let plannedGroupIDs = [ServerGroup.agentLeftovers, ServerGroup.forgotten]

    static let forgottenAfter: TimeInterval = 12 * 3_600

    static let serverSignatures = [
        "vite", "next dev", "nuxt dev", "webpack", "webpack-dev-server", "nodemon",
        "http.server", "http-server", "live-server", "browser-sync", "json-server",
        "ng serve", "rails server", "php -s", "artisan serve", "manage.py runserver",
        "/.bin/serve", "bin/serve", "npm exec serve", "flask run", "uvicorn", "gatsby develop",
    ]

    static let headlessSignatures = [
        "--headless", "headless_shell", "playwright", "puppeteer", "chromedriver",
        "geckodriver", "pw_run.sh",
    ]

    private let readProcesses: @Sendable () throws -> [RunningProcess]
    private let listeningPorts: @Sendable (pid_t) -> [UInt16]
    private let readLaunch: @Sendable (pid_t) -> ProcessLaunch
    private let now: @Sendable () -> Date

    public init(
        readProcesses: @escaping @Sendable () throws -> [RunningProcess] = ProcessList.snapshot,
        listeningPorts: @escaping @Sendable (pid_t) -> [UInt16] = ListeningSockets.listeningPorts(of:),
        readLaunch: @escaping @Sendable (pid_t) -> ProcessLaunch = ProcessList.launch(for:),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.readProcesses = readProcesses
        self.listeningPorts = listeningPorts
        self.readLaunch = readLaunch
        self.now = now
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        let processes: [RunningProcess]
        do {
            processes = try readProcesses()
        } catch {
            CleanerLog.memory.error("process list failed: \(error.localizedDescription, privacy: .private)")
            return ScanResult(items: [failureRow()])
        }

        let reference = now()
        let leftovers = AgentLeftoverFinder(
            processes: processes,
            readLaunch: readLaunch,
            listeningPorts: listeningPorts,
            now: reference,
            ownPID: getpid()
        ).leftovers()
        let claimed = Set(leftovers.flatMap(\.pids))
        var items = leftovers.map(row(for:))

        for process in processes {
            guard process.canSignal, process.pid != getpid(), !process.hasTerminal,
                  !claimed.contains(process.pid) else { continue }
            let age = reference.timeIntervalSince1970 - process.startTime
            guard age >= Self.forgottenAfter else { continue }

            let ports = listeningPorts(process.pid)
            guard !ports.isEmpty else { continue }

            let arguments = readLaunch(process.pid).arguments
            guard !DetachedTool.isModelContextServer(arguments) else { continue }
            let commandLine = arguments.joined(separator: " ").lowercased()
            guard let kind = Self.kind(of: commandLine) else { continue }

            reporting(ScanProgress(subject: process.name, itemsFound: items.count))
            items.append(row(for: process, ports: ports.sorted(), age: age, kind: kind))
        }

        return ScanResult(items: items)
    }

    enum Kind {
        case server
        case headlessBrowser
    }

    static func kind(of commandLine: String) -> Kind? {
        if headlessSignatures.contains(where: commandLine.contains) { return .headlessBrowser }
        if serverSignatures.contains(where: commandLine.contains) { return .server }
        return nil
    }

    private func row(
        for process: RunningProcess,
        ports: [UInt16],
        age: TimeInterval,
        kind: Kind
    ) -> CleanupItem {
        let portList = ports.map(String.init).joined(separator: ", ")
        return CleanupItem(
            id: "server.\(process.pid)",
            groupID: ServerGroup.forgotten,
            title: kind == .headlessBrowser
                ? L("server.row.browser.title", process.name)
                : L("server.row.server.title", process.name, portList),
            path: nil,
            dimension: .memory,
            logicalBytes: process.footprintBytes ?? 0,
            reclaimableBytes: process.footprintBytes,
            evidence: .certain,
            risk: .off,
            method: .signal(pid: process.pid, startTime: process.startTime),
            reversibility: .none,
            warning: L("server.row.warning"),
            preconditions: [],
            details: [
                CleanupDetail(id: "port", label: L("server.detail.port"), value: portList),
                CleanupDetail(id: "age", label: L("server.detail.age"), value: DurationText.interval(age)),
                CleanupDetail(id: "pid", label: L("server.detail.pid"), value: String(process.pid)),
            ]
        )
    }

    private func row(for leftover: AgentLeftover) -> CleanupItem {
        let root = leftover.root
        let age = now().timeIntervalSince1970 - root.startTime
        var details = [
            CleanupDetail(
                id: "agent",
                label: L("leftover.detail.agent"),
                value: leftover.agent?.title ?? L("leftover.agent.automation")
            ),
            CleanupDetail(id: "reason", label: L("leftover.detail.reason"), value: Self.sentence(for: leftover.reason)),
            CleanupDetail(id: "age", label: L("server.detail.age"), value: DurationText.interval(age)),
        ]
        if leftover.pids.count > 1 {
            details.append(CleanupDetail(
                id: "processes",
                label: L("leftover.detail.processes"),
                value: String(leftover.pids.count)
            ))
        }
        details.append(CleanupDetail(id: "pid", label: L("server.detail.pid"), value: String(root.pid)))

        return CleanupItem(
            id: "leftover.\(root.pid)",
            groupID: ServerGroup.agentLeftovers,
            title: Self.title(of: leftover),
            path: nil,
            dimension: .memory,
            logicalBytes: leftover.footprintBytes,
            reclaimableBytes: leftover.footprintBytes,
            evidence: .certain,
            risk: .off,
            method: .signal(pid: root.pid, startTime: root.startTime),
            reversibility: .none,
            warning: L("leftover.row.warning"),
            preconditions: [],
            details: details
        )
    }

    private static func title(of leftover: AgentLeftover) -> String {
        let name = leftover.root.name
        if leftover.isBrowser { return L("leftover.row.browser.title", name) }
        if leftover.commandSummary.isEmpty { return L("leftover.row.bare.title", name) }
        return L("leftover.row.process.title", name, leftover.commandSummary)
    }

    private static func sentence(for reason: AgentLeftover.Reason) -> String {
        switch reason {
        case .hungCapture: return L("leftover.reason.hung_capture")
        case .ownerEnded: return L("leftover.reason.owner_ended")
        case .driverEnded: return L("leftover.reason.driver_ended")
        case .clientGone: return L("leftover.reason.client_gone")
        }
    }

    private func failureRow() -> CleanupItem {
        CleanupItem(
            id: "server.unreadable",
            groupID: ServerGroup.forgotten,
            title: L("server.unreadable.title"),
            path: nil,
            dimension: .memory,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("server.unreadable.reason")),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }
}
