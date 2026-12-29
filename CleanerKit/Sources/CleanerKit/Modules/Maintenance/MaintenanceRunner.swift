import Foundation

/// Runs the chosen maintenance tasks one after another and says what came of each.
public struct MaintenanceRunner: Sendable {
    static let osascript = URL(fileURLWithPath: "/usr/bin/osascript")
    static let launchServicesTool = URL(fileURLWithPath:
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
    static let quickLookTool = URL(fileURLWithPath: "/usr/bin/qlmanage")
    static let fontTool = URL(fileURLWithPath: "/usr/bin/atsutil")
    static let defaultsTool = URL(fileURLWithPath: "/usr/bin/defaults")
    static let networkStoresDomain = "com.apple.desktopservices"
    static let networkStoresKey = "DSDontWriteNetworkStores"

    private let commands: CommandRunning
    private let preferences: BrokenPreferences
    private let trash: @Sendable (URL) throws -> Void
    private let readsNetworkStoresSetting: @Sendable () -> Bool

    public init(
        commands: CommandRunning = CommandRunner(),
        preferences: BrokenPreferences = BrokenPreferences(),
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
        readsNetworkStoresSetting: @escaping @Sendable () -> Bool = MaintenanceRunner.networkStoresAreOff
    ) {
        self.commands = commands
        self.preferences = preferences
        self.trash = trash
        self.readsNetworkStoresSetting = readsNetworkStoresSetting
    }

    public static func networkStoresAreOff() -> Bool {
        CFPreferencesCopyAppValue(networkStoresKey as CFString, networkStoresDomain as CFString) as? Bool == true
    }

    public func run(
        _ tasks: [MaintenanceTask],
        starting: @escaping @Sendable (MaintenanceTask) -> Void,
        finished: @escaping @Sendable (MaintenanceTask, MaintenanceOutcome) -> Void
    ) {
        let ordered = MaintenanceTask.allCases.filter(tasks.contains)
        let elevated = ordered.filter(\.needsAdministrator)
        if !elevated.isEmpty {
            elevated.forEach(starting)
            for (task, outcome) in runElevated(elevated) { finished(task, outcome) }
        }
        for task in ordered where !task.needsAdministrator {
            starting(task)
            finished(task, run(task))
        }
    }

    // MARK: - Administrator

    func runElevated(_ tasks: [MaintenanceTask]) -> [(MaintenanceTask, MaintenanceOutcome)] {
        let script = Self.elevatedScript(for: tasks)
        let output: CommandOutput
        do {
            output = try commands.run(executable: Self.osascript, arguments: ["-e", script])
        } catch {
            return tasks.map { ($0, .failed(error.localizedDescription)) }
        }
        guard output.succeeded else {
            // -128 is the person pressing Cancel on the password prompt.
            let outcome: MaintenanceOutcome = output.standardError.contains("-128")
                ? .skipped(L("maintenance.outcome.no_admin"))
                : .failed(output.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
            return tasks.map { ($0, outcome) }
        }
        let finished = Set(String(decoding: output.standardOutput, as: UTF8.self)
            .split(whereSeparator: \.isNewline).map(String.init))
        return tasks.map { task in
            (task, finished.contains(task.rawValue)
                ? .done(task == .spotlightIndex ? L("maintenance.spotlight.done") : nil)
                : .failed(L("maintenance.outcome.command_failed")))
        }
    }

    /// Each task echoes its name on success, so one prompt can report them all.
    static func elevatedScript(for tasks: [MaintenanceTask]) -> String {
        let lines = tasks.compactMap { task in
            task.administratorCommand.map { "(\($0)) && echo \(task.rawValue)" }
        }
        let shell = (lines + ["true"]).joined(separator: "; ")
        return "do shell script \"\(shell)\" with administrator privileges"
    }

    // MARK: - As the user

    private func run(_ task: MaintenanceTask) -> MaintenanceOutcome {
        switch task {
        case .launchServices:
            return runAll([
                (Self.launchServicesTool, ["-gc"]),
                (Self.launchServicesTool, ["-r", "-f", "-apps", "u,l,s"]),
            ])
        case .quickLook:
            return runAll([
                (Self.quickLookTool, ["-r"]),
                (Self.quickLookTool, ["-r", "cache"]),
            ])
        case .fontCache:
            let outcome = runAll([(Self.fontTool, ["databases", "-removeUser"])])
            return outcome == .done(nil) ? .done(L("maintenance.fonts.done")) : outcome
        case .networkStores:
            guard !readsNetworkStoresSetting() else { return .skipped(L("maintenance.network_stores.already")) }
            let outcome = runAll([(Self.defaultsTool, [
                "write", Self.networkStoresDomain, Self.networkStoresKey, "-bool", "true",
            ])])
            return outcome == .done(nil) ? .done(L("maintenance.network_stores.done")) : outcome
        case .brokenPreferences:
            return removeBrokenPreferences()
        case .dnsCache, .spotlightIndex:
            return .failed(L("maintenance.outcome.command_failed"))
        }
    }

    private func runAll(_ steps: [(URL, [String])]) -> MaintenanceOutcome {
        for (executable, arguments) in steps {
            do {
                let output = try commands.run(executable: executable, arguments: arguments)
                guard output.succeeded else {
                    return .failed(CommandError.failed(
                        executable: executable.lastPathComponent,
                        exitCode: output.exitCode,
                        standardError: output.standardError
                    ).localizedDescription)
                }
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        return .done(nil)
    }

    private func removeBrokenPreferences() -> MaintenanceOutcome {
        let broken = preferences.find()
        guard !broken.isEmpty else { return .done(L("maintenance.preferences.none")) }
        var moved: [String] = []
        for url in broken {
            do {
                try trash(url)
                moved.append(url.deletingPathExtension().lastPathComponent)
            } catch {
                CleanerLog.removal.error("could not trash a broken preference: \(error.localizedDescription, privacy: .private)")
            }
        }
        guard !moved.isEmpty else { return .failed(L("maintenance.preferences.not_moved")) }
        return .done(L("maintenance.preferences.moved", moved.joined(separator: ", ")))
    }
}
