import CleanerKit
import SwiftUI

struct SpaceTabView: View {
    @Environment(WindowState.self) private var windowState
    let onOpenAccess: () -> Void

    var body: some View {
        PanedTabView(
            tab: .space,
            onOpenAccess: onOpenAccess,
            customModuleID: DiskMapCleaner.moduleID
        ) { module in
            if let module {
                DiskMapModuleView(
                    module: module,
                    onOpenGroup: { moduleID, groupID in
                        windowState.open(moduleID: moduleID, groupID: groupID)
                    },
                    onOpenAccess: onOpenAccess
                )
            } else {
                ScanPlaceholder(restingSymbolName: AppTab.space.symbolName)
            }
        }
    }
}
