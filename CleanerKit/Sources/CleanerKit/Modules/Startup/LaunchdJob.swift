import Foundation

public enum LaunchdTrigger: Sendable, Equatable {
    case atLoad
    case keptAlive
    case calendar
    case interval(seconds: Int)
    case watchedPaths
    case socketsOrMachServices
    case onDemand

    public var label: String {
        switch self {
        case .atLoad: return L("startup.trigger.at_load")
        case .keptAlive: return L("startup.trigger.kept_alive")
        case .calendar: return L("startup.trigger.calendar")
        case .interval(let seconds): return L("startup.trigger.interval", DurationText.interval(Double(seconds)))
        case .watchedPaths: return L("startup.trigger.watched_paths")
        case .socketsOrMachServices: return L("startup.trigger.on_request")
        case .onDemand: return L("startup.trigger.on_demand")
        }
    }
}

public struct LaunchdJob: Sendable, Equatable {
    public let url: URL
    public let domain: LaunchdDomain
    public let label: String?
    public let command: [String]
    public let triggers: [LaunchdTrigger]
    public let isDisabledInPlist: Bool
    public let firstSeen: Date?

    public init(
        url: URL,
        domain: LaunchdDomain,
        label: String?,
        command: [String],
        triggers: [LaunchdTrigger],
        isDisabledInPlist: Bool,
        firstSeen: Date?
    ) {
        self.url = url
        self.domain = domain
        self.label = label
        self.command = command
        self.triggers = triggers
        self.isDisabledInPlist = isDisabledInPlist
        self.firstSeen = firstSeen
    }

    public var declaresNothing: Bool { label == nil || command.isEmpty }

    public enum ParseFailure: Error, Sendable, Equatable {
        case unreadable(errnoValue: Int32?)
        case notAPropertyList
    }

    public static func read(at url: URL, domain: LaunchdDomain) -> Result<LaunchdJob, ParseFailure> {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failure(.unreadable(errnoValue: (error as NSError).posixCode))
        }

        guard let parsed = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ), let entries = parsed as? [String: Any] else {
            return .failure(.notAPropertyList)
        }

        return .success(
            LaunchdJob(
                url: url,
                domain: domain,
                label: (entries["Label"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                command: command(from: entries),
                triggers: triggers(from: entries),
                isDisabledInPlist: entries["Disabled"] as? Bool ?? false,
                firstSeen: FileDates.creationDate(of: url)
            )
        )
    }

    /// With both keys present launchd runs `Program`; the first of `ProgramArguments` is then only a name.
    static func command(from entries: [String: Any]) -> [String] {
        let arguments = (entries["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        guard let program = entries["Program"] as? String, !program.isEmpty else { return arguments }
        guard !arguments.isEmpty else { return [program] }
        return [program] + arguments.dropFirst()
    }

    static func triggers(from entries: [String: Any]) -> [LaunchdTrigger] {
        var triggers: [LaunchdTrigger] = []
        if entries["RunAtLoad"] as? Bool == true { triggers.append(.atLoad) }
        if entries["KeepAlive"] as? Bool == true || entries["KeepAlive"] is [String: Any] {
            triggers.append(.keptAlive)
        }
        if entries["StartCalendarInterval"] != nil { triggers.append(.calendar) }
        if let seconds = entries["StartInterval"] as? Int { triggers.append(.interval(seconds: seconds)) }
        if entries["WatchPaths"] != nil || entries["QueueDirectories"] != nil {
            triggers.append(.watchedPaths)
        }
        if entries["Sockets"] != nil || entries["MachServices"] != nil {
            triggers.append(.socketsOrMachServices)
        }
        return triggers.isEmpty ? [.onDemand] : triggers
    }

}

extension NSError {
    var posixCode: Int32? {
        if domain == NSPOSIXErrorDomain { return Int32(code) }
        guard let underlying = userInfo[NSUnderlyingErrorKey] as? NSError else { return nil }
        return underlying.posixCode
    }
}
