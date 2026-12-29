import CleanerKit
import Foundation

enum HolderOrder: String, CaseIterable {
    case memory
    case processor

    var label: String {
        switch self {
        case .memory: return L("gauge.memory")
        case .processor: return L("gauge.processor")
        }
    }

    var title: String {
        switch self {
        case .memory: return L("group.memory.processes")
        case .processor: return L("group.processor.processes")
        }
    }
}

struct HolderLine: Identifiable, Equatable {
    let holder: MemoryHolder
    let figure: String
    let share: Double
    var parts: [HolderLine] = []

    var id: String { holder.id }
}

struct HolderReading: Sendable {
    private static let smallestProcessorShare = 0.005

    let holders: [MemoryHolder]
    let use: ProcessorUse
    /// Also covers processes macOS does not let an app read.
    let ticks: ProcessorTicks?

    func lines(by order: HolderOrder, since earlier: HolderReading?, limit: Int) -> [HolderLine] {
        switch order {
        case .memory:
            return lines(of: holders, limit: limit, atLeast: 1, value: { Double($0.footprintBytes) }, figure: { Int64($0).formattedBytes })
        case .processor:
            guard let earlier else { return [] }
            return lines(
                of: ownHolders,
                limit: limit,
                atLeast: Self.smallestProcessorShare,
                value: { use.share(of: $0, since: earlier.use) ?? 0 },
                figure: { L("gauge.percent", MenuGauges.percentage($0)) }
            )
        }
    }

    private var ownHolders: [MemoryHolder] { holders.filter { !$0.isPartOfSystem } }

    func systemProcessorShare(since earlier: HolderReading) -> Double? {
        guard let ticks, let before = earlier.ticks, let busy = ticks.busyFraction(since: before) else { return nil }
        let counted = ownHolders.reduce(0) { $0 + (use.share(of: $1, since: earlier.use) ?? 0) }
        let rest = busy - counted
        return rest >= Self.smallestProcessorShare ? rest : nil
    }

    private func lines(
        of holders: [MemoryHolder],
        limit: Int,
        atLeast smallest: Double,
        value: (MemoryHolder) -> Double,
        figure: (Double) -> String
    ) -> [HolderLine] {
        func ranked(_ holders: [MemoryHolder]) -> [(holder: MemoryHolder, value: Double)] {
            holders.map { ($0, value($0)) }.sorted { $0.1 > $1.1 }
        }
        let listed = ranked(holders).prefix(limit).filter { $0.value >= smallest }
        guard let largest = listed.first?.value else { return [] }
        return listed.map { entry in
            HolderLine(
                holder: entry.holder,
                figure: figure(entry.value),
                share: entry.value / largest,
                parts: ranked(entry.holder.parts).filter { $0.value >= smallest }.map {
                    HolderLine(holder: $0.holder, figure: figure($0.value), share: $0.value / largest)
                }
            )
        }
    }
}

@MainActor
@Observable
final class HolderWatch {
    static let interval: Duration = .seconds(5)
    /// Processor use is a difference, so the second reading follows soon.
    static let primingInterval: Duration = .seconds(1)

    typealias Read = @MainActor () async -> HolderReading?

    private(set) var latest: HolderReading?
    private(set) var earlier: HolderReading?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let wait: @MainActor (Duration) async throws -> Void

    init(wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.wait = wait
    }

    func lines(by order: HolderOrder, limit: Int) -> [HolderLine] {
        latest?.lines(by: order, since: earlier, limit: limit) ?? []
    }

    var systemProcessorShare: Double? {
        guard let latest, let earlier else { return nil }
        return latest.systemProcessorShare(since: earlier)
    }

    func start(reading read: @escaping Read) {
        guard task == nil else { return }
        earlier = nil
        task = Task { [weak self] in
            var isPriming = true
            while !Task.isCancelled {
                if let reading = await read() {
                    guard let self, !Task.isCancelled else { return }
                    earlier = isPriming ? nil : latest
                    latest = reading
                }
                do {
                    guard let wait = self?.wait else { return }
                    try await wait(isPriming ? Self.primingInterval : Self.interval)
                } catch {
                    return
                }
                isPriming = false
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func refresh(reading read: Read) async {
        guard let reading = await read() else { return }
        latest = reading
    }
}
