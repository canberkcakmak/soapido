import CleanerKit
import Foundation

struct SecuritySummary: Equatable {
    let examined: Int
    let unvouched: Int
    let flagged: Int
    let recent: Int

    init(counts: [ScanCount]) {
        func value(_ id: String) -> Int { counts.first { $0.id == id }?.value ?? 0 }
        examined = value(SecurityCount.examined)
        unvouched = value(SecurityCount.unvouched)
        flagged = value(SecurityCount.flagged)
        recent = value(SecurityCount.recent)
    }

    var figures: ModuleCountSummary {
        ModuleCountSummary(
            figures: [
                CountFigure(
                    id: "examined",
                    value: examined,
                    label: L("security.summary.examined")
                ),
                CountFigure(
                    id: "unvouched",
                    value: unvouched,
                    label: L("security.summary.unvouched")
                ),
                CountFigure(
                    id: "flagged",
                    value: flagged,
                    label: L("security.summary.flagged"),
                    isAccented: true
                ),
                CountFigure(id: "recent", value: recent, label: L("security.summary.recent")),
            ],
            caption: L("security.glance.caption", flagged)
        )
    }
}

extension CleanerStore {
    func securitySummary(in module: Module) -> SecuritySummary {
        SecuritySummary(counts: module.counts)
    }
}
