import CleanerKit
import Foundation

struct HolderEnding: Sendable {
    let closer: HolderCloser

    @MainActor
    func end(_ holder: MemoryHolder) async -> String? {
        let failure = await failure(ending: holder)
        if let failure {
            CleanerLog.memory.error("could not close \(holder.name, privacy: .public): \(failure, privacy: .public)")
        } else {
            CleanerLog.memory.notice("closed \(holder.name, privacy: .public), \(holder.processes.count, privacy: .public) processes")
        }
        return failure
    }

    @MainActor
    private func failure(ending holder: MemoryHolder) async -> String? {
        if let bundlePath = holder.bundlePath {
            switch await ApplicationQuitter.quit(URL(fileURLWithPath: bundlePath), force: false) {
            case .quit: return nil
            case .stillRunning(let name): return L("uninstall.quit.still_running", name)
            case .notPermitted(let name): return L("uninstall.quit.not_permitted", name)
            }
        }
        let closer = closer
        do {
            try await Task.detached(priority: .userInitiated) { try closer.close(holder) }.value
            return nil
        } catch {
            return L("memory.close_failed", holder.fullName, error.localizedDescription)
        }
    }
}
