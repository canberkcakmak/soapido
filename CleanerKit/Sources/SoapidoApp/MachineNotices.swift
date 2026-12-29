import CleanerKit
import Foundation

struct MachineNotice: Equatable {
    enum Kind: String, CaseIterable {
        case memory
        case disk

        var destination: WindowDestination {
            switch self {
            case .memory: return .module(ScanModule.memory.id)
            case .disk: return .screen(.tab(.cleanup))
            }
        }
    }

    let kind: Kind
    let title: String
    let body: String
    var restartBundlePath: String?
    var offersRelief = false
}

enum MachineNotices {
    static let quietPeriod: TimeInterval = 12 * 60 * 60
    static let reminderPeriod: TimeInterval = 24 * 60 * 60

    static func current(
        memory: MemoryReading?,
        disk: DiskReading?,
        heaviest: MemoryHolder?,
        docker: DockerMemory?,
        idleBytes: Int64 = 0,
        reclaimableBytes: Int64,
        now: Date
    ) -> [MachineNotice] {
        var notices: [MachineNotice] = []
        if let memory, let headline = PanelAlerts.memoryHeadline(memory) {
            notices.append(idleBytes > 0
                ? MachineNotice(
                    kind: .memory,
                    title: headline.text,
                    body: L("notice.memory.idle", idleBytes.formattedBytes),
                    offersRelief: true
                )
                : MachineNotice(
                    kind: .memory,
                    title: headline.text,
                    body: memoryBody(heaviest: heaviest, docker: docker, now: now),
                    restartBundlePath: restartable(heaviest)?.bundlePath
                ))
        }
        if let disk, PanelAlerts.diskSeverity(disk) != nil {
            notices.append(MachineNotice(
                kind: .disk,
                title: L("alert.disk.low", disk.freeBytes.formattedBytes),
                body: reclaimableBytes > 0
                    ? L("notice.disk.reclaimable", reclaimableBytes.formattedBytes)
                    : L("notice.disk.look")
            ))
        }
        return notices
    }

    static func shouldSay(wasActive: Bool, lastSaidAt: Date?, now: Date) -> Bool {
        guard let lastSaidAt else { return !wasActive }
        return now.timeIntervalSince(lastSaidAt) >= (wasActive ? reminderPeriod : quietPeriod)
    }

    private static func restartable(_ holder: MemoryHolder?) -> MemoryHolder? {
        guard let holder, holder.bundlePath != nil, holder.canEnd, !holder.isDocker else { return nil }
        return holder
    }

    private static func memoryBody(heaviest: MemoryHolder?, docker: DockerMemory?, now: Date) -> String {
        guard let heaviest else { return L("notice.memory.look") }
        let size = heaviest.footprintBytes.formattedBytes
        if heaviest.isDocker, let docker {
            return L("notice.memory.docker", size, docker.containersUsedBytes.formattedBytes)
        }
        if restartable(heaviest) != nil, let opened = heaviest.openedAt {
            return L("notice.memory.app", heaviest.name, size, RelativeAge.text(for: opened, now: now))
        }
        return L("notice.memory.program", heaviest.fullName, size)
    }
}
