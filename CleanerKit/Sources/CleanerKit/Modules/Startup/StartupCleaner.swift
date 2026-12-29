import Darwin
import Foundation

public struct StartupCleaner: Cleaner {
    public let id = "startup"
    public var title: String { L("startup.module.title") }
    public let dimension = ResourceDimension.startup

    private let userID: uid_t
    private let directories: [StartupInventory.Directory]
    private let homeDirectory: URL
    private let systemRoot: URL
    private let readDisabledList: @Sendable () -> (list: LaunchdDisabledList, failures: [LaunchdDisabledListError])
    private let makeInventory: @Sendable (LaunchdDisabledList) -> StartupInventory
    private let scheduled: ScheduledJobInventory

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemRoot: URL = URL(fileURLWithPath: "/"),
        userID: uid_t = getuid()
    ) {
        let directories = StartupInventory.defaultDirectories(
            homeDirectory: homeDirectory,
            systemRoot: systemRoot
        )
        self.init(
            directories: directories,
            homeDirectory: homeDirectory,
            systemRoot: systemRoot,
            userID: userID,
            readDisabledList: { LaunchdDisabledList.read(userID: userID, root: systemRoot) },
            makeInventory: { StartupInventory(directories: directories, disabled: $0) },
            scheduled: ScheduledJobInventory(systemRoot: systemRoot)
        )
    }

    init(
        directories: [StartupInventory.Directory],
        homeDirectory: URL,
        systemRoot: URL,
        userID: uid_t,
        readDisabledList: @escaping @Sendable () -> (list: LaunchdDisabledList, failures: [LaunchdDisabledListError]),
        makeInventory: @escaping @Sendable (LaunchdDisabledList) -> StartupInventory,
        scheduled: ScheduledJobInventory
    ) {
        self.directories = directories
        self.homeDirectory = homeDirectory
        self.systemRoot = systemRoot
        self.userID = userID
        self.readDisabledList = readDisabledList
        self.makeInventory = makeInventory
        self.scheduled = scheduled
    }

    public func probe() async -> Availability { .available }

    public func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        var items: [CleanupItem] = []
        var failures: [ScanFailure] = []
        var unreadablePaths: [UnreadablePath] = []

        let (disabled, listFailures) = readDisabledList()
        for failure in listFailures {
            failures.append(
                ScanFailure(
                    id: "startup.failure.disabled-list",
                    title: L("startup.failure.disabled_list.title"),
                    detail: failure.localizedDescription
                )
            )
        }

        let found = makeInventory(disabled).scan { url in
            reporting(ScanProgress(subject: url.path, itemsFound: items.count))
        }

        for item in found.items { items.append(row(for: item)) }
        for entry in found.unreadable {
            items.append(unreadableRow(for: entry))
            unreadablePaths.append(
                UnreadablePath(
                    url: entry.url,
                    root: nil,
                    errnoValue: {
                        if case .unreadable(let code) = entry.failure { return code }
                        return nil
                    }()
                )
            )
        }

        items.append(contentsOf: switchedOffElsewhereRows(disabled: disabled, found: found.items))

        reporting(ScanProgress(subject: L("group.startup.scheduled"), itemsFound: items.count))
        let cron = scheduled.scan()
        items.append(contentsOf: cron.jobs.map(scheduledRow))
        if cron.jobs.isEmpty && cron.failures.isEmpty { items.append(noScheduledJobsRow()) }
        for failure in cron.failures {
            failures.append(
                ScanFailure(
                    id: "startup.failure.scheduled.\(failure.source.rawValue)",
                    title: L("startup.failure.scheduled.title"),
                    detail: failure.detail
                )
            )
        }

        items.append(contentsOf: notes(found: found.items))

        return ScanResult(
            items: items,
            unreadablePaths: unreadablePaths,
            unreadableFileCount: unreadablePaths.count,
            failures: failures
        )
    }

    // MARK: - One startup item

    func row(for item: StartupItem) -> CleanupItem {
        let tier = Self.tier(for: item)
        let name = item.job.label ?? item.job.url.lastPathComponent
        return CleanupItem(
            id: "startup.item.\(PathIdentity.slug(PathIdentity.canonical(item.job.url)))",
            groupID: Self.group(for: item),
            title: name,
            path: item.job.url,
            dimension: .startup,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: item.job.declaresNothing ? .strong : .certain,
            risk: tier,
            method: tier == .info
                ? .notRemovable(reason: Self.immovableReason(for: item))
                : .startupSwitch(
                    label: item.job.label ?? name,
                    domain: item.job.domain,
                    isOn: item.isOn
                ),
            reversibility: .full,
            warning: Self.warning(for: item, tier: tier, homeDirectory: homeDirectory),
            preconditions: [],
            details: Self.details(for: item)
        )
    }

    static func tier(for item: StartupItem) -> RiskTier {
        if item.job.declaresNothing { return .info }
        guard let label = item.job.label else { return .info }
        if item.kind == .criticalSystem { return .info }
        if StartupCatalogue.isAppleOwned(label) { return item.isOn ? .info : .off }
        if item.job.domain.requiresAdministrator { return .info }
        if item.kind == .securityOrNetwork || item.kind == .privilegedHelper { return .locked }
        return .off
    }

    static func group(for item: StartupItem) -> String {
        if item.isLeftover { return StartupGroup.leftovers }
        return item.job.domain.requiresAdministrator
            ? StartupGroup.machine
            : StartupGroup.session
    }

    static func immovableReason(for item: StartupItem) -> String {
        if item.job.declaresNothing { return L("startup.reason.declares_nothing") }
        if item.kind == .criticalSystem { return L("startup.reason.critical") }
        if let label = item.job.label, StartupCatalogue.isAppleOwned(label) {
            return L("startup.reason.apple")
        }
        if item.job.domain.requiresAdministrator { return L("startup.reason.administrator") }
        return L("startup.reason.unknown")
    }

    static func warning(
        for item: StartupItem,
        tier: RiskTier,
        homeDirectory: URL
    ) -> String? {
        var sentences: [String] = []

        switch item.kind {
        case .criticalSystem: sentences.append(L("startup.warning.critical"))
        case .securityOrNetwork: sentences.append(L("startup.warning.security"))
        case .privilegedHelper: sentences.append(L("startup.warning.privileged"))
        case .updater: sentences.append(L("startup.warning.updater"))
        case .driverHelper: sentences.append(L("startup.warning.driver"))
        case .developerTool: sentences.append(L("startup.warning.developer"))
        case .ordinary: break
        }

        if item.isLeftover { sentences.append(L("startup.warning.leftover")) }
        if item.signature.isUnvouched && !item.isLeftover {
            sentences.append(L("startup.warning.unvouched"))
        }

        if tier != .info && item.isOn && item.registration == .registered {
            sentences.append(L("startup.warning.settings_disagree"))
        }
        if tier != .info && !Self.isInside(homeDirectory, PathIdentity.canonical(item.job.url)) {
            sentences.append(L("startup.warning.this_session_only"))
        }

        guard !sentences.isEmpty else {
            return tier.requiresWarning ? L("startup.warning.ordinary") : nil
        }
        return sentences.joined(separator: " ")
    }

    static func isInside(_ directory: URL, _ canonicalPath: String) -> Bool {
        canonicalPath.hasPrefix(PathIdentity.canonical(directory) + "/")
    }

    static func details(for item: StartupItem) -> [CleanupDetail] {
        var details: [CleanupDetail] = []
        if !item.job.declaresNothing {
            details.append(
                CleanupDetail(
                    id: "state",
                    label: L("startup.detail.state"),
                    value: item.isOn ? L("startup.state.on") : L("startup.state.off")
                )
            )
        }
        details += [
            CleanupDetail(
                id: "runs",
                label: L("startup.detail.runs"),
                value: item.job.command.isEmpty
                    ? L("startup.runs.nothing")
                    : CommandRedaction.display(item.job.command)
            ),
            CleanupDetail(
                id: "when",
                label: L("startup.detail.when"),
                value: item.job.triggers.map(\.label).joined(separator: " · ")
            ),
            CleanupDetail(
                id: "first-seen",
                label: L("startup.detail.first_seen"),
                value: item.job.firstSeen.map(DateText.day) ?? L("startup.first_seen.unknown")
            ),
            CleanupDetail(
                id: "signature",
                label: L("startup.detail.signature"),
                value: item.signature.label
            ),
        ]
        if let signed = item.signedPath, item.job.command.count > 1 {
            details.append(
                CleanupDetail(
                    id: "signed-path",
                    label: L("startup.detail.signed_path"),
                    value: signed
                )
            )
        }
        details.append(
            CleanupDetail(
                id: "registration",
                label: L("startup.detail.settings"),
                value: Self.registrationLabel(item.registration)
            )
        )
        return details
    }

    static func registrationLabel(_ registration: LegacyRegistration) -> String {
        switch registration {
        case .registered: return L("startup.registration.listed")
        case .unregistered: return L("startup.registration.unlisted")
        case .notAJob: return L("startup.registration.not_a_job")
        case .requiresApproval: return L("startup.registration.approval")
        case .unknown: return L("startup.registration.unknown")
        }
    }

    // MARK: - Labels with no file

    private func switchedOffElsewhereRows(
        disabled: LaunchdDisabledList,
        found: [StartupItem]
    ) -> [CleanupItem] {
        let known = Set(found.compactMap(\.job.label))
        var rows: [CleanupItem] = []
        for domain in LaunchdDomain.allCases {
            for label in disabled.labels(in: domain)
            where !known.contains(label) && disabled.state(of: label, in: domain) == .disabled {
                let isCritical = StartupCatalogue.criticalLabels.contains(label)
                let canSwitchOn = !isCritical && !domain.requiresAdministrator
                rows.append(
                    CleanupItem(
                        id: "startup.switched-off.\(domain.rawValue).\(label)",
                        groupID: domain.requiresAdministrator
                            ? StartupGroup.machine
                            : StartupGroup.session,
                        title: label,
                        path: nil,
                        dimension: .startup,
                        logicalBytes: 0,
                        reclaimableBytes: nil,
                        evidence: .certain,
                        risk: canSwitchOn ? .off : .info,
                        method: canSwitchOn
                            ? .startupSwitch(label: label, domain: domain, isOn: false)
                            : .notRemovable(
                                reason: isCritical
                                    ? L("startup.reason.critical")
                                    : L("startup.reason.administrator")
                            ),
                        reversibility: .full,
                        warning: canSwitchOn
                            ? L("startup.warning.switched_off_elsewhere")
                            : L("startup.warning.switched_off_locked"),
                        preconditions: [],
                        details: [
                            CleanupDetail(
                                id: "state",
                                label: L("startup.detail.state"),
                                value: L("startup.state.off")
                            ),
                            CleanupDetail(
                                id: "runs",
                                label: L("startup.detail.runs"),
                                value: L("startup.runs.no_file")
                            ),
                        ]
                    )
                )
            }
        }
        return rows.sorted { $0.title < $1.title }
    }

    // MARK: - The other scheduler

    private func scheduledRow(_ job: ScheduledJob) -> CleanupItem {
        CleanupItem(
            id: "startup.scheduled.\(job.source.rawValue).\(PathIdentity.slug(job.origin + "|" + job.line))",
            groupID: StartupGroup.scheduled,
            title: job.line,
            path: job.source == .userCrontab ? nil : URL(fileURLWithPath: job.origin),
            dimension: .startup,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("startup.scheduled.reason")),
            reversibility: .full,
            warning: L("startup.scheduled.warning"),
            preconditions: [],
            details: [
                CleanupDetail(
                    id: "source",
                    label: L("startup.detail.found_in"),
                    value: job.origin
                ),
                CleanupDetail(
                    id: "first-seen",
                    label: L("startup.detail.first_seen"),
                    value: job.firstSeen.map(DateText.day) ?? L("startup.first_seen.unknown")
                ),
            ]
        )
    }

    private func noScheduledJobsRow() -> CleanupItem {
        CleanupItem(
            id: "startup.scheduled.none",
            groupID: StartupGroup.scheduled,
            title: L("startup.scheduled.none.title"),
            path: nil,
            dimension: .startup,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: L("startup.scheduled.none.reason")),
            reversibility: .full,
            warning: L("startup.scheduled.none.warning"),
            preconditions: []
        )
    }

    // MARK: - Rows about the list itself

    private func unreadableRow(for entry: StartupInventory.Unreadable) -> CleanupItem {
        let detail: String
        switch entry.failure {
        case .unreadable: detail = L("startup.unreadable.denied")
        case .notAPropertyList: detail = L("startup.unreadable.damaged")
        }
        return CleanupItem(
            id: "startup.unreadable.\(PathIdentity.slug(PathIdentity.canonical(entry.url)))",
            groupID: StartupGroup.leftovers,
            title: entry.url.lastPathComponent,
            path: entry.url,
            dimension: .startup,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .strong,
            risk: .info,
            method: .notRemovable(reason: detail),
            reversibility: .full,
            warning: L("startup.unreadable.warning"),
            preconditions: []
        )
    }

    private func notes(found: [StartupItem]) -> [CleanupItem] {
        var notes: [CleanupItem] = [
            note(
                id: "startup.note.beyond-files",
                title: L("startup.note.beyond_files.title"),
                warning: L("startup.note.beyond_files.warning"),
                reason: L("startup.note.beyond_files.reason")
            ),
            note(
                id: "startup.note.first-seen",
                title: L("startup.note.first_seen.title"),
                warning: L("startup.note.first_seen.warning"),
                reason: L("startup.note.first_seen.reason")
            ),
            note(
                id: "startup.note.not-a-scanner",
                title: L("startup.note.not_a_scanner.title"),
                warning: L("startup.note.not_a_scanner.warning"),
                reason: L("startup.note.not_a_scanner.reason")
            ),
        ]
        if found.contains(where: { $0.kind == .developerTool && $0.isLeftover }) {
            notes.append(
                note(
                    id: "startup.note.tooling-leftovers",
                    title: L("startup.note.tooling.title"),
                    warning: L("startup.note.tooling.warning"),
                    reason: L("startup.note.tooling.reason")
                )
            )
        }
        return notes
    }

    private func note(id: String, title: String, warning: String, reason: String) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: StartupGroup.notes,
            title: title,
            path: nil,
            dimension: .startup,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: reason),
            reversibility: .full,
            warning: warning,
            preconditions: []
        )
    }
}
