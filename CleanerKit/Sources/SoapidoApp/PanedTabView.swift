import CleanerKit
import SwiftUI

struct PanedTabView<Custom: View>: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    let tab: AppTab
    let onOpenAccess: () -> Void
    var customModuleID: String?
    @ViewBuilder var custom: (CleanerStore.Module?) -> Custom

    private var paneID: String? { windowState.paneModuleID(in: tab) }

    private var module: CleanerStore.Module? { store.modules.first { $0.id == paneID } }

    var body: some View {
        TabScaffold(tab: tab, modules: module.map { [$0] } ?? []) {
            PanePicker(tab: tab)
        } content: {
            if paneID != nil, paneID == customModuleID {
                custom(module)
            } else if let module {
                ModulePane(module: module, onOpenAccess: onOpenAccess)
                    .id(module.id)
            } else {
                ScanPlaceholder(restingSymbolName: tab.symbolName)
            }
        } footer: {
            if let module, module.id != customModuleID {
                ModuleFooter(module: module)
            }
        }
    }
}

extension PanedTabView where Custom == EmptyView {
    init(tab: AppTab, onOpenAccess: @escaping () -> Void) {
        self.init(tab: tab, onOpenAccess: onOpenAccess, customModuleID: nil) { _ in EmptyView() }
    }
}
