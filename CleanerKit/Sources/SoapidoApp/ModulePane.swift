import CleanerKit
import ServiceManagement
import SwiftUI

struct ModulePane: View {
    @Environment(WindowState.self) private var windowState
    let module: CleanerStore.Module
    let onOpenAccess: () -> Void

    private var focusedGroupID: String? {
        guard windowState.focus?.moduleID == module.id else { return nil }
        return windowState.focus?.groupID
    }

    var body: some View {
        FocusScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ModuleSummaryStrip(module: module)
                if module.id == ScanModule.security.id {
                    ClamAVSection()
                }
                ModuleGroupsList(
                    module: module,
                    focusedGroupID: focusedGroupID,
                    onOpenAccess: onOpenAccess
                )
                ScanFootnotes(onOpenAccess: onOpenAccess, moduleIDs: [])
                    .padding(.top, 4)
            }
            .pageContent(underRule: true)
        }
    }
}

struct ModuleFooter: View {
    @Environment(CleanerStore.self) private var store
    let module: CleanerStore.Module

    var body: some View {
        switch module.dimension {
        case .disk where module.removesAnything:
            CleanupBar(
                selection: store.selectionCount(in: module),
                promise: store.cleanupPromise(in: module),
                isEnabled: module.state == .ready && !store.isCleaning
            ) {
                store.planCleanup(for: module)
            }
        case .startup:
            note(L("startup.open_settings.help")) {
                Button(L("startup.open_settings")) {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        case .security:
            note(L("security.action.none")) { EmptyView() }
        case .memory:
            note(L("plan.unsupported.signal")) { EmptyView() }
        case .disk:
            EmptyView()
        }
    }

    private func note<Action: View>(_ text: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 12) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .help(text)
                .layoutPriority(1)
            Spacer(minLength: 12)
            action()
        }
        .padding(.horizontal, Brand.pageInset)
        .padding(.vertical, 12)
        .background(.bar)
    }
}
