import AppKit
import CleanerKit
import SwiftUI

struct MenuContentView: View {
    @Environment(CleanerStore.self) private var store
    @Environment(WindowState.self) private var windowState
    @Environment(Preferences.self) private var preferences
    @Environment(LiveGaugeClock.self) private var gauges
    @Environment(AppUpdater.self) private var updater

    @State private var watch = HolderWatch()
    private static let listedHolders = 3

    @ViewBuilder
    private var memory: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    memoryTitle
                    Spacer(minLength: 6)
                    if let swap = gauges.readings.memory.value?.swapUsedBytes, swap > 0 {
                        Text(L("memory.swap.title", swap.formattedBytes))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                memoryTitle
            }

            ForEach(watch.lines(by: .memory, limit: Self.listedHolders)) { line in
                holderRow(line.holder)
            }

            if let processError = store.processError {
                Text(processError)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .watchesWhileVisible(start: { watch.start(reading: store.readHolders) }, stop: watch.stop)
        .onAppear { store.refreshHelperState() }
    }

    private var memoryTitle: some View {
        MonoLabel(text: L("menu.memory.title"), tint: .secondary, tracking: 0.5)
    }

    @ViewBuilder
    private func holderRow(_ holder: MemoryHolder) -> some View {
        if let familyID = holder.familyID {
            Button {
                windowState.show(.module(ScanModule.memory.id, groupID: familyID))
                MainWindowPresenter.shared.show()
            } label: {
                HStack(spacing: 8) {
                    holderText(holder)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 14)
                }
                .font(.caption)
                .singleTarget()
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 8) {
                holderText(holder)
                endButton(holder)
            }
            .font(.caption)
        }
    }

    @ViewBuilder
    private func holderText(_ holder: MemoryHolder) -> some View {
        HolderIcon(holder: holder, size: 14)
        Text(holder.fullName)
            .lineLimit(1)
            .truncationMode(.middle)
        if holder.memberCount > 1 {
            Text(L("memory.holder.count", holder.memberCount))
                .foregroundStyle(.tertiary)
        }
        Spacer(minLength: 6)
        Text(holder.footprintBytes.formattedBytes)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func endButton(_ holder: MemoryHolder) -> some View {
        Group {
            if holder.canEnd {
                ConfirmingButton {
                    Task {
                        await store.end(holder)
                        await watch.refresh(reading: store.readHolders)
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                } armed: {
                    ArmedEndChip()
                }
                .help(holder.bundlePath == nil
                    ? L("menu.memory.end", holder.fullName)
                    : L("memory.holder.quit", holder.name))
            }
        }
        .frame(minWidth: 14)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if store.isCleanupPresented {
                PanelCleanupFlow()
            } else if store.relief.isPresented {
                ReliefFlow(isCompact: true)
            } else {
                resources

                alertsCard

                MenuGaugeStrip()

                memory
            }

            footer
        }
        .padding(16)
        .frame(width: 330)
        .background(Brand.windowBackground)
        .preparesStore()
    }

    private var alerts: [PanelAlert] {
        let forgotten = store.modules
            .first { $0.id == ScanModule.devServers.id }?
            .items.filter { $0.risk == .off } ?? []
        return PanelAlerts.alerts(
            readings: gauges.readings,
            processorHistory: gauges.history[.processor] ?? [],
            forgottenProcesses: forgotten.count,
            forgottenGroupID: forgotten.first?.groupID,
            unreadableFiles: store.accessReport.isEmpty ? 0 : store.accessReport.unreadableFileCount,
            waitingUpdate: updater.waitingVersion,
            heaviestHolder: watch.latest?.holders.first,
            busiest: watch.lines(by: .processor, limit: 1).first,
            idleBytes: store.relief.idleBytes,
            helperNeedsApproval: store.helperState == .needsApproval
        )
    }

    private var resources: some View {
        Card(padding: 12) {
            VStack(spacing: 12) {
                PanelResourceRow(
                    title: L("gauge.disk"),
                    state: store.availableBytes.map { L("ui.free_bytes", $0.formattedBytes) } ?? ""
                ) {
                    DiskRing(
                        usedBytes: store.usedBytes,
                        totalBytes: store.totalBytes,
                        reclaimable: store.selectedBytes(inDimension: .disk),
                        isScanning: store.isScanning,
                        diameter: Brand.panelRingDiameter
                    )
                } action: {
                    cleanup
                }
                Divider().opacity(Brand.quietRuleOpacity)
                PanelResourceRow(
                    title: L("gauge.memory"),
                    state: gauges.readings.memory.value.map {
                        L("relief.used.percent", L("gauge.percent", MenuGauges.percentage($0.usedFraction)))
                    } ?? ""
                ) {
                    MemoryRing(
                        load: gauges.readings.memory.value.map(MemoryLoad.init),
                        idleBytes: store.relief.idleBytes,
                        diameter: Brand.panelRingDiameter
                    )
                } action: {
                    RelieveMemoryButton(isCompact: true, fillsWidth: true)
                }
            }
        }
        .watchesWhileVisible(start: store.relief.startWatching, stop: store.relief.stopWatching)
    }

    @ViewBuilder
    private var alertsCard: some View {
        let alerts = alerts
        Card(padding: 12) {
            if alerts.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(Brand.ready)
                    Text(L("alert.none"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    MonoLabel(
                        text: L("alert.title"),
                        symbol: "exclamationmark.triangle.fill",
                        tint: tint(of: alerts[0].severity)
                    )
                    ForEach(alerts) { alert in
                        alertRow(alert)
                    }
                }
            }
        }
    }

    private func alertRow(_ alert: PanelAlert) -> some View {
        Button {
            switch alert.action {
            case .open(let destination):
                windowState.show(destination)
                MainWindowPresenter.shared.show()
            case .showUpdate:
                updater.checkForUpdates()
            case .relieveMemory:
                Task { await store.openRelief() }
            case .allowHelper:
                Task { await store.purgeMemory() }
            case nil:
                break
            }
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(tint(of: alert.severity))
                    .frame(width: 6, height: 6)
                Image(systemName: alert.symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(alert.text)
                    .font(.system(size: 12))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if alert.action != nil {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .singleTarget()
        }
        .buttonStyle(.plain)
    }

    private func tint(of severity: PanelAlert.Severity) -> Color {
        switch severity {
        case .critical: return Brand.danger
        case .warning: return Brand.attention
        case .info: return Brand.neutralTint
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button {
                MainWindowPresenter.shared.show()
            } label: {
                Text(L("ui.open_app"))
            }
            .buttonStyle(SecondaryCapsuleStyle())

            Spacer(minLength: 0)

            Button {
                store.startRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .disabled(!store.canStartScan)
            .help(L("ui.rescan"))

            CheckForUpdatesButton(updater: updater) {
                Image(systemName: "arrow.down.circle")
            }
            .buttonStyle(.plain)
            .help(L("menu.check_for_updates"))

            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .help(L("settings.title"))
            .simultaneousGesture(TapGesture().onEnded {
                NSApp.activate(ignoringOtherApps: true)
            })

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.plain)
            .help(L("ui.quit"))
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var cleanup: some View {
        let selected = store.selectedBytes(inDimension: .disk)
        let hasRoutine = preferences.hasRoutine
        Button {
            if hasRoutine {
                store.applyRoutine(
                    groupIDs: preferences.routineGroupIDs,
                    inDimension: .disk
                )
            }
            store.planCleanup(inDimension: .disk)
        } label: {
            Text(label(hasRoutine: hasRoutine, selected: selected))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
        .disabled(
            store.isScanning || store.isCleaning || (!hasRoutine && selected.bytes == 0)
        )

        if let sentence = status {
            Text(sentence)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func label(hasRoutine: Bool, selected: EstimateTotal) -> String {
        if hasRoutine { return L("routine.run") }
        return selected.bytes > 0 ? L("ui.clean_bytes", selected.formatted) : L("ui.clean")
    }

    private var status: String? {
        switch store.scanStatus {
        case .notScannedYet: return L("ui.no_scan_yet")
        case .scanning:
            guard let last = store.lastScan else { return L("ui.first_scan") }
            return L("menu.last_scan", RelativeAge.text(for: last.finishedAt), last.safe.formatted)
        case .stopped: return L("ui.scan_stopped")
        case .complete:
            return store.selectedBytes(inDimension: .disk).bytes > 0
                ? nil
                : L("ui.no_selection")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            BrandLockup(markSize: 40, nameSize: 20)
            Spacer(minLength: 0)
            if !store.removalTotals.isEmpty {
                Text(L("menu.lifetime", store.removalTotals.bytes.formattedBytes))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PanelResourceRow<Ring: View, Action: View>: View {
    let title: String
    let state: String
    @ViewBuilder let ring: Ring
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 14) {
            ring
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Text(state)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                action
            }
        }
    }
}
