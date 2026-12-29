import AppKit
import CleanerKit
import SwiftUI

struct PermissionList: View {
    @Environment(Preferences.self) private var preferences
    @Environment(CleanerStore.self) private var store

    @State private var entries: [PermissionEntry] = []

    var body: some View {
        GlanceSection(title: L("permission.title"), note: L("permission.intro")) {
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Divider().opacity(Brand.quietRuleOpacity)
                    }
                    if entry.url != nil, entries[index - 1].url == nil {
                        groupHeader
                    }
                    PermissionRow(entry: entry, onGrant: grantPersonalFolders)
                        .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 16)
            .cardSurface()
        }
        .onAppear(perform: reload)
        .onChange(of: preferences.scansProtectedFolders) { _, _ in reload() }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in reload() }
    }

    private var groupHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("permission.personal_folders"))
                .font(.caption.weight(.semibold))
            Text(L("permission.folder.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
        .padding(.bottom, 2)
    }

    private func reload() {
        let hadFullDisk = Self.fullDiskAccess(in: entries)
        entries = PermissionInventory().entries(
            personalFoldersOn: preferences.scansProtectedFolders
        )
        if let hadFullDisk, hadFullDisk != .granted,
           Self.fullDiskAccess(in: entries) == .granted, store.hasScanned {
            Task { await store.rescanUnderNewRules() }
        }
    }

    private static func fullDiskAccess(in entries: [PermissionEntry]) -> PermissionStatus? {
        entries.first { $0.gate == .fullDiskAccess }?.status
    }

    private func grantPersonalFolders() {
        guard let asking = PersonalFolderAnswer.record(true, in: preferences) else { return }
        Task {
            await asking.value
            reload()
            await store.rescanUnderNewRules()
        }
    }
}

private struct PermissionRow: View {
    let entry: PermissionEntry
    let onGrant: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: entry.url == nil ? "externaldrive.badge.person.crop" : "folder")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Brand.accent)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.callout.weight(.semibold))
                if entry.url == nil {
                    Text(L("permission.full_disk_access.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if entry.status != .granted {
                        QuitPromptHint()
                            .font(.caption)
                            .padding(.top, 2)
                    }
                }
            }
            Spacer(minLength: 12)
            Text(Self.word(for: entry.status))
                .font(.callout)
                .foregroundStyle(entry.status == .granted ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.attention))
            action
        }
    }

    @ViewBuilder
    private var action: some View {
        switch entry.status {
        case .granted:
            EmptyView()
        case .notAsked where entry.url != nil:
            Button(L("permission.grant"), action: onGrant)
                .controlSize(.small)
        case .denied, .notAsked, .undetermined:
            Button(L("access.settings.open"), action: FullDiskAccessSettings.open)
                .controlSize(.small)
        }
    }

    private static func word(for status: PermissionStatus) -> String {
        switch status {
        case .granted: return L("permission.status.granted")
        case .denied: return L("permission.status.denied")
        case .notAsked: return L("permission.status.not_asked")
        case .undetermined: return L("permission.status.undetermined")
        }
    }
}
