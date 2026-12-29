import CleanerKit
import Foundation

extension MemoryHolder {
    func detailLine(now: Date = Date()) -> String? {
        switch kind {
        case .application, .program, .leftover, .family:
            return nil
        case .sharedService:
            return L("memory.simulator.services.detail")
        case .simulator, .androidDevice, .buildHelper:
            return Self.joined(detail, openedText(now: now))
        case .agentSession:
            let folder = detail.map { ($0 as NSString).abbreviatingWithTildeInPath }
            return Self.joined(folder, activityText(now: now) ?? openedText(now: now))
        }
    }

    func closableParts(now: Date = Date()) -> [MemoryHolder] {
        closableParts(idleBefore: now.addingTimeInterval(-ReliefFinder.sessionForgotten))
    }

    var project: String? {
        guard kind == .program, let detail else { return nil }
        return (detail as NSString).lastPathComponent
    }

    var fullName: String { [name, project].compactMap { $0 }.joined(separator: " · ") }

    var memberCount: Int { kind == .family ? parts.count : processes.count }

    var familyID: String? { kind == .family ? id : nil }

    var holdsSessions: Bool { parts.contains { $0.kind == .agentSession } }

    private func openedText(now: Date) -> String? {
        openedAt.map { L("memory.opened", RelativeAge.text(for: $0, now: now)) }
    }

    private func activityText(now: Date) -> String? {
        switch activity {
        case .working: return L("memory.session.working")
        case .idle(let since): return L("memory.session.idle", RelativeAge.text(for: since, now: now))
        case nil: return nil
        }
    }

    private static func joined(_ parts: String?...) -> String? {
        let present = parts.compactMap { $0 }
        return present.isEmpty ? nil : present.joined(separator: " · ")
    }
}
