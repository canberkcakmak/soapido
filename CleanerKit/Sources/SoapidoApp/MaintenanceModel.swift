import CleanerKit
import Foundation

@MainActor
@Observable
final class MaintenanceModel {
    private(set) var selected: Set<MaintenanceTask>
    private(set) var outcomes: [MaintenanceTask: MaintenanceOutcome] = [:]
    private(set) var running: Set<MaintenanceTask> = []
    private(set) var isRunning = false
    private(set) var lastRun: Date?

    private let runner: MaintenanceRunner
    private let defaults: UserDefaults

    init(runner: MaintenanceRunner = MaintenanceRunner(), defaults: UserDefaults = .standard) {
        self.runner = runner
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Key.selection)
        selected = stored.map { Set($0.compactMap(MaintenanceTask.init(rawValue:))) }
            ?? Set(MaintenanceTask.allCases.filter(\.isSelectedByDefault))
        lastRun = defaults.object(forKey: Key.lastRun) as? Date
    }

    var ordered: [MaintenanceTask] { MaintenanceTask.allCases }

    var completedCount: Int {
        outcomes.keys.filter(selected.contains).count
    }

    func isSelected(_ task: MaintenanceTask) -> Bool { selected.contains(task) }

    func setSelected(_ isOn: Bool, _ task: MaintenanceTask) {
        if isOn { selected.insert(task) } else { selected.remove(task) }
        defaults.set(selected.map(\.rawValue).sorted(), forKey: Key.selection)
    }

    func start() {
        guard !isRunning, !selected.isEmpty else { return }
        let tasks = ordered.filter(selected.contains)
        isRunning = true
        outcomes = [:]
        running = []
        let runner = runner
        Task.detached(priority: .userInitiated) { [weak self] in
            let collected = OutcomeCollector()
            runner.run(
                tasks,
                starting: { task in Task { @MainActor in self?.running.insert(task) } },
                finished: { task, outcome in
                    collected.record(task, outcome)
                    Task { @MainActor in
                        self?.running.remove(task)
                        self?.outcomes[task] = outcome
                    }
                }
            )
            let all = collected.outcomes
            await MainActor.run { self?.finish(with: all) }
        }
    }

    private func finish(with all: [MaintenanceTask: MaintenanceOutcome]) {
        outcomes = all
        isRunning = false
        running = []
        lastRun = Date()
        defaults.set(lastRun, forKey: Key.lastRun)
    }

    private enum Key {
        static let selection = "maintenance.selection"
        static let lastRun = "maintenance.lastRun"
    }
}

private final class OutcomeCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [MaintenanceTask: MaintenanceOutcome] = [:]

    func record(_ task: MaintenanceTask, _ outcome: MaintenanceOutcome) {
        lock.lock()
        defer { lock.unlock() }
        stored[task] = outcome
    }

    var outcomes: [MaintenanceTask: MaintenanceOutcome] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
