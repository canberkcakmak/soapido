import CleanerKit
import SwiftUI

struct MemoryReliefCard: View {
    @Environment(CleanerStore.self) private var store
    @Environment(LiveGaugeClock.self) private var clock
    @Environment(WindowState.self) private var windowState

    private var relief: MemoryRelief { store.relief }

    var body: some View {
        let reading = clock.readings.memory.value
        HeroCard(
            label: MonoLabel(
                text: L("gauge.memory"), symbol: "memorychip", tint: MenuGauge.Kind.memory.tint
            ),
            chips: [reading?.totalBytes.installedMemoryText].compactMap { $0 },
            headline: MemoryWording.state(reading),
            caption: MemoryWording.spilled(reading),
            captionTint: MemoryWording.mentions(spilled: reading?.swapUsedBytes ?? 0) ? Brand.spilledArc : nil
        ) {
            MemoryRing(load: reading.map(MemoryLoad.init), idleBytes: relief.idleBytes)
        } details: {
            lines(reading)
        } note: {
            Text(note)
                .fixedSize(horizontal: false, vertical: true)
        } actions: { fillsWidth in
            RelieveMemoryButton(isCompact: true, fillsWidth: fillsWidth)
            Button {
                windowState.show(.module(ScanModule.memory.id, groupID: HolderOrder.memory.rawValue))
            } label: {
                Text(L("relief.who")).frame(maxWidth: fillsWidth ? .infinity : nil)
            }
            .buttonStyle(SecondaryCapsuleStyle(isCompact: true))
        }
        .watchesWhileVisible(start: clock.startWatching, stop: clock.stopWatching)
        .watchesWhileVisible(start: relief.startWatching, stop: relief.stopWatching)
    }

    @ViewBuilder
    private func lines(_ reading: MemoryReading?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let reading {
                HeroLine(
                    label: L("relief.line.used"),
                    value: L("gauge.percent", MenuGauges.percentage(reading.usedFraction))
                )
            }
            if let findings = relief.findings {
                let idle = ReliefSummary(findings.candidates.filter(\.isIdle))
                if idle.named.isEmpty {
                    ForEach(findings.inUse.prefix(ReliefSummary.lineCount)) { used in
                        HeroLine(
                            label: L("relief.line.in_use", used.name),
                            value: L("memory.holder.count", used.count)
                        )
                    }
                } else {
                    ForEach(idle.named) { candidate in
                        HeroLine(
                            label: L("relief.line.idle", candidate.holder.name),
                            value: candidate.bytes.formattedBytes,
                            help: candidate.reasonText()
                        )
                    }
                    if idle.others.count > 0 {
                        HeroLine(
                            label: "\(L("relief.line.others")) \(L("memory.holder.count", idle.others.count))",
                            value: idle.others.bytes.formattedBytes
                        )
                    }
                }
            } else {
                Text(L("relief.looking"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var note: String {
        guard let last = relief.lastRecord, last.freedBytes > 0 else { return L("relief.promise") }
        return L("relief.last", RelativeAge.text(for: last.timestamp), last.freedBytes.formattedBytes)
    }
}

struct ReliefSummary {
    static let lineCount = 3

    let named: [ReliefCandidate]
    let others: (count: Int, bytes: Int64)

    init(_ candidates: [ReliefCandidate]) {
        let shown = candidates.count <= Self.lineCount ? candidates.count : Self.lineCount - 1
        named = Array(candidates.prefix(shown))
        let rest = candidates.dropFirst(shown)
        others = (rest.count, rest.reduce(0) { $0 + $1.bytes })
    }
}

enum MemoryWording {
    static func state(_ reading: MemoryReading?) -> String {
        guard let reading else { return " " }
        switch PanelAlerts.memoryHeadline(reading)?.severity {
        case .critical: return L("relief.state.critical")
        case .warning, .info: return L("relief.state.tight")
        case nil: return L("relief.state.calm")
        }
    }

    static func spilled(_ reading: MemoryReading?) -> String {
        guard let reading else { return " " }
        return mentions(spilled: reading.swapUsedBytes)
            ? L("relief.state.spilled", reading.swapUsedBytes.formattedBytes)
            : L("relief.state.fits")
    }

    static func mentions(spilled bytes: Int64) -> Bool { bytes >= 1_000_000_000 }
}

struct RelieveMemoryButton: View {
    @Environment(CleanerStore.self) private var store
    var isCompact = false
    var fillsWidth = false

    var body: some View {
        Button {
            Task { await store.openRelief() }
        } label: {
            Text(L("relief.action"))
                .frame(maxWidth: fillsWidth ? .infinity : nil)
        }
        .buttonStyle(PrimaryCapsuleStyle(isCompact: isCompact))
        .disabled(store.isCleanupPresented)
        .help(L("relief.help"))
    }
}

extension Int64 {
    var installedMemoryText: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .memory)
    }
}
