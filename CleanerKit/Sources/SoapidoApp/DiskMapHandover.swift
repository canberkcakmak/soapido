import CleanerKit
import Foundation

struct DiskMapHandover: Equatable {
    let moduleID: String
    let moduleTitle: String
    let groupID: String?
    let itemID: String
    let itemTitle: String

    static func owner(of url: URL, in modules: [CleanerStore.Module]) -> DiskMapHandover? {
        let selected = canonical(url)
        var best: (handover: DiskMapHandover, score: Int)?

        for module in modules where module.id != DiskMapCleaner.moduleID {
            for item in module.items where item.risk.isSelectable {
                for path in item.effectiveRemovalPaths {
                    guard let score = distance(from: canonical(path), to: selected) else { continue }
                    guard score < (best?.score ?? Int.max) else { continue }
                    best = (
                        DiskMapHandover(
                            moduleID: module.id,
                            moduleTitle: module.title,
                            groupID: item.groupID,
                            itemID: item.id,
                            itemTitle: item.title
                        ),
                        score
                    )
                }
            }
        }
        return best?.handover
    }

    private static func distance(from path: String, to selected: String) -> Int? {
        if path == selected { return 0 }
        if selected.hasPrefix(path + "/") {
            return 1 + depth(of: selected) - depth(of: path)
        }
        if path.hasPrefix(selected + "/") {
            return 100 + depth(of: path) - depth(of: selected)
        }
        return nil
    }

    private static func depth(of path: String) -> Int {
        path.reduce(0) { $1 == "/" ? $0 + 1 : $0 }
    }

    /// `/var` and `/private/var` are the same place, so both sides are resolved first.
    private static func canonical(_ url: URL) -> String {
        PathIdentity.canonical(url)
    }
}
