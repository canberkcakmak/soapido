import CleanerKit
import SwiftUI

struct MemoryHolderRow: View {
    let line: HolderLine
    @Binding var isOpen: Bool
    let onEnded: () async -> Void

    private var holder: MemoryHolder { line.holder }

    var body: some View {
        if holder.kind == .family {
            VStack(alignment: .leading, spacing: 0) {
                HolderLineLayout(line: line) {
                    familyName
                } actions: {
                    closeTogether
                }
                if isOpen {
                    ForEach(line.parts) { part in
                        HolderPartRow(line: part, onEnded: onEnded)
                            .padding(.top, 9)
                    }
                    .padding(.leading, Brand.holderPartIndent)
                }
            }
        } else {
            HolderLineLayout(line: line) {
                HStack(spacing: 12) {
                    HolderIcon(holder: holder, size: 18)
                    HolderName(holder: holder)
                }
            } actions: {
                HolderActions(holder: holder, onEnded: onEnded)
            }
        }
    }

    private var familyName: some View {
        Button {
            withAnimation(Brand.snap) { isOpen.toggle() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? Brand.disclosureTurn : 0))
                    .frame(width: 18)
                HolderName(holder: holder)
                Spacer(minLength: 0)
            }
            .singleTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("ui.group.disclose", holder.name))
    }

    @ViewBuilder
    private var closeTogether: some View {
        let closable = holder.closableParts()
        if holder.holdsSessions {
            if !closable.isEmpty {
                CloseHoldersButton(
                    holders: closable,
                    title: L("memory.family.close_idle", closable.count),
                    armed: L("memory.holder.quit.confirm"),
                    onEnded: onEnded
                )
                .help(L("memory.session.close.help"))
            }
        } else if closable.count > 1 {
            CloseHoldersButton(
                holders: closable,
                title: L("memory.family.close_all"),
                armed: L("memory.family.close_all.confirm"),
                onEnded: onEnded
            )
        }
    }
}

private struct HolderPartRow: View {
    let line: HolderLine
    let onEnded: () async -> Void

    var body: some View {
        HolderLineLayout(line: line, isPart: true) {
            VStack(alignment: .leading, spacing: 1) {
                Text(line.holder.name)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let detail = line.holder.detailLine() {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .help(line.holder.detail ?? "")
        } actions: {
            HolderActions(holder: line.holder, onEnded: onEnded)
        }
    }
}

private struct HolderName: View {
    let holder: MemoryHolder

    var body: some View {
        HStack(spacing: 8) {
            Text(holder.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if let project = holder.project {
                Text(project)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(holder.detail ?? "")
            }
            if holder.memberCount > 1 {
                Text(L("memory.holder.count", holder.memberCount))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct HolderLineLayout<Title: View, Actions: View>: View {
    let line: HolderLine
    var isPart = false
    @ViewBuilder let title: Title
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if !isPart {
                Capsule()
                    .fill(Brand.shareTint(line.share))
                    .frame(width: 3, height: 16)
            }
            title
            Spacer(minLength: 8)
            Meter(fraction: line.share, tint: Brand.shareTint(line.share), height: isPart ? 3 : 4)
                .frame(width: Brand.holderMeterWidth)
            Text(line.figure)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(minWidth: Brand.holderFigureWidth, alignment: .trailing)
            HStack(spacing: 8) { actions }
                .frame(minWidth: Brand.holderActionsWidth, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }
}

private struct HolderActions: View {
    @Environment(CleanerStore.self) private var store
    let holder: MemoryHolder
    let onEnded: () async -> Void

    var body: some View {
        if holder.canEnd {
            switch holder.kind {
            case .application:
                EndHolderButton(
                    title: L("memory.holder.restart"), armed: L("memory.holder.restart.confirm")
                ) {
                    await store.end(holder, relaunch: true)
                    await onEnded()
                }
                .help(L("memory.holder.restart.help", holder.name))
                EndHolderButton(title: L("memory.holder.quit.label"), armed: L("memory.holder.quit.confirm")) {
                    await store.end(holder)
                    await onEnded()
                }
                .help(L("memory.holder.quit", holder.name))
            case .program:
                CloseHoldersButton(
                    holders: [holder], title: L("process.end"), armed: L("process.end.confirm"), onEnded: onEnded
                )
                .help(L("menu.memory.end", holder.fullName))
            case .simulator, .androidDevice, .agentSession, .buildHelper, .sharedService, .leftover, .family:
                CloseHoldersButton(
                    holders: [holder],
                    title: L("memory.holder.quit.label"),
                    armed: L("memory.holder.quit.confirm"),
                    onEnded: onEnded
                )
                .help(holder.kind == .agentSession ? L("memory.session.close.help") : "")
            }
        }
    }
}

private struct CloseHoldersButton: View {
    @Environment(CleanerStore.self) private var store
    let holders: [MemoryHolder]
    let title: String
    let armed: String
    let onEnded: () async -> Void

    var body: some View {
        EndHolderButton(title: title, armed: armed) {
            await store.close(holders)
            await onEnded()
        }
    }
}

private struct EndHolderButton: View {
    let title: String
    let armed: String
    let action: () async -> Void

    @State private var isEnding = false

    var body: some View {
        ConfirmingButton {
            isEnding = true
            Task {
                await action()
                isEnding = false
            }
        } label: {
            MonoChip(text: isEnding ? L("memory.holder.closing") : title)
        } armed: {
            MonoChip(text: armed, tint: Brand.danger)
        }
        .disabled(isEnding)
    }
}
