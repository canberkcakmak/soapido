import CleanerKit
import SwiftUI

struct AccessSectionView: View {
    @Environment(CleanerStore.self) private var store

    private var report: AccessReport { store.accessReport }

    private static let order: [AccessObstacle.Kind] = [
        .privacyControl, .ownership, .systemProtected, .unknown,
    ]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("ui.access"), subtitle: L("access.purpose"))
            page
        }
        .background(Brand.windowBackground)
        .navigationTitle(AppInfo.name)
    }

    private var page: some View {
        FocusScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PermissionList()
                GlanceSection(title: L("access.title")) { blocked }
            }
            .pageContent()
        }
    }

    @ViewBuilder
    private var blocked: some View {
        if !store.hasScanned {
            unscanned
        } else if report.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(L("access.empty.title"), systemImage: "checkmark.circle")
                Text(L("access.empty.body"))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                summary
                ForEach(Self.order, id: \.self) { kind in
                    let obstacles = report.obstacles(of: kind)
                    if !obstacles.isEmpty {
                        card(kind, obstacles: obstacles)
                    }
                }
            }
        }
    }

    private var unscanned: some View {
        Text(L("ui.no_scan_yet.detail"))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("access.count", report.unreadableFileCount))
                .font(.title3.weight(.semibold))
            Text(L("access.cost"))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if report.isTruncated {
                Text(L("access.truncated"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func card(_ kind: AccessObstacle.Kind, obstacles: [AccessObstacle]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title(of: kind))
                    .font(.headline)
                Text(explanation(of: kind))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            if kind == .privacyControl, report.fullDiskAccessWouldHelp {
                remedy
                    .padding(.horizontal, 12)
            }

            Divider()

            let causesDiffer = AccessObstacle.causesDiffer(among: obstacles)
            VStack(spacing: 0) {
                ForEach(obstacles) { obstacle in
                    AccessObstacleRow(obstacle: obstacle, showsSystemReason: causesDiffer)
                    if obstacle.id != obstacles.last?.id {
                        Divider().padding(.leading, 12)
                    }
                }
            }
            .padding(.bottom, 6)
        }
        .cardSurface()
    }

    private var remedy: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(L("access.settings.open"), action: FullDiskAccessSettings.open)
            .buttonStyle(PrimaryCapsuleStyle(isCompact: true))

            Text(L("access.settings.manual", SystemSettingsPane.fullDiskAccess.displayedPath))
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            QuitPromptHint()
                .font(.caption)
            if report.codeSignature == .unsigned {
                Text(L("access.unsigned_build"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func title(of kind: AccessObstacle.Kind) -> String {
        switch kind {
        case .privacyControl: return L("access.kind.privacy.title")
        case .systemProtected: return L("access.kind.system.title")
        case .ownership: return L("access.kind.ownership.title")
        case .unknown: return L("access.kind.unknown.title")
        }
    }

    private func explanation(of kind: AccessObstacle.Kind) -> String {
        switch kind {
        case .privacyControl:
            if report.fullDiskAccessWouldHelp { return L("access.kind.privacy.body") }
            return report.fullDiskAccess == .granted
                ? L("access.kind.privacy.granted")
                : L("access.kind.privacy.undetermined")
        case .systemProtected: return L("access.kind.system.body")
        case .ownership: return L("access.kind.ownership.body")
        case .unknown: return L("access.kind.unknown.body")
        }
    }
}
