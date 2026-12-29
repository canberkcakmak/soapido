import CleanerKit
import SwiftUI

struct MemoryProcessList: View {
    @Environment(CleanerStore.self) private var store
    @Environment(LiveGaugeClock.self) private var clock
    @Environment(\.dockerMemory) private var readDocker
    let module: CleanerStore.Module
    var focusedGroupID: String?
    let onOpenAccess: () -> Void

    @State private var watch = HolderWatch()
    @State private var docker = DockerMemoryWatch()
    @State private var order = HolderOrder.memory
    @State private var openIDs: Set<String> = []
    private static let listedHolders = 12

    private var tightness: String? {
        guard order == .memory else { return nil }
        return clock.readings.memory.value.flatMap(PanelAlerts.memoryHeadline)?.text
    }

    private var failures: [CleanupItem] {
        let stated: Set = [MemoryCleaner.pressureItemID, MemoryCleaner.swapItemID, MemoryCleaner.unmeasuredItemID]
        return module.items.filter { $0.risk == .info && !stated.contains($0.id) }
    }

    private func refresh() async {
        await watch.refresh(reading: store.readHolders)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                MonoLabel(
                    text: order.title,
                    symbol: order == .memory ? "memorychip" : "cpu",
                    tint: .secondary
                )
                Spacer(minLength: 12)
                Picker(selection: $order) {
                    ForEach(HolderOrder.allCases, id: \.self) { order in
                        Text(order.label).tag(order)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                RelieveMemoryButton(isCompact: true)
            }
            ForEach([tightness].compactMap { $0 } + failures.map(\.title), id: \.self) { line in
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            list
            fileCache

            if let memory = docker.memory {
                DockerMemoryCard(memory: memory, holder: watch.latest?.holders.first(where: \.isDocker)) {
                    await docker.load(readDocker)
                }
                .padding(.top, 10)
            }
            if let processError = store.processError {
                Text(processError)
                    .font(.caption)
                    .foregroundStyle(Brand.failure)
            }
        }
        .id(ScreenFocus(moduleID: module.id).anchor)
        .watchesWhileVisible(start: { watch.start(reading: store.readHolders) }, stop: watch.stop)
        .task { await docker.run(reading: readDocker) }
        .onChange(of: focusedGroupID, initial: true) { _, id in
            guard let id else { return }
            if let order = HolderOrder(rawValue: id) {
                self.order = order
            } else {
                order = .memory
                openIDs.insert(id)
            }
        }
    }

    private var fileCache: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 16) {
                Text(L("memory.purge.help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                PurgeMemoryButton()
            }
            PurgeStatusLine(font: .caption)
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private var list: some View {
        let lines = watch.lines(by: order, limit: Self.listedHolders)
        if watch.latest == nil {
            ModuleStateLine(module: module, onOpenAccess: onOpenAccess)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    if index > 0 {
                        Divider().opacity(Brand.quietRuleOpacity)
                    }
                    MemoryHolderRow(line: line, isOpen: isOpen(line.id), onEnded: refresh)
                        .padding(.vertical, 7)
                }
                if order == .processor {
                    if lines.isEmpty {
                        MonoFoot(text: L("map.state.walking"))
                            .padding(.vertical, 14)
                    } else if let share = watch.systemProcessorShare {
                        Divider().opacity(Brand.quietRuleOpacity)
                        SystemProcessorRow(share: share)
                            .padding(.vertical, 9)
                    }
                }
            }
            .padding(.horizontal, Brand.cardInset)
            .padding(.vertical, 4)
            .cardSurface()

            Text([L("memory.process.warning"), L("memory.unmeasured.reason")].joined(separator: " "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func isOpen(_ id: String) -> Binding<Bool> {
        Binding(
            get: { openIDs.contains(id) },
            set: { opens in
                if opens { openIDs.insert(id) } else { openIDs.remove(id) }
            }
        )
    }
}

private struct SystemProcessorRow: View {
    let share: Double

    var body: some View {
        HStack(spacing: 12) {
            Text(L("processor.system"))
                .font(.system(size: 13))
            Spacer(minLength: 8)
            Text(L("gauge.percent", MenuGauges.percentage(share)))
                .font(.system(size: 12, design: .monospaced))
                .frame(minWidth: Brand.holderFigureWidth, alignment: .trailing)
            Color.clear.frame(width: Brand.holderActionsWidth, height: 1)
        }
        .foregroundStyle(.secondary)
    }
}
