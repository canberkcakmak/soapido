@testable import CleanerKit
import Foundation
@testable import SoapidoApp

enum StagedMachine {
    static let mega: Int64 = 1_000_000
    static let giga: Int64 = 1_000_000_000
    static let totalBytes: Int64 = 994_662_584_320
    static let availableBytes: Int64 = 176_420_000_000
    static let installedMemory: Int64 = 51_539_607_552
    static let bootVolume = URL(fileURLWithPath: "/")
    static let scanLength: Duration = .milliseconds(42_800)

    static let bootVolumeReading = VolumeReading(
        url: bootVolume,
        name: "Macintosh HD",
        totalBytes: totalBytes,
        availableBytes: availableBytes,
        isInternal: true,
        isReadOnly: false,
        isBoot: true
    )

    struct DockerNotStaged: Error {}

    static let systemFacts = SystemFacts(
        chip: "Apple M4 Max",
        memoryBytes: installedMemory,
        systemVersion: "26.4",
        uptime: 4 * 86_400 + 7 * 3_600 + 23 * 60
    )

    static let handTicked: Set<String> = [
        "ai.claude-code.workspace",
        "ai.claude-code.payload",
        "ai.cursor.cache",
    ]

    static func date(daysAgo days: Double) -> Date {
        Date().addingTimeInterval(-days * 86_400)
    }

    static func cleaners(home: URL, now: Date) -> [any Cleaner] {
        let staged = processes(home: home, now: now)
        let running = staged.map(\.process)
        let ports = Dictionary(uniqueKeysWithValues: staged.map { ($0.process.pid, $0.ports) })
        let launches = Dictionary(uniqueKeysWithValues: staged.map { ($0.process.pid, $0.launch) })

        func module(_ module: ScanModule, _ items: [CleanupItem], duration: Duration) -> FixtureCleaner {
            FixtureCleaner(
                id: module.id,
                title: module.title,
                joinsDimensionCleanup: module != .uninstaller,
                items: items,
                duration: duration
            )
        }

        return [
            module(.cache, cacheRows(home: home), duration: scanLength),
            module(.userJunk, userJunkRows(home: home), duration: .seconds(6)),
            module(.aiResidue, aiRows(home: home), duration: .seconds(9)),
            module(.projectArtifacts, projectRows(home: home), duration: .seconds(12)),
            module(.docker, dockerRows(home: home), duration: .seconds(1)),
            module(.largeAndDuplicate, largeFileRows(home: home), duration: .seconds(8)),
            module(.browserPrivacy, browserRows(home: home), duration: .seconds(17)),
            module(.uninstaller, uninstallerRows(home: home), duration: .seconds(2)),
            DiskMapCleaner(
                homeDirectory: home,
                entersProtectedFolders: true,
                survey: .shared,
                roots: [DiskMapRoot(url: home, name: L("map.root.home"), kind: .home)]
            ),
            MemoryCleaner(readSnapshot: { memorySnapshot() }, readProcesses: { running }),
            DevServerCleaner(
                readProcesses: { running },
                listeningPorts: { ports[$0] ?? [] },
                readLaunch: { launches[$0] ?? ProcessLaunch() },
                now: { now }
            ),
        ]
    }
}
