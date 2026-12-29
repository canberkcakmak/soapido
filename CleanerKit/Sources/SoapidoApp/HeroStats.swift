import CleanerKit
import Foundation

struct HeroStat: Identifiable {
    enum Kind: CaseIterable {
        case selected
        case unselected
        case unavailable
        case otherVolumes
    }

    let id: Kind
    let label: String
    let value: String
    let help: String?
    let isStated: Bool
}

enum HeroStats {
    static func cleanupFigure(scanStatus: ScanStatus, selected: EstimateTotal) -> EstimateTotal? {
        scanStatus == .complete || scanStatus == .stopped ? selected : nil
    }

    static func lines(
        scanStatus: ScanStatus,
        selected: EstimateTotal,
        unselected: EstimateTotal,
        unavailable: EstimateTotal,
        otherVolumes: EstimateTotal
    ) -> [HeroStat] {
        [
            HeroStat(
                id: .selected,
                label: L("ui.safe_to_delete"),
                value: selected.formatted,
                help: nil,
                isStated: states(selected, scanStatus: scanStatus)
            ),
            HeroStat(
                id: .unselected,
                label: L("ui.left_to_you"),
                value: unselected.formatted,
                help: nil,
                isStated: states(unselected, scanStatus: scanStatus)
            ),
            HeroStat(
                id: .unavailable,
                label: L("ui.unavailable_here"),
                value: unavailable.formatted,
                help: L("ui.unavailable_here.detail"),
                isStated: scanStatus != .notScannedYet && unavailable.bytes > 0
            ),
            HeroStat(
                id: .otherVolumes,
                label: L("ui.other_volumes"),
                value: otherVolumes.formatted,
                help: L("ui.other_volumes.detail"),
                isStated: scanStatus != .notScannedYet && otherVolumes.bytes > 0
            )
        ]
    }

    private static func states(_ value: EstimateTotal, scanStatus: ScanStatus) -> Bool {
        switch scanStatus {
        case .notScannedYet: return false
        case .scanning: return value.bytes > 0
        case .complete, .stopped: return true
        }
    }
}
