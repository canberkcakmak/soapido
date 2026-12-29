import AppKit
import CleanerKit
import SwiftUI

struct SecurityFinding: Equatable {
    let subject: FindingSubject
    let standing: FindingStanding
    let location: String?
    let facts: [CleanupDetail]
    let meaning: String?
    let limitation: String?
    let doors: [SecurityDoor]

    static let locationDetailIDs: Set<String> = ["location", "found-in"]

    static func sharedLimitation(of items: [CleanupItem]) -> String? {
        let reasons = items.map(\.method.notRemovableReason)
        guard let first = reasons.first, let shared = first, reasons.count > 1,
              reasons.allSatisfy({ $0 == shared })
        else { return nil }
        return shared
    }

    static func of(_ item: CleanupItem, canOpenStartupModule: Bool) -> SecurityFinding {
        let finding = item.finding ?? Finding(subject: .note, standing: .stated)
        let location = item.path?.path.displayedFilePath
        return SecurityFinding(
            subject: finding.subject,
            standing: finding.standing,
            location: location,
            facts: location == nil
                ? item.details
                : item.details.filter { !locationDetailIDs.contains($0.id) },
            meaning: item.displayedWarning,
            limitation: item.method.notRemovableReason,
            doors: doors(
                subject: finding.subject,
                path: item.path,
                canOpenStartupModule: canOpenStartupModule
            )
        )
    }

    private static func doors(
        subject: FindingSubject,
        path: URL?,
        canOpenStartupModule: Bool
    ) -> [SecurityDoor] {
        switch subject {
        case .application:
            return path.map { [.showInFinder($0)] } ?? []
        case .startupItem:
            let finder = path.map { [SecurityDoor.showInFinder($0)] } ?? []
            return finder + (canOpenStartupModule ? [.startupModule] : [])
        case .macosSetting:
            return [.privacySettings]
        case .macosReading, .note:
            return []
        }
    }
}

enum SecurityDoor: Equatable, Identifiable {
    case showInFinder(URL)
    case startupModule
    case privacySettings

    var id: String {
        switch self {
        case .showInFinder: return "finder"
        case .startupModule: return "startup"
        case .privacySettings: return "settings"
        }
    }

    var label: String {
        switch self {
        case .showInFinder: return L("security.door.finder")
        case .startupModule: return L("security.door.startup")
        case .privacySettings: return L("security.door.settings")
        }
    }

    var symbolName: String {
        switch self {
        case .showInFinder: return "folder"
        case .startupModule: return "switch.2"
        case .privacySettings: return "gearshape"
        }
    }
}

struct SecurityFindingRow: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    let item: CleanupItem
    var showsLimitation = true

    private var finding: SecurityFinding {
        SecurityFinding.of(
            item,
            canOpenStartupModule: store.modules.contains { $0.dimension == .startup }
        )
    }

    var body: some View {
        let finding = self.finding
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: GroupSymbol.name(for: item.groupID ?? ""))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Brand.trackFill, in: Brand.control)

            VStack(alignment: .leading, spacing: 8) {
                header(finding)
                if !finding.facts.isEmpty { record(finding.facts) }
                if let meaning = finding.meaning { self.meaning(meaning, finding.standing) }
                closing(finding)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
    }

    private func header(_ finding: SecurityFinding) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                StandingBadge(standing: finding.standing)
            }
            if let location = finding.location {
                Text(location)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
    }

    private func record(_ facts: [CleanupDetail]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(facts) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(fact.label)
                        .foregroundStyle(.tertiary)
                        .frame(width: 116, alignment: .leading)
                    Text(fact.value)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.caption)
            }
        }
        .padding(10)
        .background(Brand.canvas, in: Brand.control)
    }

    private func meaning(_ sentence: String, _ standing: FindingStanding) -> some View {
        Text(sentence)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 11.5)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(standing.tint)
                    .frame(width: 2.5)
            }
    }

    @ViewBuilder
    private func closing(_ finding: SecurityFinding) -> some View {
        let limitation = showsLimitation ? finding.limitation : nil
        if limitation != nil || !finding.doors.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let limitation {
                    Text(limitation)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !finding.doors.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(finding.doors) { door in
                            DoorButton(door: door) { open(door) }
                        }
                        // Without it, an expanded group keeps a core busy for as long as the screen is open.
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func open(_ door: SecurityDoor) {
        switch door {
        case .showInFinder(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .startupModule:
            windowState.open(moduleID: ScanModule.startup.id)
        case .privacySettings:
            NSWorkspace.shared.open(SystemSettingsPane.privacyAndSecurity.url)
        }
    }
}

private struct DoorButton: View {
    let door: SecurityDoor
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label(door.label, systemImage: door.symbolName)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isHovering ? Brand.accentHover : Brand.trackFill,
                    in: Brand.control
                )
                .contentShape(Brand.control)
        }
        .buttonStyle(.plain)
        .onHover { hovering in isHovering = hovering }
    }
}

private struct StandingBadge: View {
    let standing: FindingStanding

    var body: some View {
        if let label = standing.label {
            HStack(spacing: 5) {
                Image(systemName: standing.symbolName)
                Text(label)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(standing.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(standing.wash, in: Capsule())
            .fixedSize()
        }
    }
}
