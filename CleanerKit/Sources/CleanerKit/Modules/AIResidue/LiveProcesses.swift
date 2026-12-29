import Foundation

public struct LiveProcesses: Sendable {
    struct Session: Sendable {
        let agent: CodingAgent
        let startedAt: Date
        var identifier: String?
    }

    static let sessionStartSlack: TimeInterval = 60

    let executables: Set<String>
    let sessions: [Session]
    let workingDirectories: Set<String>

    public static let idle = LiveProcesses(executables: [], sessions: [])

    init(executables: Set<String>, sessions: [Session], workingDirectories: Set<String> = []) {
        self.executables = executables
        self.sessions = sessions
        self.workingDirectories = workingDirectories
    }

    public static func current() -> LiveProcesses? {
        do {
            let processes = try ProcessList.snapshot()
            return LiveProcesses(
                executables: Set(processes.filter { !$0.path.isEmpty }.map {
                    PathIdentity.canonical(URL(fileURLWithPath: $0.path))
                }),
                sessions: processes.compactMap(session(of:)),
                workingDirectories: Set(processes.compactMap { ProcessList.workingDirectory(of: $0.pid) }.map {
                    PathIdentity.canonical(URL(fileURLWithPath: $0))
                })
            )
        } catch {
            CleanerLog.measurement.error("could not read running processes: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func session(of process: RunningProcess) -> Session? {
        guard let agent = CodingAgent.session(of: process) else { return nil }
        let startedAt = Date(timeIntervalSince1970: process.startTime)
        guard agent == .claudeCode else { return Session(agent: agent, startedAt: startedAt) }
        let launch = ProcessList.launch(for: process.pid)
        guard !ClaudeSession.isHelper(launch) else { return nil }
        return Session(
            agent: agent,
            startedAt: startedAt,
            identifier: ClaudeSession(running: process, environment: launch.environment)?.identifier
        )
    }

    func identifiers(of agent: CodingAgent) -> Set<String> {
        Set(sessions.filter { $0.agent == agent }.compactMap(\.identifier))
    }

    func unidentifiedSince(of agent: CodingAgent) -> Date? {
        sessions.filter { $0.agent == agent && $0.identifier == nil }.map(\.startedAt).min()
    }

    func oldestSession(of agent: CodingAgent) -> Date? {
        sessions.filter { $0.agent == agent }.map(\.startedAt).min()
    }

    func runsAnything(from path: String) -> Bool {
        Self.reaches(path, executables)
    }

    func worksInside(_ path: String) -> Bool {
        Self.reaches(path, workingDirectories)
    }

    private static func reaches(_ path: String, _ places: Set<String>) -> Bool {
        places.contains { $0 == path || $0.hasPrefix(path + "/") }
    }
}
