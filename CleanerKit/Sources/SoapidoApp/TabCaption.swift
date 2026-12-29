import CleanerKit
import Foundation

@MainActor
enum TabCaption {
    static func nothingFound(in modules: [CleanerStore.Module]) -> String {
        modules.allSatisfy(\.failures.isEmpty) ? L("module.caption.clean") : L("module.caption.unread")
    }

    static func badge(for tab: AppTab, store: CleanerStore, index: InstalledApplicationIndex) -> String? {
        switch tab {
        case .overview:
            return store.availableBytes.map { L("ui.free_bytes", $0.compactBytes) }
        case .cleanup:
            let modules = store.modules(in: tab)
            let hasLanded = modules.contains { $0.state == .ready }
            let ready = hasLanded ? store.selectedBytes(inModules: modules) : store.lastScan?.safe
            return ready.flatMap { $0.bytes > 0 ? $0.bytes.compactBytes : nil }
        case .applications:
            return index.hasRead ? "\(index.applications.count)" : nil
        case .space, .memory, .network, .maintenance:
            return nil
        }
    }
}
