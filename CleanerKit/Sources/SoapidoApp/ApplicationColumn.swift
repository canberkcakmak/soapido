import CleanerKit
import Foundation

enum ApplicationColumn {
    case measuring
    case rows([CleanerStore.Group], notes: [CleanupItem])
    case nothingRemovable(notes: [CleanupItem], hasLeftovers: Bool)

    static let cachesNoteID = "uninstall.note.caches"

    static func ownGroups(_ groups: [CleanerStore.Group]) -> [CleanerStore.Group] {
        groups.filter { $0.id != UninstallGroup.leftovers && $0.id != UninstallGroup.notes }
    }

    static func make(module: CleanerStore.Module?, groups: [CleanerStore.Group]) -> ApplicationColumn {
        guard let module, module.state == .ready else { return .measuring }
        let own = ownGroups(groups)
        let cachesNote = groups
            .filter { $0.id == UninstallGroup.notes }
            .flatMap(\.items)
            .filter { $0.id == cachesNoteID }
        let actionable = own.filter { group in group.items.contains { $0.risk.isSelectable } }
        let explained = own.filter { group in !group.items.contains { $0.risk.isSelectable } }
        let notes = explained.flatMap(\.items) + cachesNote
        if !actionable.isEmpty {
            return .rows(actionable, notes: notes)
        }
        return .nothingRemovable(
            notes: notes,
            hasLeftovers: groups.contains { $0.id == UninstallGroup.leftovers && !$0.items.isEmpty }
        )
    }
}
