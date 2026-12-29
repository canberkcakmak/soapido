import CleanerKit
import SwiftUI

struct MemoryTabView: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    let onOpenAccess: () -> Void

    private var modules: [CleanerStore.Module] { store.modules(in: AppTab.memory) }

    private func focusedGroupID(in module: CleanerStore.Module) -> String? {
        windowState.focus?.moduleID == module.id ? windowState.focus?.groupID : nil
    }

    var body: some View {
        TabScaffold(tab: .memory, modules: modules) {
            FocusScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    StatusGrid()
                    if modules.isEmpty {
                        ScanPlaceholder(restingSymbolName: AppTab.memory.symbolName)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(modules) { module in
                        if module.id == ScanModule.memory.id {
                            MemoryProcessList(
                                module: module,
                                focusedGroupID: focusedGroupID(in: module),
                                onOpenAccess: onOpenAccess
                            )
                        } else {
                            ModuleBlock(
                                module: module,
                                focusedGroupID: focusedGroupID(in: module),
                                onOpenAccess: onOpenAccess
                            )
                        }
                    }
                }
                .pageContent()
            }
        } footer: {
            EmptyView()
        }
    }
}
