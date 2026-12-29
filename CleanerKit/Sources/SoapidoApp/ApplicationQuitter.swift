import AppKit
import CleanerKit

@MainActor
enum ApplicationQuitter {
    enum Outcome: Equatable {
        case quit
        case stillRunning(name: String)
        case notPermitted(name: String)
    }

    private static let applicationWait: Duration = .seconds(15)
    private static let helperWait: Duration = .seconds(3)
    private static let pollInterval: Duration = .milliseconds(250)

    static func quit(_ bundle: URL, force: Bool) async -> Outcome {
        let applications = runningApplications(under: bundle)
        for application in applications {
            if force { application.forceTerminate() } else { application.terminate() }
        }
        let clock = ContinuousClock()
        let applicationDeadline = clock.now + (force ? helperWait : applicationWait)
        while let open = applications.first(where: { !$0.isTerminated }) {
            guard clock.now < applicationDeadline, await pause() else {
                return .stillRunning(name: open.localizedName ?? bundle.deletingPathExtension().lastPathComponent)
            }
        }
        return await endHelpers(under: bundle, force: force)
    }

    private static func endHelpers(under bundle: URL, force: Bool) async -> Outcome {
        guard let remaining = await processes(under: bundle) else {
            return .stillRunning(name: bundle.deletingPathExtension().lastPathComponent)
        }
        if let foreign = remaining.first(where: { !$0.canSignal }) {
            return .notPermitted(name: foreign.name)
        }
        for process in remaining {
            do {
                if force {
                    try MemoryCleaner.forceTerminate(pid: process.pid, startTime: process.startTime)
                } else {
                    try MemoryCleaner.terminate(pid: process.pid, startTime: process.startTime)
                }
            } catch MemoryCleanerError.processReplaced {
                continue
            } catch {
                CleanerLog.app.error(
                    "could not end \(process.pid, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        }
        let clock = ContinuousClock()
        let deadline = clock.now + helperWait
        while true {
            guard let left = await processes(under: bundle) else {
                return .stillRunning(name: bundle.deletingPathExtension().lastPathComponent)
            }
            guard let first = left.first else { return .quit }
            guard clock.now < deadline, await pause() else { return .stillRunning(name: first.name) }
        }
    }

    static func runningApplications(
        under bundle: URL,
        among applications: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> [NSRunningApplication] {
        let root = PathIdentity.canonical(bundle)
        return applications.filter { application in
            guard application.processIdentifier != getpid(),
                  let url = application.bundleURL
            else { return false }
            let path = PathIdentity.canonical(url)
            return path == root || path.hasPrefix(root + "/")
        }
    }

    private static func processes(under bundle: URL) async -> [RunningProcess]? {
        let own = getpid()
        return await Task.detached(priority: .userInitiated) {
            RunningPrograms.processes(under: bundle)?.filter { $0.pid != own }
        }.value
    }

    private static func pause() async -> Bool {
        do {
            try await Task.sleep(for: pollInterval)
            return true
        } catch {
            return false
        }
    }
}
