import AppKit
import CleanerKit
import Foundation

enum CleanupPhase {
    case idle
    case review(RemovalPlan)
    case running(RemovalProgress?)
    case finished(RemovalRunResult)
}

enum ScanStatus {
    case notScannedYet
    case scanning
    case complete
    case stopped
}

enum StartupSwitchOutcome: Sendable {
    case applied(isOn: Bool)
    case failed(reason: String)
}

enum ModuleState: Equatable, Sendable {
    case scanning
    case ready
    case unavailable(reason: String)
    case needsPermission(name: String)
    case stopped
}

enum TabActivity: Equatable {
    case notScannedYet
    case scanning(moduleTitle: String)
    case queued
    case measured(at: Date)
}

@MainActor
@Observable
final class CleanerStore {
    struct Module: Identifiable {
        let id: String
        let title: String
        let symbolName: String
        let dimension: ResourceDimension
        var plannedGroupIDs: [String] = []
        var joinsDimensionCleanup = true
        var state: ModuleState = .scanning
        var partialItemCount = 0
        var items: [CleanupItem] = []
        var failures: [ScanFailure] = []
        var counts: [ScanCount] = []
        var scanDuration: TimeInterval?
        var measuredAt: Date?

        var removesAnything: Bool { ScanModule(rawValue: id)?.removesAnything ?? true }

        var actionableItems: [CleanupItem] { items.filter { $0.risk.isSelectable } }
        var noteItems: [CleanupItem] { items.filter { !$0.risk.isSelectable } }
        var displayedItemCount: Int { items.count }
        var removableItems: [CleanupItem] { items.filter(RemovalPlanner.willExecute) }
        var hasNothingToShow: Bool { state == .ready && items.isEmpty }

        var blockedReason: String? {
            switch state {
            case .scanning, .ready: return nil
            case .stopped: return L("module.stopped.title")
            case .unavailable(let reason): return reason
            case .needsPermission(let name): return L("module.permission.title", name)
            }
        }
    }

    private(set) var modules: [Module] = []
    private(set) var accessReport: AccessReport = .clear
    private(set) var isScanning = false
    private(set) var wasStopped = false
    private(set) var remeasuringModuleIDs: Set<String> = []
    private var remeasureStartedAt: [String: Date] = [:]
    private var readingAfterScan: Task<Void, Never>?
    private var remeasureAgain: Set<String> = []
    private(set) var measuringModuleIDs: Set<String> = []
    private(set) var queuedModuleIDs: Set<String> = []
    private var readAfterCleanup: Set<String> = []

    var measuringModuleID: String? {
        modules.first { measuringModuleIDs.contains($0.id) }?.id
    }

    static let scanLanes = 3
    private(set) var lastScanDuration: TimeInterval?
    private var plannedItems: [CleanupItem] = []
    private(set) var plannedMethod: RemovalPreference = .trash
    private(set) var processError: String?
    private(set) var scanFeed: [ScanFeedLine] = []
    private var heardCounts: [String: Int] = [:]
    private var heardSubject: String?
    private var feedStep: Task<Void, Never>?
    private(set) var availableBytes: Int64?
    private(set) var totalBytes: Int64?
    private(set) var displayedVolumeURL: URL?
    private(set) var volumes: [VolumeReading] = []
    private var listedVolumePaths: Set<String> = []
    private(set) var lastError: String?
    private(set) var cleanupPhase: CleanupPhase = .idle
    private(set) var hasScanned = false

    var selectedItemIDs: Set<String> = []

    private(set) var unlockedItemIDs: Set<String> = []

    private(set) var startupStates: [String: Bool] = [:]
    private(set) var startupErrors: [String: String] = [:]
    private(set) var busyStartupIDs: Set<String> = []

    var usedBytes: Int64? {
        guard let totalBytes, let availableBytes else { return nil }
        return totalBytes - availableBytes
    }

    var statusText: String? { isScanning ? L("ui.scanning") : nil }

    var scanActionLabel: String { hasScanned ? L("ui.rescan") : L("ui.scan_now") }

    var scanStatus: ScanStatus {
        if isScanning { return .scanning }
        if wasStopped { return .stopped }
        return hasScanned ? .complete : .notScannedYet
    }

    var canStopScan: Bool { isScanning }

    func stopScan() {
        scanTask?.cancel()
    }

    var canStartScan: Bool { !isScanning && !isCleaning }

    var isCleaning: Bool {
        if case .running = cleanupPhase { return true }
        return false
    }

    var isCleanupPresented: Bool {
        if case .idle = cleanupPhase { return false }
        return true
    }

    struct ScanFeedLine: Identifiable, Equatable {
        let id = UUID()
        let subject: String
    }

    static let feedLength = 5
    static let feedPace: Duration = .milliseconds(250)

    private var scanTask: Task<Void, Never>?

    private let makeCleaners: @MainActor () -> [any Cleaner]
    private let homeDirectory: URL
    private let runner: any RemovalRunning
    private let startupSwitch: any StartupSwitching
    private let accessProbe: AccessProbe
    private let fullDiskAccess: @Sendable () -> FullDiskAccessStatus
    private let codeSignature: @Sendable () -> CodeSignatureStatus
    private let listedVolumes: @Sendable () -> [URL]
    private let volumeReadings: @Sendable () -> [VolumeReading]
    private let homeCapacity: @Sendable (URL) throws -> HomeVolumeCapacity
    private let runningProcesses: @Sendable () throws -> [RunningProcess]
    private let holderDetails: ProcessDetails
    private let holderEnding: HolderEnding
    let relief: MemoryRelief
    private let privilegedHelper: any PrivilegedHelperControlling
    private let removalLog: RemovalLog
    private let defaults: UserDefaults?

    private(set) var lastScan: LastScan?

    private(set) var removalTotals: RemovalTotals = .empty

    init(
        makeCleaners: @escaping @MainActor () -> [any Cleaner],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        runner: any RemovalRunning = RemovalRunner(),
        startupSwitch: any StartupSwitching = LaunchdStartupSwitch(),
        accessProbe: AccessProbe = AccessProbe(),
        fullDiskAccess: @escaping @Sendable () -> FullDiskAccessStatus = { FullDiskAccessProbe().status() },
        codeSignature: @escaping @Sendable () -> CodeSignatureStatus = { CodeSignatureProbe.status() },
        listedVolumes: @escaping @Sendable () -> [URL] = { MountedVolumes.listedURLs() },
        volumeReadings: @escaping @Sendable () -> [VolumeReading] = { MountedVolumes.readings() },
        homeCapacity: @escaping @Sendable (URL) throws -> HomeVolumeCapacity = HomeVolumeCapacity.read(for:),
        runningProcesses: @escaping @Sendable () throws -> [RunningProcess] = { try ProcessList.snapshot() },
        holderDetails: ProcessDetails = .live,
        holderCloser: HolderCloser = HolderCloser(),
        reliefReaders: ReliefReaders? = nil,
        privilegedHelper: any PrivilegedHelperControlling = PrivilegedHelper(),
        removalLog: RemovalLog = .default,
        defaults: UserDefaults? = nil
    ) {
        self.makeCleaners = makeCleaners
        self.homeDirectory = homeDirectory
        self.runner = runner
        self.startupSwitch = startupSwitch
        self.accessProbe = accessProbe
        self.fullDiskAccess = fullDiskAccess
        self.codeSignature = codeSignature
        self.listedVolumes = listedVolumes
        self.volumeReadings = volumeReadings
        self.homeCapacity = homeCapacity
        self.runningProcesses = runningProcesses
        self.holderDetails = holderDetails
        let ending = HolderEnding(closer: holderCloser)
        self.holderEnding = ending
        self.relief = MemoryRelief(
            readProcesses: runningProcesses,
            details: holderDetails,
            readers: reliefReaders ?? .live,
            close: { await ending.end($0) }
        )
        self.privilegedHelper = privilegedHelper
        self.removalLog = removalLog
        self.defaults = defaults
        self.lastScan = defaults.flatMap(LastScan.load(from:))
    }

    convenience init(
        cleaners: [any Cleaner],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        runner: any RemovalRunning = RemovalRunner(),
        startupSwitch: any StartupSwitching = LaunchdStartupSwitch(),
        accessProbe: AccessProbe = AccessProbe(),
        fullDiskAccess: @escaping @Sendable () -> FullDiskAccessStatus = { FullDiskAccessProbe().status() },
        codeSignature: @escaping @Sendable () -> CodeSignatureStatus = { CodeSignatureProbe.status() },
        listedVolumes: @escaping @Sendable () -> [URL] = { MountedVolumes.listedURLs() },
        volumeReadings: @escaping @Sendable () -> [VolumeReading] = { MountedVolumes.readings() },
        homeCapacity: @escaping @Sendable (URL) throws -> HomeVolumeCapacity = HomeVolumeCapacity.read(for:),
        runningProcesses: @escaping @Sendable () throws -> [RunningProcess] = { try ProcessList.snapshot() },
        holderDetails: ProcessDetails = .live,
        holderCloser: HolderCloser = HolderCloser(),
        reliefReaders: ReliefReaders? = nil,
        privilegedHelper: any PrivilegedHelperControlling = PrivilegedHelper(),
        removalLog: RemovalLog = .default,
        defaults: UserDefaults? = nil
    ) {
        self.init(
            makeCleaners: { cleaners },
            homeDirectory: homeDirectory,
            runner: runner,
            startupSwitch: startupSwitch,
            accessProbe: accessProbe,
            fullDiskAccess: fullDiskAccess,
            codeSignature: codeSignature,
            listedVolumes: listedVolumes,
            volumeReadings: volumeReadings,
            homeCapacity: homeCapacity,
            runningProcesses: runningProcesses,
            holderDetails: holderDetails,
            holderCloser: holderCloser,
            reliefReaders: reliefReaders,
            privilegedHelper: privilegedHelper,
            removalLog: removalLog,
            defaults: defaults
        )
    }

    convenience init(cleaner: any Cleaner) {
        self.init(cleaners: [cleaner])
    }

    struct Group: Identifiable {
        let id: String
        let moduleID: String
        let title: String
        let items: [CleanupItem]
        let totalBytes: EstimateTotal
        let selectedBytes: EstimateTotal
    }

    func groups(in module: Module) -> [Group] {
        groups(of: module.items, in: module)
    }

    func groups(in module: Module, ownedBy owner: URL) -> [Group] {
        groups(of: module.items.filter { $0.owner?.path == owner.path }, in: module)
    }

    private func groups(of items: [CleanupItem], in module: Module) -> [Group] {
        Dictionary(grouping: items) { $0.groupID ?? "" }
            .map { id, items -> Group in
                let selectable = items.filter { $0.risk.isSelectable }
                return Group(
                    id: id,
                    moduleID: module.id,
                    title: CleanupGroups.title(for: id),
                    items: items,
                    totalBytes: selectable.estimateTotal,
                    selectedBytes: selectable
                        .filter {
                            selectedItemIDs.contains($0.id)
                                && RemovalPlanner.willExecute($0)
                                && isOnDisplayedVolume($0)
                        }
                        .estimateTotal
                )
            }
            .sorted { CleanupGroups.sortIndex(of: $0.id) < CleanupGroups.sortIndex(of: $1.id) }
    }

    // MARK: - Selecting a dimension
    //
    // The overview and the menu bar panel answer for disk as a whole. Asking
    // the first module of a dimension was right while there was only one of
    // them; with two it silently answers for one and leaves the other out of
    // the headline figure.

    func modules(in dimension: ResourceDimension) -> [Module] {
        modules.filter { $0.dimension == dimension }
    }

    func selectedBytes(inDimension dimension: ResourceDimension) -> EstimateTotal {
        removableItems(in: dimension).filter { selectedItemIDs.contains($0.id) }.estimateTotal
    }

    func unselectedBytes(inDimension dimension: ResourceDimension) -> EstimateTotal {
        removableItems(in: dimension).filter { !selectedItemIDs.contains($0.id) }.estimateTotal
    }

    func unavailableBytes(inDimension dimension: ResourceDimension) -> EstimateTotal {
        pricedModules(in: dimension)
            .flatMap(\.actionableItems)
            .filter { isOnDisplayedVolume($0) && !RemovalPlanner.willExecute($0) }
            .estimateTotal
    }

    func otherVolumeBytes(inDimension dimension: ResourceDimension) -> EstimateTotal {
        otherVolumeBytes(of: pricedModules(in: dimension).flatMap(\.actionableItems))
    }

    func otherVolumeBytes(in module: Module) -> EstimateTotal {
        otherVolumeBytes(of: module.actionableItems)
    }

    private func otherVolumeBytes(of items: [CleanupItem]) -> EstimateTotal {
        items.filter { !isOnDisplayedVolume($0) }.estimateTotal
    }

    private func removableItems(in dimension: ResourceDimension) -> [CleanupItem] {
        pricedModules(in: dimension)
            .flatMap(\.removableItems)
            .filter(isOnDisplayedVolume)
    }

    private func pricedModules(in dimension: ResourceDimension) -> [Module] {
        modules(in: dimension).filter(\.joinsDimensionCleanup)
    }

    private func isOnDisplayedVolume(_ item: CleanupItem) -> Bool {
        guard let displayed = displayedVolumeURL, let volume = item.volumeURL else { return true }
        if volume.path == displayed.path { return true }
        guard let listed = listedVolume(containing: volume) else { return true }
        return listed == displayed.path
    }

    private func listedVolume(containing volume: URL) -> String? {
        listedVolumePaths
            .filter { volume.path == $0 || volume.path.hasPrefix($0 == "/" ? "/" : $0 + "/") }
            .max { $0.count < $1.count }
    }

    func selectedCount(inDimension dimension: ResourceDimension) -> Int {
        removableItems(in: dimension).filter { selectedItemIDs.contains($0.id) }.count
    }

    func groups(inDimension dimension: ResourceDimension) -> [Group] {
        modules(in: dimension)
            .flatMap { groups(in: $0) }
            .sorted { CleanupGroups.sortIndex(of: $0.id) < CleanupGroups.sortIndex(of: $1.id) }
    }

    enum CategoryEntry: Identifiable {
        case measured(Group)
        case pending(id: String)

        var id: String {
            switch self {
            case .measured(let group): return group.id
            case .pending(let id): return id
            }
        }

        var title: String {
            switch self {
            case .measured(let group): return group.title
            case .pending(let id): return CleanupGroups.title(for: id)
            }
        }
    }

    var answeredModuleCount: Int {
        modules.filter { $0.state != .scanning }.count
    }

    func slowestModule() -> Module? {
        modules
            .filter { ($0.scanDuration ?? 0) > 0 }
            .max { ($0.scanDuration ?? 0) < ($1.scanDuration ?? 0) }
    }

    private(set) var purgeStatus: MemoryPurgeStatus = .idle

    private(set) var helperState: PrivilegedHelperState = .notInstalled
    private var isAwaitingApproval = false

    func refreshHelperState() {
        helperState = privilegedHelper.state()
    }

    func purgeMemory() async {
        guard purgeStatus != .working else { return }
        do {
            var state = privilegedHelper.state()
            if state == .notInstalled {
                state = try privilegedHelper.install()
            }
            helperState = state
            switch state {
            case .ready:
                break
            case .needsApproval:
                purgeStatus = .needsApproval
                privilegedHelper.openApproval()
                guard !isAwaitingApproval else { return }
                isAwaitingApproval = true
                let allowed = await privilegedHelper.waitForApproval()
                isAwaitingApproval = false
                guard allowed else { return }
                helperState = .ready
            case .notInstalled, .unavailable:
                purgeStatus = .unavailable
                return
            }
            purgeStatus = .working
            let helper = privilegedHelper
            purgeStatus = .freed(try await MemoryPurge.run(purge: { try await helper.purgeMemory() }))
        } catch {
            purgeStatus = .failed(error.localizedDescription)
            CleanerLog.memory.error("purge failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func openHelperApproval() {
        privilegedHelper.openApproval()
    }

    func readHolders() async -> HolderReading? {
        let read = runningProcesses
        let details = holderDetails
        do {
            return try await Task.detached(priority: .userInitiated) {
                let processes = try read()
                return HolderReading(
                    holders: MemoryHolders.heaviest(processes, details: details),
                    use: ProcessorUse(processes),
                    ticks: try? ProcessorTicks.current()
                )
            }.value
        } catch {
            processError = error.localizedDescription
            return nil
        }
    }

    func memoryHolders(limit: Int) async -> [MemoryHolder] {
        Array((await readHolders()?.holders ?? []).prefix(limit))
    }

    func openRelief() async {
        guard !isCleanupPresented else { return }
        await relief.open()
    }

    func end(_ holder: MemoryHolder, relaunch: Bool = false) async {
        guard let bundlePath = holder.bundlePath else { return await close([holder]) }
        processError = await holderEnding.end(holder)
        guard relaunch, processError == nil else { return }
        do {
            _ = try await NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: bundlePath), configuration: NSWorkspace.OpenConfiguration()
            )
        } catch {
            processError = L("memory.holder.reopen_failed", holder.name, error.localizedDescription)
            CleanerLog.app.error("could not reopen \(holder.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func close(_ holders: [MemoryHolder]) async {
        let ending = holderEnding
        var ended: Set<pid_t> = []
        var failures: [String] = []
        await withTaskGroup(of: (holder: MemoryHolder, failure: String?).self) { group in
            for holder in holders {
                group.addTask { (holder, await ending.end(holder)) }
            }
            for await (holder, failure) in group {
                if let failure {
                    failures.append(failure)
                } else {
                    ended.formUnion(holder.processes.map(\.pid))
                }
            }
        }
        processError = failures.isEmpty ? nil : failures.joined(separator: "\n")
        for index in modules.indices {
            modules[index].items.removeAll {
                if case .signal(let pid, _) = $0.method { return ended.contains(pid) }
                return false
            }
        }
    }

    func endProcess(
        itemID: String,
        terminate: (pid_t, TimeInterval) throws -> Void = MemoryCleaner.terminate(pid:startTime:),
        terminateTree: (pid_t, TimeInterval) throws -> Void = { try MemoryCleaner.terminateTree(pid: $0, startTime: $1) }
    ) async {
        guard let moduleIndex = modules.firstIndex(where: { $0.items.contains { $0.id == itemID } }),
              let item = modules[moduleIndex].items.first(where: { $0.id == itemID }),
              case .signal(let pid, let startTime) = item.method
        else { return }

        do {
            let endsTree = item.groupID == ServerGroup.agentLeftovers
            if endsTree {
                try terminateTree(pid, startTime)
            } else {
                try terminate(pid, startTime)
            }
            CleanerLog.memory.notice(
                "ended \(item.title, privacy: .public) (\(pid, privacy: .public))\(endsTree ? " with everything it started" : "", privacy: .public)"
            )
            processError = nil
            var module = modules[moduleIndex]
            module.items.removeAll { $0.id == itemID }
            modules[moduleIndex] = module
            selectedItemIDs.remove(itemID)
        } catch {
            // Shown on screen, so a failed press is never silent.
            processError = error.localizedDescription
            CleanerLog.app.error("could not end \(pid, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func biggestCategories(limit: Int = 3) -> [Group] {
        categoryEntries(inDimension: .disk)
            .compactMap { entry in
                guard case .measured(let group) = entry else { return nil }
                return group.totalBytes.bytes > 0 ? group : nil
            }
            .sorted { $0.totalBytes.bytes > $1.totalBytes.bytes }
            .prefix(limit)
            .map { $0 }
    }

    func categoryEntries(inDimension dimension: ResourceDimension) -> [CategoryEntry] {
        categoryEntries(of: modules(in: dimension))
    }

    private func categoryEntries(of modules: [Module]) -> [CategoryEntry] {
        let measured = modules
            .flatMap { groups(in: $0) }
            .sorted { CleanupGroups.sortIndex(of: $0.id) < CleanupGroups.sortIndex(of: $1.id) }
        let measuredIDs = Set(measured.map(\.id))
        let pending = modules
            .filter { $0.state == .scanning }
            .flatMap { module in
                module.plannedGroupIDs.map(CategoryEntry.pending)
            }
            .filter { !measuredIDs.contains($0.id) }
        return (measured.map(CategoryEntry.measured) + pending)
            .sorted { lhs, rhs in
                let left = CleanupGroups.sortIndex(of: lhs.id)
                let right = CleanupGroups.sortIndex(of: rhs.id)
                return left == right ? lhs.id < rhs.id : left < right
            }
    }

    func setSelection(_ isSelected: Bool, for items: [CleanupItem]) {
        for item in items {
            if isSelected {
                guard canSelect(item) else { continue }
                selectedItemIDs.insert(item.id)
            } else {
                selectedItemIDs.remove(item.id)
            }
        }
    }

    func selectedGroupIDs(inDimension dimension: ResourceDimension) -> Set<String> {
        var ids: Set<String> = []
        for group in groups(inDimension: dimension)
        where group.items.contains(where: { selectedItemIDs.contains($0.id) }) {
            ids.insert(group.id)
        }
        return ids
    }

    func applyRoutine(groupIDs: Set<String>, inDimension dimension: ResourceDimension) {
        let all = groups(inDimension: dimension)
        for group in all {
            setSelection(false, for: group.items)
        }
        for group in all where groupIDs.contains(group.id) {
            setSelection(true, for: group.items)
        }
    }

    func routineGroupTitles(
        _ groupIDs: Set<String>,
        inDimension dimension: ResourceDimension
    ) -> [String] {
        groups(inDimension: dimension)
            .filter { groupIDs.contains($0.id) }
            .map(\.title)
    }

    func selectedBytes(in module: Module) -> EstimateTotal {
        selectedBytes(inModules: [module])
    }

    func selectedBytes(inModules modules: [Module]) -> EstimateTotal {
        modules.flatMap(\.removableItems)
            .filter { selectedItemIDs.contains($0.id) && isOnDisplayedVolume($0) }
            .estimateTotal
    }

    func estimatedBytes(in module: Module) -> EstimateTotal {
        estimatedBytes(inModules: [module])
    }

    func estimatedBytes(inModules modules: [Module]) -> EstimateTotal {
        modules.flatMap(\.actionableItems).estimateTotal
    }

    func selectedBytes(onVolume volume: VolumeReading) -> EstimateTotal {
        pricedModules(in: .disk)
            .flatMap(\.removableItems)
            .filter { item in
                guard selectedItemIDs.contains(item.id) else { return false }
                guard let itemVolume = item.volumeURL else { return volume.isBoot }
                return itemVolume.path == volume.url.path
            }
            .estimateTotal
    }

    func summary(of module: Module) -> ModuleSummary {
        guard module.state == .ready else { return .notMeasured }
        switch module.dimension {
        case .startup: return .counts(startupSummary(in: module).figures)
        case .security where module.id == ScanModule.security.id: return .counts(securitySummary(in: module).figures)
        case .security: return .none
        case .disk, .memory:
            return .bytes(
                ModuleByteSummary(
                    selected: selectedBytes(in: module),
                    found: estimatedBytes(in: module),
                    elsewhere: otherVolumeBytes(in: module)
                )
            )
        }
    }

    func countSummary(of module: Module) -> ModuleCountSummary {
        switch module.dimension {
        case .startup: return startupSummary(in: module).figures
        case .security where module.id == ScanModule.security.id: return securitySummary(in: module).figures
        case .security, .disk, .memory: return ModuleCountSummary(figures: [], caption: "")
        }
    }

    func cleanupPromise(in module: Module) -> CleanupPromise {
        cleanupPromise(in: [module])
    }

    func cleanupPromise(in modules: [Module]) -> CleanupPromise {
        cleanupPromise(of: modules.flatMap(\.items))
    }

    func cleanupPromise(of items: [CleanupItem]) -> CleanupPromise {
        let removable = items.filter(RemovalPlanner.willExecute).filter { selectedItemIDs.contains($0.id) }
        guard !removable.isEmpty else {
            return selectedCount(of: items) > 0 ? .nothingExecutable : .nothingSelected
        }
        let here = removable.filter(isOnDisplayedVolume)
        let elsewhere = removable.filter { !isOnDisplayedVolume($0) }
        if elsewhere.isEmpty { return .here(here.estimateTotal) }
        if here.isEmpty { return .elsewhere(elsewhere.estimateTotal) }
        return .split(here: here.estimateTotal, elsewhere: elsewhere.estimateTotal)
    }

    func selectedCount(in module: Module) -> Int {
        selectedCount(in: [module])
    }

    func selectedCount(in modules: [Module]) -> Int {
        selectedCount(of: modules.flatMap(\.items))
    }

    func selectedCount(of items: [CleanupItem]) -> Int {
        items.filter { $0.risk.isSelectable && selectedItemIDs.contains($0.id) }.count
    }

    func selectionCount(in module: Module) -> SelectionCount {
        selectionCount(in: [module])
    }

    func selectionCount(in modules: [Module]) -> SelectionCount {
        selectionCount(of: modules.flatMap(\.items))
    }

    func selectionCount(of items: [CleanupItem]) -> SelectionCount {
        SelectionCount(selected: selectedCount(of: items), listed: items.count)
    }

    // MARK: - A tab

    func modules(in tab: AppTab) -> [Module] {
        tab.moduleIDs.compactMap { id in modules.first { $0.id == id } }
    }

    func activity(of modules: [Module]) -> TabActivity {
        if let walking = modules.first(where: {
            remeasuringModuleIDs.contains($0.id) || measuringModuleIDs.contains($0.id)
        }) {
            return .scanning(moduleTitle: walking.title)
        }
        if modules.contains(where: { queuedModuleIDs.contains($0.id) })
            || (isScanning && modules.contains { $0.state == .scanning }) {
            return .queued
        }
        if let latest = modules.compactMap(\.measuredAt).max() {
            return .measured(at: latest)
        }
        return .notScannedYet
    }

    @discardableResult
    func rescan(_ modules: [Module], priority: TaskPriority? = nil) -> Task<Void, Never> {
        let ids = modules.map(\.id)
        queuedModuleIDs.formUnion(ids)
        return Task(priority: priority) {
            readCapacity()
            for id in ids {
                guard queuedModuleIDs.remove(id) != nil else { continue }
                await remeasure(id)
            }
        }
    }

    func readNow(_ modules: [Module]) async {
        switch activity(of: modules) {
        case .queued: rescan(modules.filter { $0.state == .scanning })
        case .scanning: await readingAfterScan?.value
        case .measured, .notScannedYet: return
        }
    }

    func isBeingRead(_ modules: [Module]) -> Bool {
        if case .scanning = activity(of: modules) { return true }
        return false
    }

    func removableSelectedCount(in module: Module) -> Int {
        module.removableItems.filter { selectedItemIDs.contains($0.id) }.count
    }

    func isSelected(_ item: CleanupItem) -> Bool { selectedItemIDs.contains(item.id) }

    func isUnlocked(_ item: CleanupItem) -> Bool { unlockedItemIDs.contains(item.id) }

    func canSelect(_ item: CleanupItem) -> Bool {
        guard RemovalPlanner.willExecute(item) else { return false }
        return item.risk != .locked || isUnlocked(item)
    }

    func unlock(_ item: CleanupItem) {
        guard item.risk == .locked else { return }
        unlockedItemIDs.insert(item.id)
    }

    func toggle(_ item: CleanupItem) {
        if selectedItemIDs.contains(item.id) {
            selectedItemIDs.remove(item.id)
            return
        }
        guard canSelect(item) else { return }
        selectedItemIDs.insert(item.id)
    }

    // MARK: - Startup items

    func setStartupOn(_ isOn: Bool, for item: CleanupItem) {
        guard let control = startupControl(of: item), !busyStartupIDs.contains(control.key) else {
            return
        }
        guard isOn || control.canSwitchOff else { return }
        let key = control.key
        busyStartupIDs.insert(key)
        startupErrors[key] = nil

        let startupSwitch = self.startupSwitch
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> StartupSwitchOutcome in
                do {
                    let state = try startupSwitch.setOn(
                        isOn,
                        label: control.label,
                        domain: control.domain
                    )
                    return .applied(isOn: state.isOn)
                } catch {
                    return .failed(reason: error.localizedDescription)
                }
            }.value

            busyStartupIDs.remove(key)
            switch outcome {
            case .applied(let isOn): startupStates[key] = isOn
            case .failed(let reason): startupErrors[key] = reason
            }
        }
    }

    // MARK: - Cleanup

    func planCleanup(for module: Module) {
        planCleanup(for: [module])
    }

    func planCleanup(for modules: [Module]) {
        let landed = modules.filter { $0.state == .ready }
        guard !landed.isEmpty else { return }
        plan(items: landed.flatMap(\.items))
    }

    func planCleanup(of items: [CleanupItem]) {
        guard !items.isEmpty else { return }
        plan(items: items)
    }

    func planCleanup(inDimension dimension: ResourceDimension) {
        guard !isScanning else { return }
        plan(
            items: modules(in: dimension)
                .filter(\.joinsDimensionCleanup)
                .flatMap(\.items)
                .filter(isOnDisplayedVolume)
        )
    }

    private func plan(items: [CleanupItem]) {
        guard !isCleaning else { return }
        plannedItems = items
        plannedMethod = items.contains { $0.method == .permanent } ? .permanent : .trash
        rebuildPlan()
    }

    func replanCleanup(using preference: RemovalPreference) {
        guard case .review = cleanupPhase else { return }
        plannedMethod = preference
        rebuildPlan()
    }

    private func rebuildPlan() {
        cleanupPhase = .review(
            RemovalPlanner.plan(
                items: plannedItems,
                selectedIDs: selectedItemIDs,
                volumeURL: homeDirectory,
                using: plannedMethod
            )
        )
    }

    func confirmCleanup() async {
        guard case .review(let plan) = cleanupPhase else { return }
        cleanupPhase = .running(nil)
        let runner = self.runner
        let result = await Task.detached(priority: .userInitiated) {
            runner.run(plan: plan) { [weak self] progress in
                Task { @MainActor in self?.report(progress) }
            }
        }.value
        cleanupPhase = .finished(result)
        let waiting = readAfterCleanup
        readAfterCleanup = []
        if !waiting.isEmpty { rescan(modules.filter { waiting.contains($0.id) }) }
        remeasureModules(touchedBy: result, except: waiting)
        await reloadRemovalTotals()
    }

    func closeCleanup() {
        guard !isCleaning else { return }
        cleanupPhase = .idle
    }

    private func remeasureModules(touchedBy result: RemovalRunResult, except alreadyQueued: Set<String>) {
        guard result.removedCount > 0 else { return }
        let touchedModuleIDs = Self.modulesTouched(by: result, in: modules)
        guard !touchedModuleIDs.isEmpty else { return }
        readCapacity()
        for id in touchedModuleIDs where !alreadyQueued.contains(id) {
            Task { await remeasure(id) }
        }
    }

    static func modulesTouched(by result: RemovalRunResult, in modules: [Module]) -> [String] {
        let removedIDs = Set(result.items.filter { $0.removedCount > 0 }.map(\.itemID))
        let removedPaths = result.items
            .flatMap(\.attempts)
            .compactMap { attempt -> String? in
                guard case .removed = attempt.outcome, let path = attempt.path else { return nil }
                return PathIdentity.canonical(path)
            }
        func sitsUnderRemovedPath(_ item: CleanupItem) -> Bool {
            item.effectiveRemovalPaths.contains { url in
                let path = PathIdentity.canonical(url)
                return removedPaths.contains { path == $0 || path.hasPrefix($0 + "/") }
            }
        }
        return modules
            .filter { module in
                module.items.contains { removedIDs.contains($0.id) || sitsUnderRemovedPath($0) }
            }
            .map(\.id)
    }

    private func report(_ progress: RemovalProgress) {
        guard case .running(let current) = cleanupPhase else { return }
        guard progress.completedPaths >= (current?.completedPaths ?? 0) else { return }
        cleanupPhase = .running(progress)
    }

    func refresh() async {
        if let scanTask {
            await scanTask.value
            return
        }
        let task = Task { await self.performScan() }
        scanTask = task
        await task.value
        // Only the caller that started the scan clears it, or a late joiner would drop a newer one.
        if scanTask == task { scanTask = nil }
    }

    func rescanUnderNewRules() async {
        await waitForScanToFinish()
        await refresh()
    }

    func waitForScanToFinish() async {
        while let running = scanTask {
            await running.value
            guard scanTask == running else { continue }
            scanTask = nil
        }
    }

    func scanIfNeeded() async {
        guard !hasScanned else { return }
        await refresh()
    }

    func open(scanning: Bool) async {
        // Only while unread: this runs each time the panel opens, and walking the mount table can stall on a
        // stale network mount.
        if totalBytes == nil { readCapacity() }
        Task { await reloadRemovalTotals() }
        guard scanning, lastScan?.isFresh() != true else { return }
        await scanIfNeeded()
    }

    func remeasureAndWait(_ id: String) async {
        await remeasure(id)
        while remeasuringModuleIDs.contains(id) {
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return
            }
        }
    }

    func reloadRemovalTotals() async {
        let log = removalLog
        removalTotals = await Task.detached(priority: .utility) { log.totals() }.value
    }

    func startRefresh() {
        Task { await refresh() }
    }

    func remeasure(_ id: String) async {
        guard !isCleaning else {
            readAfterCleanup.insert(id)
            queuedModuleIDs.insert(id)
            return
        }
        guard !remeasuringModuleIDs.contains(id) else {
            remeasureAgain.insert(id)
            return
        }
        remeasuringModuleIDs.insert(id)
        defer { remeasuringModuleIDs.remove(id) }

        repeat {
            remeasureAgain.remove(id)
            remeasureStartedAt[id] = Date()
            let cleaners = makeCleaners()
            guard let cleaner = cleaners.first(where: { $0.id == id }) else { return }
            let index = modules.firstIndex(where: { $0.id == id })
                ?? insertRow(for: cleaner, orderedBy: cleaners)
            modules[index].state = .scanning
            modules[index].partialItemCount = 0

            let reading = await read(cleaner)
            guard let landing = modules.firstIndex(where: { $0.id == id }) else { return }
            land(reading, at: landing)
        } while remeasureAgain.contains(id)
    }

    private func performScan() async {
        guard !isCleaning else { return }
        isScanning = true
        wasStopped = false
        scanFeed = []
        let scanStartedAt = Date()
        defer {
            isScanning = false
            measuringModuleIDs = []
            scanFeed = []
            hasScanned = true
            lastScanDuration = Date().timeIntervalSince(scanStartedAt)
        }

        let cleaners = makeCleaners()

        readCapacity()

        let previousIDs = modules.flatMap(\.items).map(\.id)
        selectedItemIDs.subtract(previousIDs)
        unlockedItemIDs.subtract(previousIDs)
        startupStates = [:]
        startupErrors = [:]
        modules = cleaners.map(Self.row(for:))

        var unreadablePaths: [UnreadablePath] = []
        var unreadableFileCount = 0
        var afterScanIDs: [String] = []

        await withTaskGroup(of: LaneReading.self) { group in
            var cursor = 0
            var running = 0
            while true {
                while running < Self.scanLanes, cursor < cleaners.count, !Task.isCancelled {
                    let index = cursor
                    let cleaner = cleaners[index]
                    cursor += 1
                    if cleaner.measuresAfterScan {
                        afterScanIDs.append(cleaner.id)
                        continue
                    }
                    if isNewerReading(of: cleaner.id, than: scanStartedAt) { continue }
                    measuringModuleIDs.insert(cleaner.id)
                    running += 1
                    let startedAt = Date()
                    group.addTask {
                        LaneReading(index: index, id: cleaner.id, startedAt: startedAt, reading: await self.read(cleaner))
                    }
                }
                guard let finished = await group.next() else { break }
                running -= 1
                measuringModuleIDs.remove(finished.id)
                if Task.isCancelled { continue }
                if isNewerReading(of: finished.id, than: finished.startedAt) { continue }
                if case .ready(let result) = finished.reading {
                    unreadablePaths.append(contentsOf: result.unreadablePaths)
                    unreadableFileCount += result.unreadableFileCount
                }
                land(finished.reading, at: finished.index, took: Date().timeIntervalSince(finished.startedAt))
            }
        }

        measuringModuleIDs = []

        if Task.isCancelled {
            wasStopped = true
            for index in modules.indices where modules[index].state == .scanning {
                modules[index].state = .stopped
            }
            return
        }

        accessReport = await buildAccessReport(
            paths: unreadablePaths,
            unreadableFileCount: unreadableFileCount
        )

        let finished = LastScan(
            finishedAt: Date(),
            safe: selectedBytes(inDimension: .disk),
            waiting: unselectedBytes(inDimension: .disk),
            largest: foundCategories
        )
        if let defaults { finished.save(to: defaults) }
        lastScan = finished

        let unread = modules.filter {
            afterScanIDs.contains($0.id) && !isNewerReading(of: $0.id, than: scanStartedAt)
        }
        readingAfterScan = rescan(unread, priority: .utility)
    }

    private func buildAccessReport(
        paths: [UnreadablePath],
        unreadableFileCount: Int
    ) async -> AccessReport {
        let probe = accessProbe
        let fullDiskAccess = self.fullDiskAccess
        let codeSignature = self.codeSignature
        return await Task.detached(priority: .utility) {
            probe.report(
                for: paths,
                unreadableFileCount: unreadableFileCount,
                fullDiskAccess: fullDiskAccess(),
                codeSignature: codeSignature()
            )
        }.value
    }

    private enum Reading {
        case ready(ScanResult)
        case unavailable(String)
        case needsPermission(String)
    }

    private struct LaneReading: Sendable {
        let index: Int
        let id: String
        let startedAt: Date
        let reading: Reading
    }

    private func read(_ cleaner: any Cleaner) async -> Reading {
        switch await cleaner.probe() {
        case .available:
            let id = cleaner.id
            return .ready(await cleaner.scan(reporting: { [weak self] progress in
                Task { @MainActor in self?.append(progress, from: id) }
            }))
        case .unavailable(let reason):
            return .unavailable(reason)
        case .needsPermission(let name):
            return .needsPermission(name)
        }
    }

    private func land(_ reading: Reading, at index: Int, took: TimeInterval? = nil) {
        switch reading {
        case .ready(let result):
            land(
                at: index,
                state: .ready,
                items: result.items,
                failures: result.failures,
                counts: result.counts,
                took: took
            )
        case .unavailable(let reason):
            land(at: index, state: .unavailable(reason: reason), took: took)
        case .needsPermission(let name):
            land(at: index, state: .needsPermission(name: name), took: took)
        }
    }

    private static func row(for cleaner: any Cleaner) -> Module {
        Module(
            id: cleaner.id,
            title: cleaner.title,
            symbolName: symbolName(for: cleaner.id),
            dimension: cleaner.dimension,
            plannedGroupIDs: cleaner.plannedGroupIDs,
            joinsDimensionCleanup: cleaner.joinsDimensionCleanup
        )
    }

    private func insertRow(for cleaner: any Cleaner, orderedBy cleaners: [any Cleaner]) -> Int {
        let order = cleaners.map(\.id)
        let rank = order.firstIndex(of: cleaner.id) ?? order.count
        let index = modules.firstIndex { (order.firstIndex(of: $0.id) ?? order.count) > rank }
            ?? modules.count
        modules.insert(Self.row(for: cleaner), at: index)
        return index
    }

    private func isNewerReading(of id: String, than moment: Date) -> Bool {
        guard let asked = remeasureStartedAt[id] else { return false }
        return asked >= moment
    }

    private func land(
        at index: Int,
        state: ModuleState,
        items: [CleanupItem] = [],
        failures: [ScanFailure] = [],
        counts: [ScanCount] = [],
        took: TimeInterval? = nil
    ) {
        var module = modules[index]
        module.state = state
        module.items = items
        module.failures = failures
        module.counts = counts
        module.scanDuration = took
        module.measuredAt = Date()
        modules[index] = module
        adopt(module)
    }

    private func adopt(_ module: Module) {
        let previous = Set(module.items.map(\.id))
        selectedItemIDs.subtract(previous)
        selectedItemIDs.formUnion(
            module.items.filter { $0.risk == .on && RemovalPlanner.willExecute($0) }.map(\.id)
        )
    }

    private func append(_ progress: ScanProgress, from moduleID: String) {
        guard isScanning || remeasuringModuleIDs.contains(moduleID) else { return }
        heardCounts[moduleID] = max(heardCounts[moduleID] ?? 0, progress.itemsFound)
        heardSubject = progress.subject
        guard feedStep == nil else { return }
        feedStep = Task {
            // Only a cancelled task wakes early.
            try? await Task.sleep(for: Self.feedPace)
            feedStep = nil
            stepFeed()
        }
    }

    private func stepFeed() {
        let counts = heardCounts
        let subject = heardSubject
        heardCounts = [:]
        heardSubject = nil
        for index in modules.indices where modules[index].state == .scanning {
            guard let count = counts[modules[index].id], count > modules[index].partialItemCount else { continue }
            modules[index].partialItemCount = count
        }
        guard isScanning, let subject else { return }
        scanFeed.insert(ScanFeedLine(subject: subject), at: 0)
        if scanFeed.count > Self.feedLength {
            scanFeed.removeLast(scanFeed.count - Self.feedLength)
        }
    }

    private func readCapacity() {
        listedVolumePaths = Set(listedVolumes().map(\.path))
        volumes = volumeReadings()
        do {
            let capacity = try homeCapacity(homeDirectory)
            availableBytes = capacity.availableBytes
            totalBytes = capacity.totalBytes
            displayedVolumeURL = capacity.volumeURL
            // Cleared on success too, so one transient failure does not leave its warning up.
            lastError = nil
        } catch {
            availableBytes = nil
            totalBytes = nil
            displayedVolumeURL = nil
            lastError = error.localizedDescription
        }
    }

    private static func symbolName(for cleanerID: String) -> String {
        ScanModule(rawValue: cleanerID)?.symbolName ?? "circle"
    }

}
