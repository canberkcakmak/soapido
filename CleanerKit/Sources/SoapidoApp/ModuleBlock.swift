import CleanerKit
import SwiftUI

struct ModuleGroupsList: View {
    @Environment(CleanerStore.self) private var store
    let module: CleanerStore.Module
    var groups: [CleanerStore.Group]?
    var compact = false
    var focusedGroupID: String?
    let onOpenAccess: () -> Void

    private var shownGroups: [CleanerStore.Group] { groups ?? store.groups(in: module) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !module.failures.isEmpty {
                ModuleFailureBanner(failures: module.failures)
            }
            if shownGroups.isEmpty {
                if compact {
                    ModuleStateLine(module: module, onOpenAccess: onOpenAccess)
                } else {
                    ModuleStateView(module: module, onOpenAccess: onOpenAccess)
                        .frame(maxWidth: .infinity, minHeight: 260)
                }
            } else {
                ForEach(actionableGroups) { group in
                    card(for: group)
                }
                if !noteGroups.isEmpty {
                    NoteGroups(
                        count: noteGroups.count,
                        startsOpen: noteGroups.contains { $0.id == focusedGroupID }
                    ) {
                        ForEach(noteGroups) { group in
                            card(for: group)
                        }
                    }
                }
            }
        }
    }

    private func card(for group: CleanerStore.Group) -> some View {
        GroupCard(module: module, group: group, startsOpen: group.id == focusedGroupID)
            .id(ScreenFocus(moduleID: module.id, groupID: group.id).anchor)
    }

    private func isNote(_ group: CleanerStore.Group) -> Bool {
        module.dimension == .disk && !group.items.contains { $0.risk.isSelectable }
    }

    private var actionableGroups: [CleanerStore.Group] { shownGroups.filter { !isNote($0) } }
    private var noteGroups: [CleanerStore.Group] { shownGroups.filter(isNote) }
}

struct ModuleBlock: View {
    @Environment(CleanerStore.self) private var store
    @Environment(\.tabTint) private var tabTint
    let module: CleanerStore.Module
    var focusedGroupID: String?
    let onOpenAccess: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                MonoLabel(
                    text: module.title,
                    symbol: module.symbolName,
                    tint: ScanModule(rawValue: module.id)?.tint ?? tabTint
                )
                Spacer(minLength: 12)
                caption
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ModuleGroupsList(
                module: module,
                compact: true,
                focusedGroupID: focusedGroupID,
                onOpenAccess: onOpenAccess
            )
        }
        .id(ScreenFocus(moduleID: module.id).anchor)
    }

    @ViewBuilder
    private var caption: some View {
        switch module.state {
        case .scanning:
            RunningCount(module: module)
        case .ready where module.dimension.measuresBytes && module.removesAnything:
            let found = store.estimatedBytes(in: module)
            Text(found.bytes > 0 ? L("module.caption.found", found.formatted) : TabCaption.nothingFound(in: [module]))
        case .ready:
            Text(L("ui.item_count", module.displayedItemCount))
        default:
            EmptyView()
        }
    }
}

struct ModuleStateLine: View {
    @Environment(CleanerStore.self) private var store
    let module: CleanerStore.Module
    let onOpenAccess: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
            Text(sentence)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var symbol: String {
        switch module.state {
        case .ready: return "checkmark.circle"
        case .scanning: return "hourglass"
        case .stopped, .unavailable: return "minus.circle"
        case .needsPermission: return "lock"
        }
    }

    private var sentence: String {
        switch module.state {
        case .ready:
            return module.failures.isEmpty ? L("module.empty.body") : L("module.empty.partial")
        case .scanning: return L("ui.scan_in_progress.module_detail")
        case .stopped: return L("module.stopped.title")
        case .unavailable(let reason): return reason
        case .needsPermission(let name): return L("module.permission.title", name)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch module.state {
        case .needsPermission:
            Button(L("access.open"), action: onOpenAccess)
                .controlSize(.small)
        case .unavailable:
            if let recovery = ModuleRecovery.offer(forModuleID: module.id) {
                Button(recovery.title, action: recovery.perform)
                    .controlSize(.small)
            }
        case .ready, .scanning, .stopped:
            EmptyView()
        }
    }
}

private struct NoteGroups<Content: View>: View {
    let count: Int
    var startsOpen = false
    @ViewBuilder var content: Content

    @State private var isExpandedByHand: Bool?

    private var isExpanded: Bool { isExpandedByHand ?? startsOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(Brand.snap) { isExpandedByHand = !isExpanded }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                    Text(L("module.notes.count", count))
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? Brand.disclosureTurn : 0))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .singleTarget()
            }
            .buttonStyle(.plain)
            if isExpanded {
                content
            }
        }
    }
}
