import CleanerKit
import SwiftUI

struct CleanupTabView: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    let onOpenAccess: () -> Void

    private var modules: [CleanerStore.Module] { store.modules(in: .cleanup) }
    @State private var detail: GroupReference?

    private static let listWidth: CGFloat = 440

    var body: some View {
        TabScaffold(tab: .cleanup, modules: modules) {
            if modules.isEmpty {
                ScanPlaceholder(restingSymbolName: AppTab.cleanup.symbolName)
            } else {
                groups
            }
        } footer: {
            CleanupBar(
                selection: store.selectionCount(in: modules),
                promise: store.cleanupPromise(in: modules),
                isEnabled: !store.isCleaning && modules.contains { $0.state == .ready }
            ) {
                store.planCleanup(for: modules)
            }
        }
    }

    private var groups: some View {
        let shown = shownGroup
        return SideDetailLayout(
            isOpen: shown != nil,
            detailWidth: Self.detailWidth,
            inset: 24,
            onClose: { detail = nil }
        ) { _, listWidth in
            list.frame(width: listWidth)
        } detail: {
            if let shown {
                GroupDetail(module: shown.module, group: shown.group)
            }
        }
        .environment(\.groupDetail, GroupDetailRoute(shown: detail) { reference in
            detail = detail == reference ? nil : reference
        })
        .onAppear(perform: adoptFocus)
        .onChange(of: windowState.focus) { _, _ in adoptFocus() }
        .onChange(of: shown == nil) { _, isGone in
            if isGone { detail = nil }
        }
    }

    private var list: some View {
        FocusScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ForEach(modules) { module in
                    ModuleBlock(
                        module: module,
                        focusedGroupID: focusedGroupID(in: module),
                        onOpenAccess: onOpenAccess
                    )
                }
                ScanFootnotes(onOpenAccess: onOpenAccess, moduleIDs: AppTab.cleanup.moduleIDs)
            }
            .pageContent()
            .closesDetail { detail = nil }
        }
        .closesDetail { detail = nil }
    }

    private var shownGroup: (module: CleanerStore.Module, group: CleanerStore.Group)? {
        guard let detail,
              let module = modules.first(where: { $0.id == detail.moduleID }),
              let group = store.groups(in: module).first(where: { $0.id == detail.groupID })
        else { return nil }
        return (module, group)
    }

    private static func detailWidth(for width: CGFloat) -> CGFloat {
        max(width - listWidth - Brand.sideDetailGap, width / 2)
    }

    private func adoptFocus() {
        guard let focus = windowState.focus,
              let moduleID = focus.moduleID,
              let groupID = focus.groupID,
              modules.contains(where: { $0.id == moduleID })
        else { return }
        detail = GroupReference(moduleID: moduleID, groupID: groupID)
    }

    private func focusedGroupID(in module: CleanerStore.Module) -> String? {
        guard windowState.focus?.moduleID == module.id else { return nil }
        return windowState.focus?.groupID
    }
}
