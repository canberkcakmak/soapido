import CleanerKit
import SwiftUI

struct MainWindowView: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    @Environment(InstalledApplicationIndex.self) private var applicationIndex
    @Environment(MaintenanceModel.self) private var maintenance
    @Environment(OnboardingFlow.self) private var onboarding
    @State private var isHoveringSettings = false
    @AppStorage("window.showsTools") private var showsTools = false

    var body: some View {
        Group {
            if onboarding.isActive {
                OnboardingView()
            } else {
                mainSplit
            }
        }
        .transition(.opacity)
        .animation(Brand.slide, value: onboarding.isActive)
        .frame(minWidth: 900, minHeight: 620)
        .installsMainWindowOpener()
        .sheet(isPresented: isReportPresented) {
            ProblemReportSheet()
                .environment(store)
        }
        .onAppear(perform: DockPresence.windowOpened)
        .onDisappear(perform: DockPresence.windowClosed)
        .background(WindowFrameAutosave(name: MainWindowID.value))
    }

    private var mainSplit: some View {
        NavigationSplitView {
            List {
                BrandLockup(markSize: 64, nameSize: 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
                    .listRowSeparator(.hidden)

                Section {
                    ForEach([AppTab.overview, .cleanup, .space, .applications, .memory]) { tab in
                        tabRow(tab)
                    }
                }

                Section {
                    toolsRow
                    if toolsAreOpen {
                        ForEach([AppTab.network, .maintenance]) { tab in
                            tabRow(tab)
                        }
                        navRow(
                            .history,
                            title: L("history.title"),
                            symbol: "clock.arrow.circlepath",
                            badge: nil
                        )
                        navRow(
                            .access,
                            title: L("ui.access"),
                            symbol: "eye.slash",
                            badge: store.accessReport.isEmpty ? nil : "\(store.accessReport.unreadableFileCount)"
                        )
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(
                min: Brand.sidebarMinWidth,
                ideal: Brand.sidebarIdealWidth,
                max: Brand.sidebarMaxWidth
            )
            .safeAreaInset(edge: .bottom, spacing: 0) { settingsRow }
        } detail: {
            detail
        }
        .preparesStore()
        .sheet(isPresented: isCleanupPresented) {
            CleanupSheet()
                .environment(store)
        }
        .sheet(isPresented: isReliefPresented) {
            ReliefSheet()
                .environment(store)
        }
    }

    private var toolsAreOpen: Bool {
        switch windowState.sidebarSelection {
        case .tab(.network), .tab(.maintenance), .history, .access: return true
        case .tab: return showsTools
        }
    }

    private var toolsRow: some View {
        Button {
            withAnimation(Brand.settle) { showsTools.toggle() }
        } label: {
            SidebarRow(
                title: L("sidebar.tools"),
                symbol: "ellipsis.circle",
                badge: nil,
                isSelected: false,
                isOpen: toolsAreOpen
            )
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
        .listRowSeparator(.hidden)
    }

    private var isReportPresented: Binding<Bool> {
        Binding(
            get: { windowState.isReportPresented },
            set: { windowState.isReportPresented = $0 }
        )
    }

    private var isCleanupPresented: Binding<Bool> {
        Binding(
            get: { store.isCleanupPresented },
            set: { isPresented in
                if !isPresented { store.closeCleanup() }
            }
        )
    }

    private var isReliefPresented: Binding<Bool> {
        Binding(
            get: { store.relief.isPresented },
            set: { isPresented in
                if !isPresented { store.relief.dismiss() }
            }
        )
    }

    private func tabRow(_ tab: AppTab) -> some View {
        navRow(
            .tab(tab),
            title: tab.title,
            symbol: tab.symbolName,
            badge: TabCaption.badge(for: tab, store: store, index: applicationIndex)
        )
    }

    private func navRow(
        _ destination: SidebarSelection,
        title: String,
        symbol: String,
        badge: String?
    ) -> some View {
        Button {
            windowState.sidebarSelection = destination
        } label: {
            SidebarRow(
                title: title,
                symbol: symbol,
                badge: badge,
                isSelected: windowState.sidebarSelection == destination
            )
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
        .listRowSeparator(.hidden)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(windowState.sidebarSelection == destination ? .isSelected : [])
    }

    private var settingsRow: some View {
        VStack(spacing: 0) {
            Divider()
            SettingsLink {
                Label(L("settings.title"), systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(isHoveringSettings ? Brand.accentHover : .clear, in: Brand.control)
                    .singleTarget()
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .onHover { isHovering in
                withAnimation(Brand.snap) { isHoveringSettings = isHovering }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch windowState.sidebarSelection {
        case .tab(.overview): OverviewTabView(onOpenAccess: openAccess)
        case .tab(.cleanup): CleanupTabView(onOpenAccess: openAccess)
        case .tab(.applications): ApplicationsTabView(onOpenAccess: openAccess)
        case .tab(.space): SpaceTabView(onOpenAccess: openAccess)
        case .tab(.memory): MemoryTabView(onOpenAccess: openAccess)
        case .tab(.network): NetworkTabView()
        case .tab(.maintenance): MaintenanceTabView()
        case .history: HistoryView()
        case .access: AccessSectionView()
        }
    }

    private func openAccess() {
        windowState.sidebarSelection = .access
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let badge: String?
    let isSelected: Bool
    var isOpen: Bool?

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? Brand.accent : .secondary)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 5)
            if let isOpen {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            if let badge {
                Text(badge)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .padding(.horizontal, 10)
        .allowsHitTesting(false)
        .background(Brand.row.fill(isSelected ? Brand.rowSelected : isHovering ? Brand.rowHover : .clear))
        .contentShape(Brand.row)
        .onHover { isHovering = $0 }
    }
}
