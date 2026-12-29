import CleanerKit
import Foundation

@MainActor
@Observable
final class Preferences {
    static let defaultStaleTemporaryDays = Int(TemporaryThresholds.default.staleAge / (24 * 60 * 60))
    static let defaultActiveTemporaryHours = Int(TemporaryThresholds.default.activeAge / (60 * 60))
    static let staleTemporaryDayOptions = [1, 3, 7, 14, 30]
    static let activeTemporaryHourOptions = [1, 3, 6, 12, 24]

    let languageAtLaunch: LanguagePreference

    var language: LanguagePreference {
        didSet {
            defaults.set(language.rawValue, forKey: DefaultsKey.language)
            applyLanguage()
        }
    }

    var scansOnLaunch: Bool {
        didSet { defaults.set(scansOnLaunch, forKey: DefaultsKey.scansOnLaunch) }
    }

    var removalMethod: RemovalPreference {
        didSet { defaults.set(removalMethod.rawValue, forKey: DefaultsKey.removalMethod) }
    }

    private(set) var scansProtectedFolders: Bool {
        didSet { defaults.set(scansProtectedFolders, forKey: DefaultsKey.protectedFolders) }
    }

    var scansExternalDisks: Bool {
        didSet { defaults.set(scansExternalDisks, forKey: DefaultsKey.externalDisks) }
    }

    private(set) var hasAnsweredPersonalFolders: Bool {
        didSet {
            defaults.set(hasAnsweredPersonalFolders, forKey: DefaultsKey.protectedFoldersAnswered)
        }
    }

    var isPersonalFoldersQuestionOpen: Bool { !hasAnsweredPersonalFolders }

    var staleTemporaryDays: Int {
        didSet { defaults.set(staleTemporaryDays, forKey: DefaultsKey.staleDays) }
    }

    var activeTemporaryHours: Int {
        didSet { defaults.set(activeTemporaryHours, forKey: DefaultsKey.activeHours) }
    }

    private(set) var uninstallTargets: [URL] {
        didSet {
            defaults.set(uninstallTargets.map(\.path), forKey: DefaultsKey.uninstallTargets)
        }
    }

    private(set) var uninstallIdentities: [String: [String]] {
        didSet {
            defaults.set(uninstallIdentities, forKey: DefaultsKey.uninstallIdentities)
        }
    }

    var watchInterval: WatchInterval {
        didSet { defaults.set(watchInterval.rawValue, forKey: DefaultsKey.watchInterval) }
    }

    var watchThreshold: WatchThreshold {
        didSet { defaults.set(watchThreshold.rawValue, forKey: DefaultsKey.watchThreshold) }
    }

    private(set) var lastWatchedAt: Date? {
        didSet { defaults.set(lastWatchedAt?.timeIntervalSince1970, forKey: DefaultsKey.lastWatchedAt) }
    }

    private(set) var reportedBytes: Int64 {
        didSet { defaults.set(reportedBytes, forKey: DefaultsKey.reportedBytes) }
    }

    func recordWatch(at date: Date, reported bytes: Int64?) {
        lastWatchedAt = date
        if let bytes { reportedBytes = bytes }
    }

    var sendsMachineNotices: Bool {
        didSet { defaults.set(sendsMachineNotices, forKey: DefaultsKey.machineNotices) }
    }

    private var lastNoticeDates: [String: Date] {
        didSet {
            defaults.set(lastNoticeDates.mapValues(\.timeIntervalSince1970), forKey: DefaultsKey.lastNotices)
        }
    }

    func lastNotice(of kind: MachineNotice.Kind) -> Date? { lastNoticeDates[kind.rawValue] }

    func recordNotice(_ kind: MachineNotice.Kind, at date: Date) { lastNoticeDates[kind.rawValue] = date }

    private(set) var routineGroupIDs: Set<String> {
        didSet { defaults.set(routineGroupIDs.sorted(), forKey: DefaultsKey.routineGroups) }
    }

    var hasRoutine: Bool { !routineGroupIDs.isEmpty }

    func saveRoutine(groupIDs: Set<String>) { routineGroupIDs = groupIDs }
    func forgetRoutine() { routineGroupIDs = [] }

    func chooseUninstallTarget(_ url: URL, log: RemovalLog = .default) {
        chooseUninstallTargets([url], log: log)
    }

    func chooseUninstallTargets(_ urls: [URL], log: RemovalLog = .default) {
        let applications = urls.filter { $0.pathExtension == "app" }
        guard !applications.isEmpty else { return }
        var identities: [String: [String]] = [:]
        for url in applications {
            let path = PathIdentity.location(url)
            let read = ApplicationBundleReader.read(url, readsSignature: false).identifiers
            let remembered = uninstallIdentities[path] ?? []
            let known = !read.isEmpty ? read
                : !remembered.isEmpty ? remembered
                : UninstallTargetIdentity.fromTrashedCopy(of: url, log: log)
            if !known.isEmpty { identities[path] = known }
        }
        uninstallIdentities = identities
        uninstallTargets = applications
    }

    func rememberedIdentifiers(for url: URL) -> [String] {
        uninstallIdentities[PathIdentity.location(url)] ?? []
    }

    /// Stores what is disabled, so a module added later is on by default.
    private var disabledModuleIDs: Set<String> {
        didSet { defaults.set(disabledModuleIDs.sorted(), forKey: DefaultsKey.disabledModules) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let language = LanguagePreference(
            rawValue: defaults.string(forKey: DefaultsKey.language) ?? ""
        ) ?? .system
        self.language = language
        self.languageAtLaunch = language
        self.scansOnLaunch = defaults.object(forKey: DefaultsKey.scansOnLaunch) == nil
            || defaults.bool(forKey: DefaultsKey.scansOnLaunch)
        self.removalMethod = RemovalPreference(
            rawValue: defaults.string(forKey: DefaultsKey.removalMethod) ?? ""
        ) ?? .trash
        self.scansProtectedFolders = defaults.bool(forKey: DefaultsKey.protectedFolders)
        self.scansExternalDisks = defaults.bool(forKey: DefaultsKey.externalDisks)
        self.hasAnsweredPersonalFolders = defaults.bool(
            forKey: DefaultsKey.protectedFoldersAnswered
        )
        self.staleTemporaryDays = Self.option(
            defaults.object(forKey: DefaultsKey.staleDays),
            in: Self.staleTemporaryDayOptions,
            fallback: Self.defaultStaleTemporaryDays
        )
        self.activeTemporaryHours = Self.option(
            defaults.object(forKey: DefaultsKey.activeHours),
            in: Self.activeTemporaryHourOptions,
            fallback: Self.defaultActiveTemporaryHours
        )
        self.disabledModuleIDs = Set(defaults.stringArray(forKey: DefaultsKey.disabledModules) ?? [])
        self.watchInterval = WatchInterval(
            rawValue: defaults.string(forKey: DefaultsKey.watchInterval) ?? ""
        ) ?? .off
        self.watchThreshold = WatchThreshold(
            rawValue: defaults.integer(forKey: DefaultsKey.watchThreshold)
        ) ?? .fiveGigabytes
        let lastWatched = defaults.double(forKey: DefaultsKey.lastWatchedAt)
        self.lastWatchedAt = lastWatched > 0 ? Date(timeIntervalSince1970: lastWatched) : nil
        self.reportedBytes = Int64(defaults.integer(forKey: DefaultsKey.reportedBytes))
        self.sendsMachineNotices = defaults.object(forKey: DefaultsKey.machineNotices) as? Bool ?? true
        self.lastNoticeDates = (defaults.dictionary(forKey: DefaultsKey.lastNotices) as? [String: Double] ?? [:])
            .mapValues(Date.init(timeIntervalSince1970:))
        self.routineGroupIDs = Set(defaults.stringArray(forKey: DefaultsKey.routineGroups) ?? [])
        self.uninstallTargets = (defaults.stringArray(forKey: DefaultsKey.uninstallTargets) ?? [])
            .suffix(1)
            .map { URL(fileURLWithPath: $0) }
        self.uninstallIdentities = defaults.object(forKey: DefaultsKey.uninstallIdentities)
            as? [String: [String]] ?? [:]
    }

    func answerPersonalFolders(_ scans: Bool) {
        scansProtectedFolders = scans
        hasAnsweredPersonalFolders = true
    }

    var userJunkSections: UserJunkCleaner.Sections {
        scansProtectedFolders ? .all : .default
    }

    var temporaryThresholds: TemporaryThresholds {
        TemporaryThresholds(
            staleAge: Double(staleTemporaryDays) * 24 * 60 * 60,
            activeAge: Double(activeTemporaryHours) * 60 * 60
        )
    }

    var requiresRelaunch: Bool { language != languageAtLaunch }

    func isEnabled(_ module: ScanModule) -> Bool { !disabledModuleIDs.contains(module.rawValue) }

    func setEnabled(_ isEnabled: Bool, for module: ScanModule) {
        if isEnabled {
            disabledModuleIDs.remove(module.rawValue)
        } else {
            disabledModuleIDs.insert(module.rawValue)
        }
    }

    var disabledModules: [ScanModule] { ScanModule.allCases.filter { !isEnabled($0) } }

    private func applyLanguage() {
        // `AppleLanguages` resolves through NSGlobalDomain, so it cannot tell "unset" from "same as the
        // system".
        guard let identifier = language.localeIdentifier else {
            defaults.removeObject(forKey: DefaultsKey.appleLanguages)
            for key in DefaultsKey.rightToLeft { defaults.removeObject(forKey: key) }
            return
        }
        defaults.set([identifier], forKey: DefaultsKey.appleLanguages)
        guard InterfaceDirection.isRightToLeft(languageIdentifier: identifier) else {
            // Removed, not set to false: absence is what means left to right.
            for key in DefaultsKey.rightToLeft { defaults.removeObject(forKey: key) }
            return
        }
        for key in DefaultsKey.rightToLeft { defaults.set(true, forKey: key) }
    }

    private static func option(_ stored: Any?, in options: [Int], fallback: Int) -> Int {
        guard let value = stored as? Int, options.contains(value) else { return fallback }
        return value
    }
}

/// Namespaced apart from the keys AppKit writes into the same domain.
private enum DefaultsKey {
    static let language = "preferences.language"
    static let scansOnLaunch = "preferences.scansOnLaunch"
    static let removalMethod = "preferences.removalMethod"
    static let protectedFolders = "preferences.scan.protectedFolders"
    static let externalDisks = "preferences.scan.externalDisks"
    static let protectedFoldersAnswered = "preferences.scan.protectedFoldersAnswered"
    static let staleDays = "preferences.scan.staleTemporaryDays"
    static let activeHours = "preferences.scan.activeTemporaryHours"
    static let disabledModules = "preferences.scan.disabledModules"
    static let uninstallTargets = "preferences.uninstall.targets"
    static let uninstallIdentities = "preferences.uninstall.identities"
    static let routineGroups = "preferences.routine.groups"
    static let watchInterval = "preferences.watch.interval"
    static let watchThreshold = "preferences.watch.threshold"
    static let lastWatchedAt = "preferences.watch.lastLookedAt"
    static let reportedBytes = "preferences.watch.reportedBytes"
    static let machineNotices = "preferences.watch.machineNotices"
    static let lastNotices = "preferences.watch.lastNotices"
    static let appleLanguages = "AppleLanguages"
    static let rightToLeft = ["AppleTextDirection", "NSForceRightToLeftWritingDirection"]
}
