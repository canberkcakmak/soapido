import Foundation

public enum AIGroup {
    public static let models = "ai.group.models"
    public static let tooling = "ai.group.tooling"
    public static let records = "ai.group.records"
    public static let residue = "ai.group.residue"
    public static let notes = "ai.group.notes"
}

public enum AIDirectoryKind: String, Sendable, CaseIterable {
    case modelWeights
    case cache
    case payload
    case record
    case workspace

    public var groupID: String {
        switch self {
        case .modelWeights: return AIGroup.models
        case .cache, .payload, .workspace: return AIGroup.tooling
        case .record: return AIGroup.records
        }
    }

    public func risk(ownerIsGone: Bool) -> RiskTier {
        switch self {
        case .modelWeights: return .off
        case .cache, .payload: return ownerIsGone ? .on : .off
        case .workspace: return ownerIsGone ? .on : .off
        case .record: return .locked
        }
    }

    public func warning(toolName: String, ownerIsGone: Bool) -> String {
        guard ownerIsGone else {
            switch self {
            case .modelWeights: return L("ai.warning.models")
            case .cache: return L("ai.warning.cache")
            case .payload: return L("ai.warning.payload")
            case .workspace: return L("ai.warning.workspace")
            case .record: return L("ai.warning.record")
            }
        }
        switch self {
        case .modelWeights: return L("ai.gone.warning.models", toolName)
        case .cache: return L("ai.gone.warning.cache", toolName)
        case .payload: return L("ai.gone.warning.payload", toolName)
        case .workspace: return L("ai.gone.warning.workspace", toolName)
        case .record: return L("ai.gone.warning.record", toolName)
        }
    }

    public func title(toolName: String) -> String {
        switch self {
        case .modelWeights: return L("ai.row.models", toolName)
        case .cache: return L("ai.row.cache", toolName)
        case .payload: return L("ai.row.payload", toolName)
        case .workspace: return L("ai.row.workspace", toolName)
        case .record: return L("ai.row.record", toolName)
        }
    }
}

public struct AIToolDirectory: Sendable {
    public let path: String
    public let kind: AIDirectoryKind
    public let protecting: [String]
    public let sessions: SessionOffer?
    public let versions: InstalledVersions?
    public let readBySessionsOf: CodingAgent?

    public init(
        _ path: String,
        _ kind: AIDirectoryKind,
        protecting: [String] = [],
        sessions: SessionOffer? = nil,
        versions: InstalledVersions? = nil,
        readBySessionsOf: CodingAgent? = nil
    ) {
        self.path = path
        self.kind = kind
        self.protecting = protecting
        self.sessions = sessions
        self.versions = versions
        self.readBySessionsOf = readBySessionsOf
    }

    public func offered(_ url: URL, live: LiveProcesses?, now: Date = Date()) -> [URL] {
        if let versions {
            guard let live else { return [] }
            return versions.unused(in: url, running: live)
        }
        if let agent = readBySessionsOf {
            guard let live else { return [] }
            // File by file, never the folder: a session started after the scan may write into it.
            let cutoff = live.oldestSession(of: agent)?.addingTimeInterval(-LiveProcesses.sessionStartSlack) ?? now
            return Self.created(before: cutoff, in: url)
        }
        return Self.offered(url, patterns: protecting.map { $0.split(separator: "/").map(String.init) })
    }

    var listsChildren: Bool {
        sessions != nil || versions != nil || readBySessionsOf != nil || !protecting.isEmpty
    }

    private static func created(before cutoff: Date, in url: URL) -> [URL] {
        let key = URLResourceKey.creationDateKey
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [key])
        } catch {
            CleanerLog.measurement.error("could not list \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
        return children.filter { child in
            let created = (try? child.resourceValues(forKeys: [key]))?.creationDate
            return (created ?? .distantFuture) < cutoff
        }
    }

    private static func offered(_ url: URL, patterns: [[String]]) -> [URL] {
        guard !patterns.isEmpty else { return [url] }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil
        )) ?? []

        var offers: [URL] = []
        var protectedSomething = false
        for child in children {
            let matching = patterns.filter { $0[0] == child.lastPathComponent || $0[0] == "*" }
            if matching.contains(where: { $0.count == 1 }) {
                protectedSomething = true
                continue
            }
            let below = offered(child, patterns: matching.map { Array($0.dropFirst()) })
            if below != [child] { protectedSomething = true }
            offers.append(contentsOf: below)
        }
        return protectedSomething ? offers : [url]
    }
}

public struct InstalledVersions: Sendable {
    public let launcher: URL?
    let heldBySessionsOf: CodingAgent?

    public init(launcher: URL? = nil) {
        self.launcher = launcher
        self.heldBySessionsOf = nil
    }

    init(launcher: URL?, heldBySessionsOf agent: CodingAgent) {
        self.launcher = launcher
        self.heldBySessionsOf = agent
    }

    func unused(in url: URL, running live: LiveProcesses) -> [URL] {
        if let agent = heldBySessionsOf, live.oldestSession(of: agent) != nil { return [] }
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            CleanerLog.measurement.error("could not list \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
        guard let newest = children.max(by: {
            $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedAscending
        }) else { return [] }
        let inUse = launcher.map { PathIdentity.canonical($0) }
        return children
            .filter { $0 != newest }
            .filter { child in
                guard let inUse else { return true }
                let version = PathIdentity.canonical(child)
                return inUse != version && !inUse.hasPrefix(version + "/")
            }
            .filter { !live.runsAnything(from: PathIdentity.canonical($0)) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

public enum HomeOwnership: Sendable {
    case pathIsIdentity
    case markers([String])
}

public struct AIToolHome: Sendable {
    public let path: String
    public let ownership: HomeOwnership
    public let directories: [AIToolDirectory]
    public let isAbsolute: Bool

    public init(
        _ path: String,
        _ ownership: HomeOwnership,
        _ directories: [AIToolDirectory],
        isAbsolute: Bool = false
    ) {
        self.path = path
        self.ownership = ownership
        self.directories = directories
        self.isAbsolute = isAbsolute
    }

    public func url(relativeTo home: URL) -> URL {
        isAbsolute ? URL(fileURLWithPath: path) : home.appendingPathComponent(path)
    }
}

public struct ToolPresenceRule: Sendable {
    public let applicationNames: [String]
    public let bundleIDs: [String]
    public let executables: [String]

    public init(applicationNames: [String] = [], bundleIDs: [String] = [], executables: [String] = []) {
        self.applicationNames = applicationNames
        self.bundleIDs = bundleIDs
        self.executables = executables
    }

    public var isDecidable: Bool {
        !(applicationNames.isEmpty && bundleIDs.isEmpty && executables.isEmpty)
    }

    public static let undecidable = ToolPresenceRule()

    public static func application(names: [String], bundleIDs: [String]) -> ToolPresenceRule {
        ToolPresenceRule(applicationNames: names, bundleIDs: bundleIDs)
    }

    public static func executable(_ names: [String]) -> ToolPresenceRule {
        ToolPresenceRule(executables: names)
    }
}

public enum ToolPresence: Sendable, Equatable {
    case present
    case absent
    case undetermined
}

public struct AITool: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let presence: ToolPresenceRule
    public let homes: [AIToolHome]

    public init(id: String, name: String, presence: ToolPresenceRule, homes: [AIToolHome]) {
        self.id = id
        self.name = name
        self.presence = presence
        self.homes = homes
    }
}
