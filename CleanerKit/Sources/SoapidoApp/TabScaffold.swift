import CleanerKit
import SwiftUI

struct TabScaffold<Picker: View, Content: View, Footer: View>: View {
    @Environment(CleanerStore.self) private var store
    let tab: AppTab
    let modules: [CleanerStore.Module]
    var onRescan: (() -> Void)?
    @ViewBuilder var picker: Picker
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: tab.title, subtitle: tab.purpose) {
                if !modules.isEmpty {
                    HStack(spacing: 8) {
                        ActivityLine(activity: store.activity(of: modules))
                        Button {
                            if let onRescan { onRescan() } else { store.rescan(modules) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(Brand.cardStroke, lineWidth: Brand.hairline))
                        }
                        .buttonStyle(.plain)
                        .help(L("ui.rescan"))
                        .disabled(store.isScanning || store.isBeingRead(modules) || store.isCleaning)
                    }
                }
            }
            picker
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .background(Brand.windowBackground)
        .environment(\.tabTint, tab.tint)
        .navigationTitle(AppInfo.name)
        .task(id: modules.map(\.id), priority: .userInitiated) {
            guard onRescan == nil, !tab.modules.isEmpty else { return }
            if modules.isEmpty { await store.scanIfNeeded() } else { await store.readNow(modules) }
        }
    }
}

extension TabScaffold where Picker == EmptyView {
    init(
        tab: AppTab,
        modules: [CleanerStore.Module],
        onRescan: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(
            tab: tab,
            modules: modules,
            onRescan: onRescan,
            picker: { EmptyView() },
            content: content,
            footer: footer
        )
    }
}

struct PanePicker: View {
    @Environment(WindowState.self) private var windowState
    let tab: AppTab

    var body: some View {
        @Bindable var windowState = windowState
        Picker(selection: Binding(
            get: { windowState.paneModuleID(in: tab) ?? "" },
            set: { windowState.paneModuleIDs[tab] = $0 }
        )) {
            ForEach(tab.modules) { module in
                Text(module.title).tag(module.id)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Brand.pageInset)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct ActivityLine: View {
    let activity: TabActivity

    var body: some View {
        // Refreshed by the clock, so the age stays true while the window is open.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            StatusChip(label: text(now: context.date), tint: isWorking ? Brand.accent : Brand.ready)
        }
    }

    private var isWorking: Bool {
        switch activity {
        case .scanning, .queued: return true
        case .measured, .notScannedYet: return false
        }
    }

    private func text(now: Date) -> String {
        switch activity {
        case .scanning(let title): return L("tab.activity.scanning", title)
        case .queued: return L("tab.activity.queued")
        case .notScannedYet: return L("tab.activity.never")
        case .measured(let date):
            return L("tab.activity.measured", RelativeAge.text(for: date, now: now))
        }
    }
}

struct CleanupBar: View {
    enum Verb {
        case clean
        case uninstall
        case quitAndUninstall
    }

    let selection: SelectionCount
    let promise: CleanupPromise
    var verb: Verb = .clean
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(L("ui.selected_count", selection.selected, selection.listed))
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: action) {
                Text(label)
                    .frame(minWidth: 140)
            }
            .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
            .disabled(!isEnabled || !(promise.isExecutable || verb == .quitAndUninstall))
        }
        .padding(.horizontal, Brand.pageInset)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var label: String {
        switch (verb, promise) {
        case (.quitAndUninstall, _): return L("uninstall.action.quit_first")
        case (_, .nothingSelected): return L("ui.no_selection")
        case (_, .nothingExecutable): return L("ui.unavailable_here")
        case (.uninstall, _): return L("uninstall.action")
        case (.clean, .here(let bytes)): return L("ui.clean_bytes", bytes.formatted)
        case (.clean, .elsewhere(let bytes)): return L("ui.clean_bytes.elsewhere", bytes.formatted)
        case (.clean, .split(let here, let elsewhere)):
            return L("ui.clean_bytes.split", here.formatted, elsewhere.formatted)
        }
    }
}
