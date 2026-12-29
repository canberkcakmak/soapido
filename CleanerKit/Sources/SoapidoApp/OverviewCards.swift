import CleanerKit
import SwiftUI

struct ReclaimCard: View {
    @Environment(CleanerStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(WindowState.self) private var windowState

    var body: some View {
        let selected = store.selectedBytes(inDimension: .disk)

        HeroCard(
            label: MonoLabel(text: L("gauge.disk"), symbol: "internaldrive", tint: MenuGauge.Kind.disk.tint),
            chips: [store.totalBytes?.compactBytes].compactMap { $0 },
            headline: headline,
            caption: lastScanLine ?? diskFigures
        ) {
            DiskRing(
                usedBytes: store.usedBytes,
                totalBytes: store.totalBytes,
                reclaimable: selected,
                isScanning: store.isScanning,
                diameter: Brand.heroRingDiameter,
                showsLegend: false
            )
        } details: {
            ZStack(alignment: .topLeading) {
                ScanFeed(lines: store.scanFeed, isOpen: store.isScanning)
                if !store.isScanning { figures(selected) }
            }
        } note: {
            routine
        } actions: { fillsWidth in
            Button {
                store.planCleanup(inDimension: .disk)
            } label: {
                Text(cleanupLabel(selected)).frame(maxWidth: fillsWidth ? .infinity : nil)
            }
            .buttonStyle(PrimaryCapsuleStyle(isCompact: true))
            .disabled(
                store.isScanning || store.isCleaning
                    || store.selectedCount(inDimension: .disk) == 0
            )

            Button {
                if store.canStopScan { store.stopScan() } else { store.startRefresh() }
            } label: {
                Text(store.canStopScan ? L("ui.stop") : store.scanActionLabel)
                    .frame(maxWidth: fillsWidth ? .infinity : nil)
            }
            .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
            .disabled(!store.canStartScan && !store.canStopScan)
            .help(store.lastScanDuration.map { L("ui.scan_done.took", ScanDuration.formatted($0)) } ?? "")
        }
    }

    private func figures(_ selected: EstimateTotal) -> some View {
        let stats = HeroStats.lines(
            scanStatus: store.scanStatus,
            selected: selected,
            unselected: store.unselectedBytes(inDimension: .disk),
            unavailable: store.unavailableBytes(inDimension: .disk),
            otherVolumes: store.otherVolumeBytes(inDimension: .disk)
        ).filter(\.isStated)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(stats) { stat in
                HeroLine(
                    label: stat.label,
                    value: stat.value,
                    tint: stat.id == .selected ? Brand.accent : nil,
                    help: stat.help,
                    onOpen: destination(for: stat)
                )
            }
            if !store.removalTotals.isEmpty {
                HeroLine(
                    label: L("overview.line.lifetime"),
                    value: store.removalTotals.bytes.formattedBytes,
                    onOpen: { windowState.sidebarSelection = .history }
                )
            }
        }
    }

    private var diskFigures: String {
        guard let used = store.usedBytes, let free = store.availableBytes else { return " " }
        return L("overview.meta.disk", used.formattedBytes, free.formattedBytes)
    }

    private var lastScanLine: String? {
        guard store.scanStatus == .scanning || store.scanStatus == .notScannedYet,
              let last = store.lastScan
        else { return nil }
        return L(
            "overview.last_scan",
            RelativeAge.text(for: last.finishedAt),
            last.safe.formatted,
            last.waiting.formatted
        )
    }

    private var headline: String {
        switch store.scanStatus {
        case .scanning:
            guard let measuring = store.modules.first(where: { $0.id == store.measuringModuleID })
            else { return L("ui.scanning") }
            return L(
                "ui.scanning.module",
                store.answeredModuleCount + 1,
                store.modules.count,
                measuring.title
            )
        case .complete: return Self.state(freeBytes: store.availableBytes, totalBytes: store.totalBytes)
        case .stopped: return L("ui.scan_stopped")
        case .notScannedYet:
            return store.lastScan == nil
                ? L("ui.no_scan_yet")
                : Self.state(freeBytes: store.availableBytes, totalBytes: store.totalBytes)
        }
    }

    static func state(freeBytes: Int64?, totalBytes: Int64?) -> String {
        guard let freeBytes, let totalBytes else { return L("ui.scan_done") }
        switch PanelAlerts.diskSeverity(DiskReading(freeBytes: freeBytes, totalBytes: totalBytes)) {
        case .critical: return L("disk.state.critical")
        case .warning, .info: return L("disk.state.tight")
        case nil: return L("disk.state.calm")
        }
    }

    private func destination(for stat: HeroStat) -> (() -> Void)? {
        guard stat.id == .unselected else { return nil }
        return { windowState.sidebarSelection = .tab(.cleanup) }
    }

    private func cleanupLabel(_ selected: EstimateTotal) -> String {
        guard let figure = HeroStats.cleanupFigure(scanStatus: store.scanStatus, selected: selected) else {
            return L("ui.clean")
        }
        return L("ui.clean_bytes", figure.formatted)
    }

    @ViewBuilder
    private var routine: some View {
        if preferences.hasRoutine {
            let titles = store.routineGroupTitles(preferences.routineGroupIDs, inDimension: .disk)
            HStack(spacing: 8) {
                Label(
                    titles.isEmpty
                        ? L("routine.saved.nothing_found")
                        : L("routine.saved", titles.joined(separator: ", ")),
                    systemImage: "bookmark.fill"
                )
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

                Button(L("routine.forget")) { preferences.forgetRoutine() }
                    .buttonStyle(.link)
            }
        } else if store.selectedCount(inDimension: .disk) > 0 {
            Button(L("routine.save")) {
                preferences.saveRoutine(groupIDs: store.selectedGroupIDs(inDimension: .disk))
            }
            .buttonStyle(.link)
        }
    }
}

struct LifetimeCard: View {
    let totals: RemovalTotals

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                MonoLabel(text: L("overview.lifetime.title"), symbol: "sparkles", tint: Brand.accent)
                if totals.isEmpty {
                    MonoFoot(text: L("overview.lifetime.empty"))
                } else {
                    Figure(value: totals.bytes.formattedBytes)
                    MonoFoot(text: facts)
                }
            }
        }
    }

    private var facts: String {
        var parts = [L("ui.item_count", totals.itemCount)]
        if totals.applicationCount > 0 {
            parts.append(L("overview.lifetime.apps", totals.applicationCount))
        }
        parts.append(L("overview.lifetime.month", totals.bytesThisMonth.formattedBytes))
        if let first = totals.firstRemoval {
            parts.append(L("overview.lifetime.first", first.formatted(date: .long, time: .omitted)))
        }
        return parts.joined(separator: MonoFoot.separator)
    }
}
