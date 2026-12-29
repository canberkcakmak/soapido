import CleanerKit
import Foundation
@testable import SoapidoApp

extension StagedMachine {
    @MainActor
    static func growthModel(home: URL) -> DiskGrowthModel {
        let now = Date()
        let model = DiskGrowthModel(log: DiskSnapshotLog(folder: URL(fileURLWithPath: "/nonexistent")), weigh: { nil })
        model.show([
            snapshot(home, takenAt: now.addingTimeInterval(-7 * 86_400), free: 176, simulators: 14, builds: 9, downloads: 6, caches: 11),
            snapshot(home, takenAt: now.addingTimeInterval(-86_400), free: 139, simulators: 22, builds: 14, downloads: 7, caches: 19),
            snapshot(home, takenAt: now.addingTimeInterval(-1_500), free: 98, simulators: 41, builds: 28, downloads: 16, caches: 13),
        ])
        return model
    }

    private static func snapshot(
        _ home: URL, takenAt: Date, free: Int64, simulators: Int64, builds: Int64, downloads: Int64, caches: Int64
    ) -> DiskSnapshot {
        let library = home.path + "/Library"
        let xcode = library + "/Developer/Xcode"
        let developer = simulators + builds
        return DiskSnapshot(takenAt: takenAt, freeBytes: free * giga, sawPrivateFolders: true, folders: [
            library + "/Developer/CoreSimulator/Devices": simulators,
            library + "/Developer/CoreSimulator": simulators,
            xcode + "/DerivedData": builds,
            xcode: builds,
            library + "/Developer": developer,
            library + "/Caches": caches,
            library: developer + caches,
            home.path + "/Downloads": downloads,
            home.path: developer + caches + downloads,
        ].mapValues { $0 * giga })
    }
}
