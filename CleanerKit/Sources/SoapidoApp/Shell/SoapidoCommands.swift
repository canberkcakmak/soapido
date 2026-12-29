import CleanerKit
import SwiftUI

struct SoapidoCommands: Commands {
    let store: CleanerStore
    let windowState: WindowState
    let updater: AppUpdater

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(L("menu.about")) { AboutPanel.present() }
            CheckForUpdatesButton(updater: updater) {
                Text(L("menu.check_for_updates"))
            }
        }

        emptiedGroups

        CommandGroup(replacing: .help) {
            ReportProblemButton(store: store, windowState: windowState)
        }

        SidebarCommands()

        CommandMenu(L("menu.scan")) {
            Button(L("menu.rescan")) { store.startRefresh() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!store.canStartScan)
        }

        CommandMenu(L("menu.go")) {
            ForEach(Array(AppTab.allCases.enumerated()), id: \.element) { index, tab in
                Button(tab.title) { show(.tab(tab)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }

        // Replaces SwiftUI's automatic entry, which would appear twice.
        CommandGroup(replacing: .singleWindowList) {
            Button(L("menu.window.main")) { _ = MainWindowPresenter.shared.show() }
                .keyboardShortcut("0", modifiers: .command)
        }
    }

    private var emptiedGroups: some Commands {
        Group {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .saveItem) {}
            CommandGroup(replacing: .importExport) {}
            CommandGroup(replacing: .printItem) {}
            CommandGroup(replacing: .toolbar) {}
        }
    }

    /// No documents and no toolbar, so these menu items would do nothing.
    private func show(_ selection: SidebarSelection) {
        windowState.sidebarSelection = selection
        MainWindowPresenter.shared.show()
    }
}
