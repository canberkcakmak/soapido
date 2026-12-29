import CleanerKit
import SwiftUI

struct ReliefSheet: View {
    @Environment(CleanerStore.self) private var store

    var body: some View {
        ReliefFlow(isCompact: false)
            .padding(Brand.gutter)
            .frame(width: 620)
            .fixedSize(horizontal: false, vertical: true)
            .background(Brand.canvas)
            .interactiveDismissDisabled(isClosing)
    }

    private var isClosing: Bool {
        if case .closing = store.relief.phase { return true }
        return false
    }
}

struct ReliefFlow: View {
    @Environment(CleanerStore.self) private var store
    let isCompact: Bool

    @State private var lastShown = MemoryRelief.Phase.looking

    private var phase: MemoryRelief.Phase {
        store.relief.phase == .idle ? lastShown : store.relief.phase
    }

    var body: some View {
        step.onChange(of: phase, initial: true) { _, phase in lastShown = phase }
    }

    @ViewBuilder
    private var step: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .looking:
            ReliefWait(title: L("relief.looking"), detail: L("relief.looking.detail"), fraction: nil, isCompact: isCompact)
        case .review:
            ReliefReview(isCompact: isCompact)
        case .closing(let done, let total):
            ReliefWait(
                title: L("memory.holder.closing"),
                detail: done == 0 ? L("relief.closing.check") : L("run.progress.count", done, total),
                fraction: Double(done) / Double(max(total, 1)),
                isCompact: isCompact
            )
        case .finished(let result):
            ReliefOutcome(result: result, isCompact: isCompact)
        case .unreadable(let reason):
            ReliefMessage(title: L("memory.process_list_failed.title"), detail: reason, isCompact: isCompact)
        }
    }
}

// MARK: - Waiting

private struct ReliefWait: View {
    let title: String
    let detail: String
    let fraction: Double?
    let isCompact: Bool

    var body: some View {
        VStack(spacing: isCompact ? 10 : 16) {
            Text(title)
                .font(isCompact ? .headline : .title3.weight(.semibold))
            if let fraction {
                Meter(fraction: fraction, tint: Brand.accent)
                    .frame(maxWidth: 360)
            }
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .waitingRoom(isCompact: isCompact)
    }
}

private struct ReliefMessage: View {
    @Environment(CleanerStore.self) private var store
    let title: String
    let detail: String
    let isCompact: Bool

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(L("maintenance.outcome.done")) { store.relief.dismiss() }
                .buttonStyle(SecondaryCapsuleStyle())
        }
        .waitingRoom(isCompact: isCompact)
    }
}

private struct ReliefDoneButton: View {
    @Environment(CleanerStore.self) private var store
    let isCompact: Bool

    var body: some View {
        HStack {
            if !isCompact { Spacer() }
            Button {
                store.relief.dismiss()
            } label: {
                Text(L("maintenance.outcome.done")).frame(maxWidth: isCompact ? .infinity : nil)
            }
            .buttonStyle(PrimaryCapsuleStyle(isCompact: isCompact))
            .keyboardShortcut(.defaultAction)
        }
    }
}

private extension View {
    @ViewBuilder
    func waitingRoom(isCompact: Bool) -> some View {
        if isCompact {
            padding(16).frame(maxWidth: .infinity).cardSurface()
        } else {
            frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    func scrolling(past height: CGFloat) -> some View {
        ScrollView { self }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: height)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - The list

private struct ReliefReview: View {
    @Environment(CleanerStore.self) private var store
    let isCompact: Bool

    private var relief: MemoryRelief { store.relief }
    private var candidates: [ReliefCandidate] { relief.findings?.candidates ?? [] }
    private var idle: [ReliefCandidate] { candidates.filter(\.isIdle) }
    private var undecided: [ReliefCandidate] { candidates.filter { !$0.isIdle } }

    private static let compactListHeight: CGFloat = 300
    private static let listHeight: CGFloat = 370

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 10 : 14) {
            header
            if candidates.isEmpty {
                empty
                inUse
                ReliefDoneButton(isCompact: isCompact)
            } else {
                list
                inUse
                footer
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("relief.action"))
                .font(isCompact ? .headline : .title2.weight(.semibold))
            if !candidates.isEmpty {
                Text(L("relief.lead"))
                    .font(isCompact ? .caption : .callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("relief.empty.title")).font(.headline)
            Text(L("relief.empty.body"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            section(L("relief.section.idle"), idle)
            section(L("relief.section.undecided"), undecided)
        }
        .scrolling(past: isCompact ? Self.compactListHeight : Self.listHeight)
    }

    @ViewBuilder
    private func section(_ title: String, _ candidates: [ReliefCandidate]) -> some View {
        if !candidates.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                        if index > 0 { Divider().opacity(Brand.quietRuleOpacity) }
                        ReliefRow(candidate: candidate, isCompact: isCompact)
                    }
                }
                .cardSurface()
            }
        }
    }

    @ViewBuilder
    private var inUse: some View {
        if let used = relief.findings?.inUse, !used.isEmpty {
            Text(L("relief.in_use", used.map { "\($0.name) \(L("memory.holder.count", $0.count))" }.joined(separator: ", ")))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var footer: some View {
        let layout = isCompact
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(relief.selectedBytes > 0 ? L("relief.selected", relief.selectedBytes.formattedBytes) : L("ui.no_selection"))
                .font(.system(size: isCompact ? 12 : 13, weight: .medium))
                .monospacedDigit()
            if !isCompact { Spacer() }
            HStack(spacing: 8) {
                Button(L("plan.cancel")) { relief.dismiss() }
                    .buttonStyle(SecondaryCapsuleStyle(isCompact: isCompact))
                    .keyboardShortcut(.cancelAction)
                // Not the default action: Return must not close anything.
                Button {
                    Task { await relief.confirm() }
                } label: {
                    Text(L("relief.confirm")).frame(maxWidth: isCompact ? .infinity : nil)
                }
                .buttonStyle(PrimaryCapsuleStyle(isCompact: isCompact))
                .disabled(relief.selection.isEmpty)
            }
        }
    }
}

private struct ReliefRow: View {
    @Environment(CleanerStore.self) private var store
    let candidate: ReliefCandidate
    let isCompact: Bool

    private var isOn: Bool { store.relief.selection.contains(candidate.id) }

    var body: some View {
        Button {
            store.relief.toggle(candidate)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(isOn ? Brand.onTint : .secondary, isOn ? Brand.accent : .secondary)
                HolderIcon(holder: candidate.holder, size: isCompact ? 16 : 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(candidate.holder.name)
                        .font(.system(size: isCompact ? 12 : 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(candidate.reasonText())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(candidate.bytes.formattedBytes)
                    .font(.system(size: isCompact ? 11.5 : 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(isOn ? .primary : .secondary)
            }
            .padding(.horizontal, isCompact ? 10 : 14)
            .padding(.vertical, isCompact ? 7 : 9)
            .singleTarget()
        }
        .buttonStyle(.plain)
        .help(candidate.holder.detail ?? "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct HolderIcon: View {
    let holder: MemoryHolder
    let size: CGFloat

    var body: some View {
        if let bundlePath = holder.bundlePath {
            AppIcon(bundlePath: bundlePath, size: size)
        } else {
            Image(systemName: holder.symbolName)
                .font(.system(size: size * 0.75))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

// MARK: - What came of it

private struct ReliefOutcome: View {
    let result: ReliefResult
    let isCompact: Bool

    private static let notesHeight: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 10 : 16) {
            measured
                .padding(isCompact ? 14 : 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            notes
                .scrolling(past: Self.notesHeight)
            ReliefDoneButton(isCompact: isCompact)
        }
    }

    @ViewBuilder
    private var measured: some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 10) {
                headline
                if let record = result.record { ReliefTable(before: record.before, after: record.after) }
            }
        } else {
            HStack(alignment: .center, spacing: 20) {
                headline
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let record = result.record { ReliefRings(before: record.before, after: record.after) }
            }
        }
    }

    @ViewBuilder
    private var headline: some View {
        if result.closed.isEmpty {
            Text(L("relief.result.nothing")).font(.headline)
        } else if let record = result.record, record.freedBytes > 0 {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.freedBytes.formattedBytes)
                    .font(.system(size: isCompact ? 24 : 34, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                    .monospacedDigit()
                Text(L("relief.result.freed"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("relief.result.refilled")).font(.headline)
                Text(L("relief.result.refilled.detail"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !result.closed.isEmpty {
                note(L("relief.result.closed", result.closed.map(\.holder.name).joined(separator: ", ")))
                if let record = result.record, record.freedBytes > 0, record.closedBytes > record.freedBytes {
                    note(L("relief.result.compressed", record.closedBytes.formattedBytes))
                }
            }
            if !result.spared.isEmpty {
                note(L("relief.result.spared", result.spared.map(\.holder.name).joined(separator: ", ")))
            }
            ForEach(result.failures, id: \.self) { failure in
                note(failure, tint: Brand.failure)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String, tint: Color? = nil) -> some View {
        Text(text)
            .font(isCompact ? .caption : .callout)
            .foregroundStyle(tint ?? .secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ReliefRings: View {
    let before: MemoryLoad
    let after: MemoryLoad

    private var showsSpill: Bool {
        MemoryWording.mentions(spilled: max(before.spilledBytes, after.spilledBytes))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            side(L("relief.before"), before)
            Image(systemName: "arrow.forward")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            side(L("relief.after"), after)
        }
    }

    private func side(_ title: String, _ load: MemoryLoad) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            MemoryRing(load: load, diameter: DiskRing.smallestLabelled)
            if showsSpill {
                VStack(spacing: 1) {
                    Text(load.spilledBytes.formattedBytes)
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Brand.spilledArc)
                    Text(L("relief.line.spilled"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(width: DiskRing.smallestLabelled + 12)
    }
}

private struct ReliefTable: View {
    let before: MemoryLoad
    let after: MemoryLoad

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
            GridRow {
                Text(verbatim: "")
                Text(L("relief.before")).gridColumnAlignment(.trailing)
                Text(L("relief.after")).gridColumnAlignment(.trailing)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            row(
                L("relief.line.used"),
                L("gauge.percent", MenuGauges.percentage(before.usedFraction)),
                L("gauge.percent", MenuGauges.percentage(after.usedFraction))
            )
            row(L("relief.line.spilled"), before.spilledBytes.formattedBytes, after.spilledBytes.formattedBytes)
        }
        .font(.system(size: 13))
        .monospacedDigit()
    }

    private func row(_ label: String, _ before: String, _ after: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(before)
            Text(after).fontWeight(.semibold)
        }
    }
}
