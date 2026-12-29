import CleanerKit
import Foundation

struct StartupControl: Equatable {
    let label: String
    let domain: LaunchdDomain
    let isOn: Bool
    let canSwitchOff: Bool

    var key: String { Self.key(label: label, domain: domain) }

    static func key(label: String, domain: LaunchdDomain) -> String {
        "\(domain.rawValue)/\(label)"
    }
}

struct StartupSummary: Equatable {
    let listed: Int
    let switchable: Int
    let switchedOff: Int

    var figures: ModuleCountSummary {
        ModuleCountSummary(
            figures: [
                CountFigure(id: "listed", value: listed, label: L("startup.summary.listed")),
                CountFigure(
                    id: "switchable",
                    value: switchable,
                    label: L("startup.summary.switchable"),
                    isAccented: true
                ),
                CountFigure(id: "off", value: switchedOff, label: L("startup.summary.off")),
            ],
            caption: L("startup.glance.caption", switchable)
        )
    }
}

extension CleanerStore {
    func startupControl(of item: CleanupItem) -> StartupControl? {
        guard case .startupSwitch(let label, let domain, let isOn) = item.method else { return nil }
        return StartupControl(
            label: label,
            domain: domain,
            isOn: startupStates[StartupControl.key(label: label, domain: domain)] ?? isOn,
            canSwitchOff: !StartupCatalogue.isAppleOwned(label)
        )
    }

    func isStartupBusy(_ item: CleanupItem) -> Bool {
        guard let control = startupControl(of: item) else { return false }
        return busyStartupIDs.contains(control.key)
    }

    func startupError(for item: CleanupItem) -> String? {
        startupControl(of: item).flatMap { startupErrors[$0.key] }
    }

    func startupSummary(in module: Module) -> StartupSummary {
        let controls = module.items.compactMap { startupControl(of: $0) }
        return StartupSummary(
            listed: module.displayedItemCount,
            switchable: controls.count,
            switchedOff: controls.filter { !$0.isOn }.count
        )
    }
}
