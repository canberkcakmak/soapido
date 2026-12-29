import Foundation

struct AgentLeftover {
    enum Reason: Equatable {
        case hungCapture
        case ownerEnded
        case driverEnded
        case clientGone
    }

    let root: RunningProcess
    let isBrowser: Bool
    let agent: CodingAgent?
    let reason: Reason
    let commandSummary: String
    let pids: [pid_t]
    let footprintBytes: Int64
}

/// Finds agent leftovers among the orphans of a process snapshot.
struct AgentLeftoverFinder {
    static let captureGrace: TimeInterval = 15 * 60
    static let orphanGrace: TimeInterval = 30 * 60
    static let unknownOwnerGrace: TimeInterval = 12 * 3_600

    static let browserExecutables: Set<String> = [
        "Google Chrome", "Google Chrome for Testing", "Chromium", "Microsoft Edge",
        "Brave Browser", "chrome-headless-shell", "headless_shell",
    ]
    static let captureFlags = ["--screenshot", "--print-to-pdf", "--dump-dom"]
    static let throwawayProfileMarkers = [
        "/var/folders/", "/tmp/", "ms-playwright", "puppeteer", "chrome-devtools-mcp",
        "mcp-chrome-", ".org.chromium.Chromium.", ".com.google.Chrome.", "Chrome-headless/scoped_dir",
    ]
    static let downloadedBrowserMarkers = [
        "/ms-playwright/", "/.cache/puppeteer/", "/node_modules/", "/.chromium-browser-snapshots/", "/globalStorage/",
    ]

    let processes: [RunningProcess]
    let readLaunch: (pid_t) -> ProcessLaunch
    let listeningPorts: (pid_t) -> [UInt16]
    let now: Date
    let ownPID: pid_t

    func leftovers() -> [AgentLeftover] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let children = ProcessList.children(in: processes)

        return processes
            .filter { $0.parentPID == 1 && $0.canSignal && $0.pid != ownPID && age(of: $0) >= Self.captureGrace }
            .filter { !ExecutablePath.isSystem($0.path) }
            .compactMap { root in
                let launch = readLaunch(root.pid)
                guard let verdict = verdict(for: root, launch: launch, byPID: byPID) else { return nil }
                let tree = ProcessList.descendants(of: root.pid, children: children)
                return AgentLeftover(
                    root: root,
                    isBrowser: verdict.isBrowser,
                    agent: verdict.agent,
                    reason: verdict.reason,
                    commandSummary: Self.summary(of: launch.arguments),
                    pids: [root.pid] + tree.map(\.pid),
                    footprintBytes: ([root] + tree).compactMap(\.footprintBytes).reduce(0, +)
                )
            }
            .sorted { $0.footprintBytes > $1.footprintBytes }
    }

    private struct Verdict {
        let isBrowser: Bool
        let agent: CodingAgent?
        let reason: AgentLeftover.Reason
    }

    private func verdict(
        for root: RunningProcess,
        launch: ProcessLaunch,
        byPID: [pid_t: RunningProcess]
    ) -> Verdict? {
        let agent = CodingAgent.attributed(by: launch.environment)

        if Self.isAutomationBrowser(path: root.path, arguments: launch.arguments) {
            if launch.arguments.contains(where: { argument in Self.captureFlags.contains { argument.hasPrefix($0) } }) {
                return Verdict(isBrowser: true, agent: agent, reason: .hungCapture)
            }
            guard age(of: root) >= Self.orphanGrace else { return nil }
            return Verdict(isBrowser: true, agent: agent, reason: .driverEnded)
        }

        if let tool = DetachedTool.recognize(path: root.path, name: root.name, arguments: launch.arguments) {
            return verdict(for: root, tool: tool, attributed: agent)
        }

        guard let agent, !ExecutablePath.isInsideApplication(root.path) else { return nil }
        guard !agent.isSession(root) else { return nil }

        switch ownerIsRunning(agent: agent, launch: launch, child: root, byPID: byPID) {
        case true?:
            return nil
        case false?:
            guard age(of: root) >= Self.orphanGrace else { return nil }
        case nil:
            guard age(of: root) >= Self.unknownOwnerGrace else { return nil }
        }
        return Verdict(isBrowser: false, agent: agent, reason: .ownerEnded)
    }

    private func verdict(for root: RunningProcess, tool: DetachedTool, attributed: CodingAgent?) -> Verdict? {
        let grace: TimeInterval
        switch tool.role {
        case .stdioServer:
            guard listeningPorts(root.pid).isEmpty else { return nil }
            grace = Self.orphanGrace
        case .companion:
            grace = Self.orphanGrace
        case .terminalSession:
            guard !root.hasTerminal else { return nil }
            grace = Self.orphanGrace
        case .backgroundRun:
            guard !root.hasTerminal else { return nil }
            grace = Self.unknownOwnerGrace
        }
        guard age(of: root) >= grace else { return nil }
        return Verdict(isBrowser: false, agent: tool.agent ?? attributed, reason: .clientGone)
    }

    private func ownerIsRunning(
        agent: CodingAgent,
        launch: ProcessLaunch,
        child: RunningProcess,
        byPID: [pid_t: RunningProcess]
    ) -> Bool? {
        if agent == .claudeCode, let ownerPID = Self.claudeOwnerPID(launch.environment) {
            // A reused pid is not the owner.
            guard let owner = byPID[ownerPID] else { return false }
            let isClaude = owner.name.lowercased().contains("claude") || CodingAgent.claudeCode.isSession(owner)
            return isClaude && owner.startTime <= child.startTime
        }
        guard !agent.sessionProcessNames.isEmpty else { return nil }
        return processes.contains { agent.isSession($0) && ($0.hasTerminal || $0.parentPID != 1) }
    }

    static func claudeOwnerPID(_ environment: [String: String]) -> pid_t? {
        guard let socket = environment["CLAUDE_CODE_MESSAGING_SOCKET"] else { return nil }
        let name = (socket as NSString).lastPathComponent
        guard name.hasSuffix(".sock") else { return nil }
        return pid_t(name.dropLast(".sock".count))
    }

    static func isAutomationBrowser(path: String, arguments: [String]) -> Bool {
        guard browserExecutables.contains((path as NSString).lastPathComponent),
              !arguments.contains(where: { $0.hasPrefix("--type=") })
        else { return false }
        let headless = arguments.contains { $0.hasPrefix("--headless") }
        let throwawayProfile = arguments.contains { argument in
            argument.hasPrefix("--user-data-dir=") && throwawayProfileMarkers.contains { argument.contains($0) }
        }
        let downloaded = downloadedBrowserMarkers.contains { path.contains($0) }
        return headless || throwawayProfile || downloaded
    }

    static func summary(of arguments: [String], limit: Int = 60) -> String {
        let words = arguments.dropFirst().map { argument in
            argument.hasPrefix("/") ? (argument as NSString).lastPathComponent : argument
        }
        let text = words.joined(separator: " ")
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    private func age(of process: RunningProcess) -> TimeInterval {
        now.timeIntervalSince1970 - process.startTime
    }
}
